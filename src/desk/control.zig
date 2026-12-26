//! What the operator can do to the machine from the desk, without any display.
//!
//! The desk could stop the machine at every cycle, at every elementary
//! instruction, at every complete instruction, at an address, or at an
//! instruction set on its keys, and could put any word at any address of core or
//! of the register matrices, and it switched the machine on [davous p.35]. A button
//! started programmes [maitre software page].

const std = @import("std");
const catena = @import("../word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const element = @import("../central/element.zig");
const machine_module = @import("../machine.zig");
const Machine = machine_module.Machine;
const Program = @import("../code_b/assembler.zig").Program;
const Desk = @import("../units/desk.zig").Desk;
const port = @import("../units/port.zig");
const tape_drive = @import("../units/tape_drive.zig");
const timing = @import("../central/timing.zig");
const Time = timing.Time;

/// When a running machine halts by itself.
pub const Mode = enum {
    /// Only when nothing is left to do.
    continuous,
    each_cycle,
    each_instruction,
    /// At each directive or end of sequence, which is where Bull's complete
    /// instructions end [cours p.16, manual_1961 p.28].
    each_complete_instruction,
    /// After the instruction at the address on the keys.
    at_address,
    /// After an instruction equal to the word on the keys.
    at_instruction,
};

pub const State = enum { off, halted, running, at_rest, faulted };

/// How far the machine has been switched on (`power-sequence`).
pub const Power = enum { off, supplied, on };

/// A current-address register of an element.
pub const Register = struct { number: element.Number, index: u2 };

/// What the keys that read and write are set to.
pub const Target = union(enum) { core, register: Register };

/// A stretch of autonomous work by an element, for the activity record.
pub const Work = struct { number: element.Number, begin: Time, end: ?Time };

pub const Control = struct {
    gpa: std.mem.Allocator,
    config: machine_module.Config,
    program: Program,
    machine: Machine,
    state: State = .halted,
    power: Power = .on,
    /// Where the programme begins, null if there is none yet.
    entry: ?Address = null,
    /// The Program Distributor has been sent to the first instruction.
    begun: bool = false,
    mode: Mode = .continuous,
    /// Halt after the next instruction, whatever the mode.
    single: bool = false,
    /// Set on the desk's keys.
    keyed_address: Address = 0,
    target: Target = .core,
    keyed_word: Catena = .blank,
    /// Machine time that has been played, which may be past the last event.
    clock: Time = 0,
    last_instruction: ?Machine.Observer.Instruction = null,
    fault: ?Machine.Error = null,
    works: std.ArrayList(Work) = .empty,
    /// The observer has seen the event that this mode halts on.
    halt_due: bool = false,
    out_of_memory: bool = false,

    /// How many stretches of work are remembered.
    const work_capacity = 4096;

    /// `program` must outlive the control. Call `attach` once it has its final
    /// address.
    pub fn init(gpa: std.mem.Allocator, config: machine_module.Config, program: Program) !Control {
        return .{ .gpa = gpa, .config = config, .program = program, .machine = try .init(gpa, config) };
    }

    pub fn deinit(self: *Control) void {
        self.works.deinit(self.gpa);
        self.machine.deinit();
        self.* = undefined;
    }

    /// Clears every store but the tapes, which are rewound, and places the program.
    pub fn reset(self: *Control) !void {
        if (self.power != .on) return;
        try self.renew(.cleared);
        try self.machine.load(self.program.origin, self.program.words);
        self.entry = if (self.program.words.len > 0) self.program.origin else null;
    }

    /// Back to the state after switching on, with or without what core, drums and
    /// paper hold.
    fn renew(self: *Control, stores: enum { cleared, kept }) !void {
        var machine: Machine = try .init(self.gpa, self.config);
        if (stores == .kept) machine.takeStores(&self.machine);
        machine.takeMedia(&self.machine);
        if (stores == .cleared) if (machine.first(Desk)) |desk| {
            desk.reader.position = 0;
        };
        self.machine.deinit();
        self.machine = machine;
        self.machine.observer = .{ .context = self, .notify = observe };
        self.state = if (self.power == .on) .halted else .off;
        self.begun = false;
        self.clock = 0;
        self.last_instruction = null;
        self.fault = null;
        self.halt_due = false;
        self.single = false;
        self.works.clearRetainingCapacity();
    }

    /// Everything stops at once. Registers are lost; magnetic cores keep their words
    /// (`power-sequence`).
    pub fn switchOff(self: *Control) !void {
        self.power = .off;
        try self.renew(.kept);
    }

    pub fn switchOnSupplies(self: *Control) void {
        if (self.power == .off) self.power = .supplied;
    }

    /// Does nothing before the supplies are on.
    pub fn startClock(self: *Control) void {
        if (self.power != .supplied) return;
        self.power = .on;
        self.state = .halted;
    }

    /// The operator's intervention: a programme starts at the address on the keys,
    /// also while others run (`operator-intervention`).
    pub fn intervene(self: *Control) !void {
        switch (self.state) {
            .off, .faulted => return,
            .halted, .running, .at_rest => {},
        }
        try self.machine.intervene(self.keyed_address);
        if (!self.begun) self.entry = self.keyed_address;
        self.begun = true;
        self.state = .running;
    }

    /// There is a programme to run or to go on with.
    pub fn canRun(self: *const Control) bool {
        return self.state == .halted and (self.begun or self.entry != null);
    }

    pub fn run(self: *Control) !void {
        if (!self.canRun()) return;
        if (!self.begun) {
            try self.machine.start(self.entry.?);
            self.begun = true;
        }
        self.state = .running;
    }

    /// Carries out one instruction.
    pub fn step(self: *Control) !void {
        if (!self.canRun()) return;
        self.single = true;
        try self.run();
    }

    pub fn halt(self: *Control) void {
        if (self.state == .running) self.state = .halted;
    }

    /// Lets the machine run for `duration`, or until its mode halts it.
    pub fn play(self: *Control, duration: Time) !void {
        if (self.state != .running) return;
        const target = if (self.mode == .each_cycle) timing.nextCycle(self.clock + 1) else self.clock + duration;
        while (self.machine.nextEventTime()) |time| {
            if (time > target) break;
            self.machine.advance() catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => {
                    self.fault = err;
                    self.state = .faulted;
                },
            };
            if (self.out_of_memory) return error.OutOfMemory;
            if (self.state == .faulted or self.halt_due) {
                self.clock = self.machine.now;
                self.halt_due = false;
                self.single = false;
                if (self.state == .running) self.state = .halted;
                return;
            }
        } else {
            self.clock = self.machine.now;
            self.state = .at_rest;
            return;
        }
        self.clock = target;
        if (self.mode == .each_cycle) self.state = .halted;
    }

    /// Core and registers are read and written while the machine is stopped
    /// [maitre software page].
    pub fn canForce(self: *const Control) bool {
        return self.power == .on and self.state != .running;
    }

    /// Puts the word on the keys at the address on the keys, or its address part in
    /// the register chosen. The machine forms the check digit [davous p.35].
    pub fn force(self: *Control) !void {
        switch (self.target) {
            .core => try self.machine.core.write(self.keyed_address, self.keyed_word),
            .register => |register| self.machine.registers[register.number][register.index] = self.keyed_word.address,
        }
    }

    /// Brings the word at the address on the keys, or the register chosen, to the
    /// keys.
    pub fn display(self: *Control) !void {
        self.keyed_word = switch (self.target) {
            .core => try self.machine.core.read(self.keyed_address),
            .register => |register| .{ .address = self.machine.registers[register.number][register.index] },
        };
    }

    /// An element's last marks include the one for incidents.
    pub fn hasElementIncident(self: *const Control) bool {
        for (self.machine.installed.items) |number| {
            if (self.machine.elements[number].?.qualitative.has(port.incident_position)) return true;
        }
        return false;
    }

    /// Strikes a key of the typewriter. False if it had no effect.
    pub fn strike(self: *Control, key: Desk.Key) !bool {
        if (self.power != .on) return false;
        const number = self.machine.find(Desk) orelse return false;
        const accepted = try self.machine.first(Desk).?.strike(key);
        if (accepted and key == .end_of_line) {
            try self.machine.wake(number);
            self.goOn();
        }
        return accepted;
    }

    pub fn switchReader(self: *Control, on: bool) !void {
        const number = self.machine.find(Desk) orelse return;
        self.machine.first(Desk).?.reader_on = on;
        try self.machine.wake(number);
        self.goOn();
    }

    /// Shuts the door of a drive that called the operator. Work that waited for it
    /// goes on.
    pub fn closeDoor(self: *Control, number: tape_drive.Number) !void {
        try self.machine.closeDoor(number);
        self.goOn();
    }

    /// Presses the start button of a unit that called the operator.
    pub fn pressStart(self: *Control, number: element.Number) !void {
        try self.machine.pressStart(number);
        self.goOn();
    }

    fn goOn(self: *Control) void {
        if (self.state == .at_rest) self.state = .running;
    }

    fn observe(context: *anyopaque, machine: *const Machine, note: Machine.Observer.Note) void {
        const self: *Control = @ptrCast(@alignCast(context));
        switch (note) {
            .instruction => |done| {
                self.last_instruction = done;
                self.halt_due = self.single or self.haltsAfter(done);
            },
            .started => |number| self.remember(.{ .number = number, .begin = machine.now, .end = null }),
            .finished => |done| self.endWork(done.number, machine.now),
            .transfer => {},
        }
    }

    fn haltsAfter(self: *const Control, done: Machine.Observer.Instruction) bool {
        return switch (self.mode) {
            .continuous, .each_cycle => false,
            .each_instruction => true,
            .each_complete_instruction => done.outcome == .directive or done.outcome == .leave,
            .at_address => done.address == self.keyed_address,
            .at_instruction => done.word == self.keyed_word,
        };
    }

    fn remember(self: *Control, work: Work) void {
        if (self.works.items.len == work_capacity) self.works.replaceRangeAssumeCapacity(0, work_capacity / 2, &.{});
        self.works.append(self.gpa, work) catch {
            self.out_of_memory = true;
        };
    }

    fn endWork(self: *Control, number: element.Number, time: Time) void {
        var index = self.works.items.len;
        while (index > 0) {
            index -= 1;
            const work = &self.works.items[index];
            if (work.number != number) continue;
            work.end = time;
            return;
        }
    }
};

const assembler = @import("../code_b/assembler.zig");
const character = @import("../word/character.zig");

const Bench = struct {
    control: Control,

    const source =
        \\.origin 100
        \\LOGI
        \\
        \\  PC    500
        \\ TKL  01  L
        \\  PC    500
        \\STOP
    ;

    fn init(self: *Bench) !void {
        var diagnostic: assembler.Diagnostic = .{};
        const program = try assembler.assemble(std.testing.allocator, source, &diagnostic);
        self.control = try .init(std.testing.allocator, .{}, program);
        try self.control.reset();
    }

    fn deinit(self: *Bench) void {
        self.control.program.deinit(std.testing.allocator);
        self.control.deinit();
    }

    /// Addresses at which the machine halts until it comes to rest.
    fn halts(self: *Bench, mode: Mode, found: []Address) ![]Address {
        self.control.mode = mode;
        var count: usize = 0;
        while (true) {
            try self.control.run();
            try self.control.play(std.time.ns_per_s);
            if (self.control.state != .halted) return found[0..count];
            found[count] = self.control.last_instruction.?.address;
            count += 1;
        }
    }
};

test "the step modes halt where Bull says" {
    const cases = [_]struct { Mode, []const Address }{
        .{ .continuous, &.{} },
        .{ .each_instruction, &.{ 100, 101, 102, 103, 104, 105 } },
        .{ .each_complete_instruction, &.{ 100, 103, 105 } },
        .{ .at_address, &.{104} },
        .{ .at_instruction, &.{ 102, 104 } },
    };
    for (cases) |case| {
        var bench: Bench = undefined;
        try bench.init();
        defer bench.deinit();
        bench.control.keyed_address = 104;
        try bench.control.display();
        var buffer: [16]Address = undefined;
        try std.testing.expectEqualSlices(Address, case[1], try bench.halts(case[0], &buffer));
        try std.testing.expectEqual(State.at_rest, bench.control.state);
        try std.testing.expectEqual(2, (try bench.control.machine.core.read(500)).address);
    }
}

test "a single step halts after one instruction and leaves the mode alone" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    for ([_]Address{ 100, 101 }) |address| {
        try bench.control.step();
        try bench.control.play(std.time.ns_per_s);
        try std.testing.expectEqual(State.halted, bench.control.state);
        try std.testing.expectEqual(address, bench.control.last_instruction.?.address);
    }
    try bench.control.run();
    try bench.control.play(std.time.ns_per_s);
    try std.testing.expectEqual(State.at_rest, bench.control.state);
}

test "stepping by cycle advances one cycle at a time" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    bench.control.mode = .each_cycle;
    for (1..4) |count| {
        try bench.control.run();
        try bench.control.play(0);
        try std.testing.expectEqual(timing.cycles(count), bench.control.clock);
        try std.testing.expectEqual(State.halted, bench.control.state);
    }
}

test "a forced word is stored, and a fault is kept for the lamps" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    bench.control.keyed_address = 102;
    bench.control.keyed_word = .fromInt(0xBE0000);
    try bench.control.force();
    try bench.control.run();
    try bench.control.play(std.time.ns_per_s);
    try std.testing.expectEqual(State.faulted, bench.control.state);
    try std.testing.expectEqual(error.UnassignedCode, bench.control.fault.?);
}

test "a machine switched off keeps core and loses registers" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const control = &bench.control;
    try control.run();
    try control.play(std.time.ns_per_s);
    control.target = .{ .register = .{ .number = 4, .index = 3 } };
    control.keyed_word = .{ .address = 1234 };
    try control.force();
    try std.testing.expectEqual(1234, control.machine.registers[4][3]);

    try control.switchOff();
    try control.run();
    control.startClock();
    try std.testing.expectEqual(State.off, control.state);
    control.switchOnSupplies();
    control.startClock();
    try std.testing.expectEqual(State.halted, control.state);
    try std.testing.expectEqual(0, control.machine.registers[4][3]);
    try std.testing.expectEqual(2, (try control.machine.core.read(500)).address);
    try control.run();
    try control.play(std.time.ns_per_s);
    try std.testing.expectEqual(4, (try control.machine.core.read(500)).address);
}

test "a loader set on the keys brings in a programme from paper tape" {
    const gpa = std.testing.allocator;
    var diagnostic: assembler.Diagnostic = .{};
    const loader = try assembler.assemble(gpa,
        \\.origin 10
        \\PUPI
        \\
        \\   G0  1000
        \\ LIRB     1
        \\  01   1000
        \\  31     13
    , &diagnostic);
    defer loader.deinit(gpa);
    var control: Control = try .init(gpa, .{}, .{ .origin = 0, .words = &.{} });
    defer control.deinit();
    try control.switchOff();
    control.machine.first(Desk).?.reader = try .fromText(gpa, "00000000\n34000000\n\nORDER\n");
    control.switchOnSupplies();
    control.startClock();
    for (loader.words, loader.origin..) |word, address| {
        control.keyed_address = @intCast(address);
        control.keyed_word = word;
        try control.force();
    }
    try control.switchReader(true);
    try control.run();
    try std.testing.expectEqual(State.halted, control.state);
    control.keyed_address = loader.origin;
    try control.intervene();
    try control.play(std.time.ns_per_min);
    try std.testing.expectEqual(State.at_rest, control.state);
    try std.testing.expectEqual(1001, control.last_instruction.?.address);
    try std.testing.expect(!control.machine.first(Desk).?.reader.isAtEnd());
}

test "the operator starts a second programme while the first one waits" {
    const gpa = std.testing.allocator;
    var diagnostic: assembler.Diagnostic = .{};
    const program = try assembler.assemble(gpa,
        \\.origin 100
        \\PUPI
        \\
        \\   G0   500
        \\ LIRN     1
        \\STOP
        \\LOGI
        \\
        \\  PC    501
        \\STOP
    , &diagnostic);
    defer program.deinit(gpa);
    var control: Control = try .init(gpa, .{}, program);
    defer control.deinit();
    try control.reset();
    try control.run();
    try control.play(std.time.ns_per_s);
    try std.testing.expect(control.machine.first(Desk).?.awaitsOperator());
    control.keyed_address = 105;
    try control.intervene();
    try control.play(std.time.ns_per_s);
    try std.testing.expectEqual(1, (try control.machine.core.read(501)).address);
    try std.testing.expect(control.machine.first(Desk).?.awaitsOperator());
}

test "an intervention comes before the requests of busy elements" {
    const gpa = std.testing.allocator;
    var diagnostic: assembler.Diagnostic = .{};
    const program = try assembler.assemble(gpa,
        \\.origin 100
        \\LOGI
        \\
        \\ TKL  01  L
        \\  31    102
        \\PUPI
        \\
        \\ VOY     11
        \\STOP
    , &diagnostic);
    defer program.deinit(gpa);
    var control: Control = try .init(gpa, .{}, program);
    defer control.deinit();
    try control.reset();
    try control.run();
    try control.play(std.time.ns_per_ms);
    control.keyed_address = 104;
    try control.intervene();
    try control.play(std.time.ns_per_ms);
    try std.testing.expectEqual(State.running, control.state);
    try std.testing.expectEqual(1, control.machine.first(Desk).?.lamps[0]);
}

test "a programme lights the desk's lamps and tests its switches" {
    const gpa = std.testing.allocator;
    var diagnostic: assembler.Diagnostic = .{};
    const program = try assembler.assemble(gpa,
        \\.origin 100
        \\PUPI
        \\
        \\ VOY     23
        \\ VOY     28
        \\ VOY    123
        \\ COM
        \\  04    108
        \\STOP
        \\ VOY     81
        \\ VOY     90
        \\STOP
    , &diagnostic);
    defer program.deinit(gpa);
    var control: Control = try .init(gpa, .{}, program);
    defer control.deinit();
    try control.reset();
    for ([_]u8{ 0, 1 }, [_]bool{ false, true }) |last_row, set| {
        control.machine.first(Desk).?.switches[3] = set;
        try control.reset();
        try control.run();
        try control.play(std.time.ns_per_s);
        try std.testing.expectEqual(State.at_rest, control.state);
        try std.testing.expectEqual([8]u8{ 0, 0b1000_0000, 0, 0, 0, 0, 0, last_row }, control.machine.first(Desk).?.lamps);
        try std.testing.expectEqual(set, control.hasElementIncident());
    }
}

test "an order typed at the desk lets the programme go on" {
    const gpa = std.testing.allocator;
    var diagnostic: assembler.Diagnostic = .{};
    const program = try assembler.assemble(gpa,
        \\.origin 100
        \\PUPI
        \\
        \\   G0   500
        \\ LIRN     2
        \\   G0   500
        \\ TAPN     2
        \\STOP
    , &diagnostic);
    defer program.deinit(gpa);
    var control: Control = try .init(gpa, .{}, program);
    defer control.deinit();
    try control.reset();
    try control.run();
    try control.play(std.time.ns_per_s);
    try std.testing.expect(control.machine.first(Desk).?.awaitsOperator());

    try std.testing.expect(!try control.strike(.{ .character = character.codeOf('A').? }));
    for ("1259") |typed| try std.testing.expect(try control.strike(.{ .character = character.codeOf(typed).? }));
    try std.testing.expect(try control.strike(.backspace));
    try std.testing.expect(try control.strike(.end_of_line));
    try control.play(std.time.ns_per_min);
    try std.testing.expectEqual(State.at_rest, control.state);
    try std.testing.expectEqual(0, (try control.machine.core.read(500)).toInt());
    try std.testing.expectEqual(0x000125, (try control.machine.core.read(501)).toInt());
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try control.machine.first(Desk).?.log.writeText(&text.writer);
    try std.testing.expectEqualStrings("125\n000000000125\n", text.written());
}

test "the desk converses in characters and binary, and refuses a line too long" {
    const gpa = std.testing.allocator;
    var diagnostic: assembler.Diagnostic = .{};
    const program = try assembler.assemble(gpa,
        \\.origin 100
        \\PUPI
        \\
        \\   G0   500
        \\ LIR      2
        \\   G0   500
        \\ TAPB     2
        \\ TAP     19
        \\STOP
    , &diagnostic);
    defer program.deinit(gpa);
    var control: Control = try .init(gpa, .{}, program);
    defer control.deinit();
    try control.reset();
    control.machine.first(Desk).?.reader = try .fromText(gpa, "abcde\n");
    control.machine.first(Desk).?.reader_on = true;
    try control.run();
    try control.play(std.time.ns_per_min);
    try std.testing.expectEqual(State.at_rest, control.state);
    try std.testing.expect(control.hasElementIncident());
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try control.machine.first(Desk).?.log.writeText(&text.writer);
    try std.testing.expectEqualStrings("ABCDE\n0102030405000000\n", text.written());
}
