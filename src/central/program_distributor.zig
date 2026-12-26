//! Program Distributor: the one part of the machine that reads instructions. It
//! serves an element until a directive or the end of a sequence, then turns to its
//! own recall chain, then to the most urgent request [cours p.14-19, p.36-42].
//!
//! `step` and `leaveSequence` are transactions; see `journal.zig`.

const std = @import("std");
const catena = @import("../word/catena.zig");
const comparison = @import("../word/comparison.zig");
const instruction_word = @import("../word/instruction.zig");
const element = @import("element.zig");
const journal = @import("journal.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const Instruction = instruction_word.Instruction;
const Journal = journal.Journal;
const RecallChain = @import("recall_chain.zig").RecallChain;

pub const Error = journal.Error || error{ UnassignedCode, UnknownElement, StrayDirective, RequestWithoutAddress };

/// What the Program Distributor needs to know about an element.
pub const Presence = enum {
    absent,
    /// Its directives carry an operand in their lower 17 bits.
    takes_operand,
    /// Its directives use all 20 bits for themselves.
    takes_none,
};

pub const Outcome = union(enum) {
    /// Read the instruction at `current`.
    proceed,
    /// Load a register of the element being served, then proceed.
    load_register: struct { index: u2, value: Address },
    /// Send these 20 bits to the element being served, then leave the sequence.
    directive: u20,
    /// The sequence has moved to another element, is waiting, or is over.
    leave,
    /// Nothing left to do without a new request.
    idle,
};

pub const ProgramDistributor = struct {
    /// RAPA: address of the instruction being handled.
    current: Address = 0,
    /// RNE: number of the element being served.
    serving: element.Number = 0,
    /// The served element has yet to be given a directive or let go.
    owes_release: bool = false,
    /// The last instruction had a relative address to work out.
    calculated: bool = false,
    /// Register A, for analysis: the served element's qualitative word
    /// [cours p.54].
    analysis: Catena = .blank,
    /// Register B, the central operator.
    operator: Catena = .blank,
    /// RSDP: every word on its way out passes here, and a taken branch leaves its
    /// return address here [cours p.14, p.42] (`output-register`).
    output: Catena = .blank,
    chain: RecallChain = .{},
    /// One line per element, as in the core matrix MAP [cours p.14, davous p.16].
    sequences: [element.max_elements]Sequence = @splat(.{}),
    /// Elements asking for instructions.
    requests: std.StaticBitSet(element.max_elements) = .empty,

    const Sequence = struct {
        /// RAI: address of the next instruction, null when the element is at rest.
        next: ?Address = null,
        chain: RecallChain = .{},
    };

    /// Words and flags a transaction may consult but not change.
    pub const Surroundings = struct {
        elements: *const [element.max_elements]Presence,
        /// Registers of the element being served.
        registers: *const [4]Address,
    };

    /// Turns to an element that asked for instructions. It has no address if the
    /// program let it go while it was working.
    pub fn serve(self: *ProgramDistributor, number: element.Number, qualitative: Catena) Error!void {
        self.requests.unset(number);
        self.serving = number;
        self.owes_release = true;
        self.analysis = qualitative;
        self.current = self.sequences[number].next orelse return error.RequestWithoutAddress;
    }

    /// Turns to an element that dictates an instruction. Its sequence stays where it
    /// is.
    pub fn listen(self: *ProgramDistributor, number: element.Number) void {
        self.requests.unset(number);
        self.serving = number;
        self.owes_release = false;
    }

    /// Turns to a sequence that belongs to no element.
    pub fn serveNone(self: *ProgramDistributor, address: Address) void {
        self.serving = 0;
        self.owes_release = false;
        self.analysis = .blank;
        self.current = address;
    }

    /// Reads and carries out one instruction.
    pub fn step(self: *ProgramDistributor, core: *Journal, around: Surroundings) Error!Outcome {
        const origin = self.current;
        self.current +%= 1;
        self.calculated = false;
        return self.execute(core, around, origin, try .decode(try core.read(origin)));
    }

    /// Carries out an instruction that the element being served has dictated
    /// [cours p.107].
    pub fn obey(self: *ProgramDistributor, core: *Journal, around: Surroundings, origin: Address, dictated: instruction_word.RegisterInstruction) Error!Outcome {
        self.calculated = false;
        return self.execute(core, around, origin, .{ .register = dictated });
    }

    /// Order of business once a sequence is left: own chain, then the element
    /// just served, then new requests [cours p.38].
    pub fn leaveSequence(self: *ProgramDistributor, core: *Journal) Error!Outcome {
        if (try self.chain.take(core)) |waiting| {
            self.current = waiting;
            return .proceed;
        }
        if (self.owes_release) {
            self.owes_release = false;
            const sequence = &self.sequences[self.serving];
            if (try sequence.chain.take(core)) |waiting| {
                self.activate(self.serving, waiting);
            } else {
                sequence.next = null;
            }
        }
        return .idle;
    }

    fn execute(
        self: *ProgramDistributor,
        core: *Journal,
        around: Surroundings,
        origin: Address,
        instruction: Instruction,
    ) Error!Outcome {
        switch (instruction) {
            .branch => |branch| {
                if (!try branch.condition.holds(self.analysis)) return .proceed;
                const target = try self.resolve(core, origin, branch.operand);
                self.output = .{ .address = self.current };
                self.current = target;
                return .proceed;
            },
            .register => |register| {
                const operand = try self.resolve(core, origin, register.operand);
                const held = around.registers[register.register];
                const value = switch (register.operation) {
                    .g => operand,
                    .a => held +% operand,
                    .s => held -% operand,
                    .r => {
                        try self.store(core, operand, .{ .address = held });
                        return .proceed;
                    },
                };
                return .{ .load_register = .{ .index = register.register, .value = value } };
            },
            .central => |central| return self.executeCentral(core, around, origin, central),
            .cut => |cut| return self.executeCut(core, around, origin, cut),
            .directive => |directive| {
                if (!self.owes_release) return error.StrayDirective;
                const characteristic = switch (around.elements[self.serving]) {
                    .absent => return error.UnknownElement,
                    .takes_none => directive.characteristic,
                    .takes_operand => try self.resolveDirective(core, origin, directive.characteristic),
                };
                self.owes_release = false;
                self.sequences[self.serving].next = self.current;
                return .{ .directive = characteristic };
            },
        }
    }

    /// The word after a cut is left blank by the programmer. It counts the calls
    /// of a join in positions 18 and 19, and links the recall chains
    /// [cours p.26, p.35].
    const LinkWord = packed struct(u24) { sequence: Address = 0, _: u2 = 0, calls: u2 = 0, __: u5 = 0 };

    fn executeCut(
        self: *ProgramDistributor,
        core: *Journal,
        around: Surroundings,
        origin: Address,
        cut: instruction_word.Cut,
    ) Error!Outcome {
        if (cut.kind == .stop) return .leave;

        const link = self.current;
        if (cut.awaited > 0) {
            var word: LinkWord = @bitCast(try core.read(link));
            const complete = word.calls == cut.awaited;
            word.calls = if (complete) 0 else word.calls +% 1;
            try core.write(link, @bitCast(word));
            if (!complete) return .leave;
        }

        const target = try self.resolve(core, origin, cut.operand);
        switch (cut.kind) {
            .normal, .keep_requester, .ignore_occupation => {
                const number = std.math.cast(element.Number, target) orelse return error.UnknownElement;
                if (around.elements[number] == .absent) return error.UnknownElement;
                if (cut.kind == .keep_requester) self.owes_release = false;
                const sequence = &self.sequences[number];
                if (sequence.next == null or cut.kind == .ignore_occupation) {
                    self.activate(number, link);
                } else {
                    try sequence.chain.append(core, link);
                }
                return .leave;
            },
            .simu => {
                try self.chain.append(core, link);
                self.current = target;
                return .proceed;
            },
            .protect => {
                var virtual: VirtualElement = try .load(core, target);
                if (!virtual.occupied) {
                    virtual.occupied = true;
                    try virtual.store(core);
                    return .proceed;
                }
                try virtual.chain.append(core, link);
                try virtual.store(core);
                return .leave;
            },
            .release => {
                var virtual: VirtualElement = try .load(core, target);
                if (try virtual.chain.take(core)) |waiting| {
                    try self.chain.append(core, waiting);
                } else {
                    virtual.occupied = false;
                }
                try virtual.store(core);
                return .proceed;
            },
            .stop => unreachable,
            _ => return error.UnassignedCode,
        }
    }

    fn executeCentral(
        self: *ProgramDistributor,
        core: *Journal,
        around: Surroundings,
        origin: Address,
        central: instruction_word.Central,
    ) Error!Outcome {
        switch (central.operation) {
            .sq => {
                self.operator = try core.read(self.operator.address);
                return .proceed;
            },
            .si => {
                const address = self.operator.address;
                return self.execute(core, around, address, try .decode(try core.read(address)));
            },
            else => {},
        }

        const operand = try self.resolve(core, origin, central.operand);
        switch (central.operation) {
            .ri => try self.store(core, operand, .{ .address = self.output.address }),
            .ge => self.serving = std.math.cast(element.Number, operand) orelse return error.UnknownElement,
            .re => try self.store(core, operand, .{ .address = self.serving }),
            .ta => self.analysis = try core.read(operand),
            .ra => try self.store(core, operand, self.analysis),
            .tb => self.operator = try core.read(operand),
            .rb => try self.store(core, operand, self.operator),
            .gb => self.operator.address = operand,
            .ab => self.operator.address +%= operand,
            .sb => self.operator.address -%= operand,
            .cb => self.analysis = comparison.marks(std.math.order(self.operator.address, operand)),
            .fj, .ft, .fi => {
                self.operator = try core.read(operand);
                var branch: instruction_word.Branch = @bitCast(self.operator);
                branch.condition = switch (central.operation) {
                    .fj => .never,
                    .ft => .always,
                    .fi => @fromBackingInt(@intCast(~@backingInt(branch.condition))),
                    else => unreachable,
                };
                self.operator = @bitCast(branch);
                try self.store(core, operand, self.operator);
            },
            .fz => try self.store(core, operand, .blank),
            .fu => try self.store(core, operand, .ones),
            .di => {
                self.operator = try core.read(operand);
                const finished = self.operator.address == 0;
                self.analysis = .marked(if (finished) &.{14} else &.{15});
                var count = self.operator;
                if (finished) count = try core.read(operand +% 1) else count.address -= 1;
                try self.store(core, operand, count);
            },
            .pc => {
                self.operator = try core.read(operand);
                var count = self.operator;
                count.address +%= 1;
                try self.store(core, operand, count);
            },
            .sq, .si => unreachable,
            _ => return error.UnassignedCode,
        }
        return .proceed;
    }

    /// Relative address first, then substitution [cours p.45,
    /// manual_1961 p.30, bosset p.351].
    fn resolve(self: *ProgramDistributor, core: *Journal, origin: Address, operand: instruction_word.Operand) journal.Error!Address {
        if (operand.relative) self.calculated = true;
        const address = operand.located(origin);
        return if (operand.substituted) (try core.read(address)).address else address;
    }

    fn resolveDirective(self: *ProgramDistributor, core: *Journal, origin: Address, characteristic: u20) journal.Error!u20 {
        var parts: instruction_word.OperandDirective = @bitCast(characteristic);
        parts.operand = .{ .address = try self.resolve(core, origin, parts.operand) };
        return @bitCast(parts);
    }

    fn activate(self: *ProgramDistributor, number: element.Number, address: Address) void {
        self.sequences[number].next = address;
        self.requests.set(number);
    }

    fn store(self: *ProgramDistributor, core: *Journal, address: Address, word: Catena) Error!void {
        try core.write(address, word);
        self.output = word;
    }
};

/// An element that exists only as two image words in core. They play the parts of
/// registers B and C, and the leftmost bit of the first is the occupation mark
/// [cours p.27, p.31, plate 4] (`occupation-mark`).
const VirtualElement = struct {
    image: Address,
    occupied: bool,
    chain: RecallChain,
    loaded: RecallChain,

    const First = packed struct(u24) { sequence: Address, _: u8 = 0, occupied: bool };

    fn load(core: *Journal, image: Address) journal.Error!VirtualElement {
        const first: First = @bitCast(try core.read(image));
        const chain: RecallChain = .{
            .first = first.sequence,
            .last = if (first.sequence == 0) 0 else (try core.read(image +% 1)).address,
        };
        return .{ .image = image, .occupied = first.occupied, .chain = chain, .loaded = chain };
    }

    fn store(self: VirtualElement, core: *Journal) journal.Error!void {
        try core.write(self.image, @bitCast(First{ .sequence = self.chain.first, .occupied = self.occupied }));
        if (self.chain.last != self.loaded.last) try core.write(self.image +% 1, .{ .address = self.chain.last });
    }
};
