//! The whole machine: owns the parts, carries orders between them and keeps time.

const std = @import("std");
const catena = @import("word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const CoreStore = @import("central/core_store.zig").CoreStore;
const data = @import("central/data_distributor.zig");
const element = @import("central/element.zig");
const event_queue = @import("central/event_queue.zig");
const instruction = @import("word/instruction.zig");
const Journal = @import("central/journal.zig").Journal;
const program = @import("central/program_distributor.zig");
const ProgramDistributor = program.ProgramDistributor;
const timing = @import("central/timing.zig");
const Time = timing.Time;
const catalogue = @import("units/catalogue.zig");
const Kind = catalogue.Kind;
const Unit = catalogue.Unit;
const port_module = @import("units/port.zig");
const Port = port_module.Port;
const tape_drive = @import("units/tape_drive.zig");
const Tape = @import("media/tape.zig").Tape;

pub const Element = struct {
    /// Position of its unit in `Machine.units`.
    unit: usize,
    /// Which element of that unit it is.
    side: u1,
    /// Kept until the next directive replaces it (`qualitative-lifetime`).
    qualitative: Catena = .blank,
    /// Between a directive and the request that follows it.
    working: bool = false,
    /// An instruction that waits for the Program Distributor, with its address.
    dictated: ?struct { instruction: instruction.RegisterInstruction, origin: Address } = null,
};

/// What to build, readable from a ZON file.
pub const Config = struct {
    /// Core blocks of 4,096 words.
    blocks: u4 = 8,
    elements: []const Entry = &.{
        .{ .kind = .arit },
        .{ .kind = .comp },
        .{ .kind = .logi },
        .{ .kind = .trad },
        .{ .kind = .pupi },
        .{ .kind = .pect, .index = 1 },
        .{ .kind = .impr },
        .{ .kind = .leba },
        .{ .kind = .peba },
        .{ .kind = .tamb, .index = 1 },
        .{ .kind = .tamb, .index = 2 },
        .{ .kind = .deru, .index = 1 },
    },

    pub const Entry = struct { kind: Kind, index: u7 = 0 };
};

/// Interpretation takes 6 cycles from request to usable directive [cours p.120],
/// of which reading the instruction takes 3 (`interpretation-time`).
const selection_time = timing.cycle;
const decoding_time = timing.cycle;
const dispatch_time = timing.cycle;
/// Working out a relative address [patent_1959 German version].
const calculation_time = timing.cycle;

pub const Machine = struct {
    gpa: std.mem.Allocator,
    now: Time = 0,
    core: CoreStore,
    /// Shared by the tape selectors, which point to it.
    drives: *tape_drive.Bank,
    units: std.ArrayList(Unit) = .empty,
    elements: [element.max_elements]?Element = @splat(null),
    /// Numbers of the elements present, in the order of the configuration.
    installed: std.ArrayList(element.Number) = .empty,
    presence: [element.max_elements]program.Presence = @splat(.absent),
    registers: data.RegisterMatrix = @splat(@splat(0)),
    distributor: data.DataDistributor = .{},
    program_distributor: ProgramDistributor = .{},
    activity: Activity = .idle,
    journal: Journal = .{},
    events: event_queue.EventQueue(Event) = .{},
    next_free_cycle: Time = 0,
    arbitration_due: bool = false,
    /// Where the operator asked for a sequence that has yet to start.
    intervention: ?Address = null,
    observer: ?Observer = null,

    pub const Error = CoreStore.Error || program.Error || std.mem.Allocator.Error || error{ElementBusy};

    /// What the Program Distributor is doing.
    const Activity = enum { idle, selecting, stepping, obeying, leaving };

    const Event = union(enum) {
        unit: struct { number: element.Number, input: port_module.Input },
        /// A word for the Program Distributor.
        answer: Catena,
        /// The Program Distributor has finished interpreting.
        outcome: program.Outcome,
        select_request,
        arbitrate,
    };

    /// Told of each step, for tracing and for tests.
    pub const Observer = struct {
        context: *anyopaque,
        notify: *const fn (context: *anyopaque, machine: *const Machine, note: Note) void,

        pub const Instruction = struct { address: Address, word: Catena, outcome: program.Outcome };

        pub const Note = union(enum) {
            /// An instruction is over; `ProgramDistributor` shows its effects.
            instruction: Instruction,
            /// An element has received a directive.
            started: element.Number,
            transfer: data.Transfer,
            finished: struct { number: element.Number, qualitative: Catena },
        };
    };

    pub fn init(gpa: std.mem.Allocator, config: Config) !Machine {
        var machine: Machine = blk: {
            const drives = try gpa.create(tape_drive.Bank);
            errdefer gpa.destroy(drives);
            drives.* = .{};
            break :blk .{ .gpa = gpa, .core = try .init(gpa, config.blocks), .drives = drives };
        };
        errdefer machine.deinit();
        for (config.elements) |entry| try machine.install(entry);
        return machine;
    }

    fn install(self: *Machine, entry: Config.Entry) !void {
        try self.units.ensureUnusedCapacity(self.gpa, 1);
        const unit = self.units.items.len;
        for (0..entry.kind.sides()) |side| {
            const number = try entry.kind.unitNumber(entry.index, @intCast(side));
            if (self.elements[number] != null) return error.DuplicateElement;
            try self.installed.append(self.gpa, number);
            self.elements[number] = .{ .unit = unit, .side = @intCast(side) };
        }
        self.units.appendAssumeCapacity(try .init(entry.kind, .{ .gpa = self.gpa, .index = entry.index, .drives = self.drives }));
        for (0..entry.kind.sides()) |side| {
            const number = try entry.kind.unitNumber(entry.index, @intCast(side));
            self.presence[number] = self.units.items[unit].presence();
        }
    }

    pub fn deinit(self: *Machine) void {
        for (self.units.items) |*unit| unit.deinit();
        self.units.deinit(self.gpa);
        self.installed.deinit(self.gpa);
        self.drives.deinit();
        self.gpa.destroy(self.drives);
        self.events.deinit(self.gpa);
        self.distributor.deinit(self.gpa);
        self.core.deinit(self.gpa);
        self.* = undefined;
    }

    pub fn load(self: *Machine, origin: Address, words: []const Catena) !void {
        for (words, origin..) |word, address| {
            try self.core.write(std.math.cast(Address, address) orelse return error.AddressOutOfRange, word);
        }
    }

    /// The operator puts a tape on a drive, which takes charge of it.
    pub fn mount(self: *Machine, number: tape_drive.Number, tape: Tape) error{DriveInUse}!void {
        const drive = self.drives.at(number);
        if (drive.tape != null) return error.DriveInUse;
        drive.tape = tape;
    }

    /// Takes over what the operator has loaded and set on a machine about to be
    /// discarded, which must have been built alike.
    pub fn takeMedia(self: *Machine, previous: *Machine) void {
        std.mem.swap(tape_drive.Bank, self.drives, previous.drives);
        self.drives.restart();
        for (self.units.items, previous.units.items) |*unit, *old| unit.takeMedia(old);
    }

    /// Takes over what such a machine holds without power.
    pub fn takeStores(self: *Machine, previous: *Machine) void {
        std.mem.swap(CoreStore, &self.core, &previous.core);
        for (self.units.items, previous.units.items) |*unit, *old| unit.takeStores(old);
    }

    /// The operator has finished with a drive. Orders may have been waiting for it.
    pub fn closeDoor(self: *Machine, number: tape_drive.Number) Error!void {
        self.drives.at(number).closeDoor(self.now);
        for (self.installed.items) |present| {
            if (Kind.ofNumber(present) == .deru and self.elements[present].?.side == 0) try self.wake(present);
        }
    }

    /// The operator presses the start button of a unit that has one.
    pub fn pressStart(self: *Machine, number: element.Number) Error!void {
        if (self.unitOf(number).?.pressStart()) try self.wake(number);
    }

    /// The number of the first unit of this type.
    pub fn find(self: *Machine, comptime Wanted: type) ?element.Number {
        for (self.installed.items) |number| {
            if (self.unitOf(number).?.as(Wanted) != null) return number;
        }
        return null;
    }

    /// The first unit of this type.
    pub fn first(self: *Machine, comptime Wanted: type) ?*Wanted {
        return self.unitOf(self.find(Wanted) orelse return null).?.as(Wanted);
    }

    /// Tells a unit that something outside the machine has changed.
    pub fn wake(self: *Machine, number: element.Number) Error!void {
        try self.schedule(0, .elapsed, .{ .unit = .{ .number = number, .input = .woken } });
    }

    /// Starts a sequence at `address` on behalf of no element (`cold-start`).
    pub fn start(self: *Machine, address: Address) !void {
        if (self.activity != .idle) return error.AlreadyRunning;
        try self.launch(address);
    }

    /// The operator's intervention starts a sequence as soon as the Program
    /// Distributor is free, before any element's request (`operator-intervention`).
    pub fn intervene(self: *Machine, address: Address) Error!void {
        if (self.activity == .idle) return self.launch(address);
        self.intervention = address;
    }

    fn launch(self: *Machine, address: Address) Error!void {
        self.intervention = null;
        self.program_distributor.serveNone(address);
        self.begin(.stepping);
        try self.transact();
    }

    pub const Stop = enum { at_rest, time_limit };

    /// Runs until nothing is left to happen, or until `limit`. A fault in the
    /// central unit stops the run with an error (`central-faults`).
    pub fn run(self: *Machine, limit: Time) Error!Stop {
        while (self.events.peekTime()) |time| {
            if (time > limit) return .time_limit;
            try self.advance();
        }
        return .at_rest;
    }

    /// Time of the next event, null when the machine is at rest.
    pub fn nextEventTime(self: *Machine) ?Time {
        return self.events.peekTime();
    }

    /// Handles the next event.
    pub fn advance(self: *Machine) Error!void {
        const event = self.events.next() orelse return;
        self.now = event.time;
        try self.handle(event.payload);
    }

    fn handle(self: *Machine, event: Event) Error!void {
        switch (event) {
            .unit => |message| try self.deliver(message.number, message.input),
            .answer => |word| {
                self.journal.answer(word);
                try self.transact();
            },
            .outcome => |outcome| try self.conclude(outcome),
            .select_request => {
                if (self.intervention) |address| return self.launch(address);
                const number = self.mostUrgentRequest();
                if (self.elements[number].?.dictated != null) {
                    self.program_distributor.listen(number);
                    self.begin(.obeying);
                    return self.transact();
                }
                try self.program_distributor.serve(number, self.elements[number].?.qualitative);
                self.begin(.stepping);
                try self.transact();
            },
            .arbitrate => try self.arbitrate(),
        }
    }

    fn deliver(self: *Machine, number: element.Number, input: port_module.Input) Error!void {
        const receiver = self.elements[number].?;
        var port: Port = .{ .now = self.now, .side = receiver.side };
        try self.units.items[receiver.unit].handle(input, &port);
        for (port.orders()) |sent| try self.obey(number - receiver.side + sent.side, sent.order);
    }

    fn obey(self: *Machine, number: element.Number, order: Port.Order) Error!void {
        switch (order) {
            .read => |access| try self.requestTransfer(number, access, .read),
            .write => |writing| try self.requestTransfer(number, writing.access, .{ .write = writing.word }),
            .wait => |waiting| try self.schedule(waiting.duration, .elapsed, .{
                .unit = .{ .number = number, .input = .{ .elapsed = waiting.label } },
            }),
            .dictate => |dictation| {
                self.elements[number].?.dictated = .{
                    .instruction = dictation.instruction,
                    .origin = self.registers[number][dictation.register] -% 1,
                };
                self.program_distributor.requests.set(number);
                try self.attendRequests();
            },
            .finish => |qualitative| {
                const present = &self.elements[number].?;
                present.qualitative = qualitative;
                present.working = false;
                self.program_distributor.requests.set(number);
                self.tell(.{ .finished = .{ .number = number, .qualitative = qualitative } });
                try self.attendRequests();
            },
        }
    }

    /// The unit that answers to this element number.
    pub fn unitOf(self: *Machine, number: element.Number) ?*Unit {
        const present = self.elements[number] orelse return null;
        return &self.units.items[present.unit];
    }

    fn requestTransfer(self: *Machine, number: element.Number, access: Port.Access, operation: data.Request.Operation) Error!void {
        try self.submit(.{
            .element = number,
            .rank = rankOf(number),
            .target = .{ .register = .{ .index = access.register, .step = access.step, .stream = access.stream } },
            .operation = operation,
        });
    }

    fn submit(self: *Machine, request: data.Request) Error!void {
        try self.distributor.submit(self.gpa, request);
        try self.attendTransfers();
    }

    fn attendTransfers(self: *Machine) Error!void {
        if (self.arbitration_due or self.distributor.isIdle()) return;
        self.arbitration_due = true;
        const time = @max(timing.nextCycle(self.now), self.next_free_cycle);
        try self.events.schedule(self.gpa, time, .arbitration, .arbitrate);
    }

    fn arbitrate(self: *Machine) Error!void {
        self.arbitration_due = false;
        const transfer = (try self.distributor.grant(&self.core, &self.registers)).?;
        self.next_free_cycle = self.now + timing.cycle;
        self.tell(.{ .transfer = transfer });
        const event: Event = switch (transfer.request.target) {
            .program => .{ .answer = transfer.word },
            .register => |target| .{ .unit = .{
                .number = transfer.request.element,
                .input = switch (transfer.request.operation) {
                    .read => .{ .word = .{ .stream = target.stream, .word = transfer.word } },
                    .write => .stored,
                },
            } },
        };
        try self.schedule(timing.cycles(transfer.cycles()), .delivery, event);
        try self.attendTransfers();
    }

    fn begin(self: *Machine, activity: Activity) void {
        self.activity = activity;
        self.journal = .{};
    }

    /// Runs the current transaction as far as the words read so far allow, and
    /// keeps its effects only if it completes.
    fn transact(self: *Machine) Error!void {
        var attempt = self.program_distributor;
        const around: ProgramDistributor.Surroundings = .{
            .elements = &self.presence,
            .registers = &self.registers[attempt.serving],
        };
        var origin = attempt.current;
        var word: ?Catena = null;
        const result = switch (self.activity) {
            .stepping => attempt.step(&self.journal, around),
            .obeying => blk: {
                const dictated = self.elements[attempt.serving].?.dictated.?;
                origin = dictated.origin;
                word = (instruction.Instruction{ .register = dictated.instruction }).encode();
                break :blk attempt.obey(&self.journal, around, origin, dictated.instruction);
            },
            .leaving => attempt.leaveSequence(&self.journal),
            .idle, .selecting => unreachable,
        };
        const outcome = result catch |err| switch (err) {
            error.Suspended => return self.submit(self.nextProgramRequest()),
            else => return err,
        };
        self.program_distributor = attempt;
        if (self.activity == .leaving) return self.conclude(outcome);
        self.tell(.{
            .instruction = .{
                .address = origin,
                // The first word an instruction reads is itself.
                .word = word orelse self.journal.answered[0],
                .outcome = outcome,
            },
        });
        var delay = decoding_time;
        if (outcome == .directive) delay += dispatch_time;
        if (attempt.calculated) delay += calculation_time;
        try self.schedule(delay, .elapsed, .{ .outcome = outcome });
    }

    fn nextProgramRequest(self: *const Machine) data.Request {
        const access = self.journal.pending.?;
        const serving = self.program_distributor.serving;
        return .{
            .element = serving,
            .rank = rankOf(serving),
            .target = .{ .program = access.address },
            .operation = access.operation,
        };
    }

    fn conclude(self: *Machine, outcome: program.Outcome) Error!void {
        const serving = self.program_distributor.serving;
        switch (outcome) {
            .proceed => return self.stepOn(serving),
            .load_register => |loading| {
                self.registers[serving][loading.index] = loading.value;
                return self.stepOn(serving);
            },
            .directive => |characteristic| {
                const present = &self.elements[serving].?;
                if (present.working) return error.ElementBusy;
                present.working = true;
                self.tell(.{ .started = serving });
                try self.deliver(serving, .{ .directive = characteristic });
                return self.proceedWith(.leaving);
            },
            .leave => return self.proceedWith(.leaving),
            .idle => {
                self.activity = .idle;
                if (self.intervention) |address| return self.launch(address);
                try self.attendRequests();
            },
        }
    }

    /// The next instruction of the sequence, unless this one was dictated.
    fn stepOn(self: *Machine, serving: element.Number) Error!void {
        if (self.activity != .obeying) return self.proceedWith(.stepping);
        self.elements[serving].?.dictated = null;
        try self.deliver(serving, .obeyed);
        return self.proceedWith(.leaving);
    }

    fn proceedWith(self: *Machine, activity: Activity) Error!void {
        self.begin(activity);
        try self.transact();
    }

    fn attendRequests(self: *Machine) Error!void {
        if (self.activity != .idle or self.program_distributor.requests.count() == 0) return;
        self.activity = .selecting;
        try self.schedule(selection_time, .arbitration, .select_request);
    }

    /// Ties go to the lower number (`priority-order`).
    fn mostUrgentRequest(self: *const Machine) element.Number {
        var requests = self.program_distributor.requests.iterator(.{});
        var best: element.Number = @intCast(requests.next().?);
        while (requests.next()) |index| {
            const candidate: element.Number = @intCast(index);
            if (rankOf(candidate) < rankOf(best)) best = candidate;
        }
        return best;
    }

    /// Sequences without an element come last.
    fn rankOf(number: element.Number) data.Rank {
        return if (Kind.ofNumber(number)) |kind| kind.rank() else data.lowest_rank;
    }

    fn schedule(self: *Machine, delay: Time, phase: event_queue.Phase, event: Event) Error!void {
        try self.events.schedule(self.gpa, self.now + delay, phase, event);
    }

    fn tell(self: *const Machine, note: Observer.Note) void {
        if (self.observer) |observer| observer.notify(observer.context, self, note);
    }
};

/// A random instruction, valid often enough to get somewhere.
fn randomWord(random: std.Random) Catena {
    const operand: instruction.Operand = .{
        .address = random.uintLessThan(Address, 64),
        .relative = random.boolean(),
        .substituted = random.uintLessThan(u8, 4) == 0,
    };
    const word: instruction.Instruction = switch (random.enumValue(std.meta.Tag(instruction.Instruction))) {
        .branch => .{ .branch = .{ .operand = operand, .condition = @fromBackingInt(random.int(u5)) } },
        .cut => .{ .cut = .{ .operand = operand, .awaited = random.int(u2), .kind = @fromBackingInt(random.int(u3)) } },
        .central => .{ .central = .{ .operand = operand, .operation = @fromBackingInt(random.uintLessThan(u5, 20)) } },
        .register => .{ .register = .{
            .operand = operand,
            .register = random.int(u2),
            .operation = random.enumValue(instruction.AddressOperation),
        } },
        .directive => .{ .directive = .{ .characteristic = random.int(u20) } },
    };
    return word.encode();
}

test "random programs fault or run on, but never break the machine" {
    var generator: std.Random.DefaultPrng = .init(1960);
    const random = generator.random();
    var completed: usize = 0;
    for (0..2000) |_| {
        var machine: Machine = try .init(std.testing.allocator, .{ .blocks = 1 });
        defer machine.deinit();
        // A cut on any of the elements, then anything.
        const called: Address = machine.installed.items[random.uintLessThan(usize, machine.installed.items.len)];
        const cut: instruction.Instruction = .{ .cut = .{ .kind = .normal, .operand = .{ .address = called } } };
        try machine.load(0, &.{ cut.encode(), .blank });
        for (2..64) |address| try machine.core.write(@intCast(address), randomWord(random));
        try machine.start(0);
        if (machine.run(5 * std.time.ns_per_ms)) |_| completed += 1 else |_| {}
    }
    try std.testing.expect(completed > 0);
}
