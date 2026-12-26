//! What the operator can do to the machine from the desk, without any display.
//!
//! The desk could stop the machine at every cycle, at every elementary
//! instruction, at every complete instruction, at an address, or at an
//! instruction set on its keys, and could put any word at any address
//! [davous p.35].

const std = @import("std");
const catena = @import("../word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const element = @import("../central/element.zig");
const machine_module = @import("../machine.zig");
const Machine = machine_module.Machine;
const Program = @import("../code_b/assembler.zig").Program;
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

pub const State = enum { halted, running, at_rest, faulted };

/// A stretch of autonomous work by an element, for the activity record.
pub const Work = struct { number: element.Number, begin: Time, end: ?Time };

pub const Control = struct {
    gpa: std.mem.Allocator,
    config: machine_module.Config,
    program: Program,
    machine: Machine,
    state: State = .halted,
    mode: Mode = .continuous,
    /// Halt after the next instruction, whatever the mode.
    single: bool = false,
    /// Set on the desk's keys.
    keyed_address: Address = 0,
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

    /// Clears every store but the tapes, places the program and readies its first instruction.
    pub fn reset(self: *Control) !void {
        var machine: Machine = try .init(self.gpa, self.config);
        errdefer machine.deinit();
        try machine.load(self.program.origin, self.program.words);
        machine.takeTapes(&self.machine);
        self.machine.deinit();
        self.machine = machine;
        self.machine.observer = .{ .context = self, .notify = observe };
        self.state = .halted;
        self.clock = 0;
        self.last_instruction = null;
        self.fault = null;
        self.halt_due = false;
        self.single = false;
        self.works.clearRetainingCapacity();
        try self.machine.start(self.program.origin);
    }

    pub fn run(self: *Control) void {
        if (self.state == .halted) self.state = .running;
    }

    /// Carries out one instruction.
    pub fn step(self: *Control) void {
        if (self.state != .halted) return;
        self.single = true;
        self.run();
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

    /// Puts the word on the keys at the address on the keys. The check digit is
    /// formed by the machine [davous p.35].
    pub fn force(self: *Control) !void {
        try self.machine.core.write(self.keyed_address, self.keyed_word);
    }

    /// Brings the word at the address on the keys to the keys.
    pub fn display(self: *Control) !void {
        self.keyed_word = try self.machine.core.read(self.keyed_address);
    }

    /// Shuts the door of a drive that called the operator. Work that waited for it
    /// goes on.
    pub fn closeDoor(self: *Control, number: tape_drive.Number) !void {
        try self.machine.closeDoor(number);
        self.goOn();
    }

    /// Presses the start button of a printer that called the operator.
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
            self.control.run();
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
        bench.control.step();
        try bench.control.play(std.time.ns_per_s);
        try std.testing.expectEqual(State.halted, bench.control.state);
        try std.testing.expectEqual(address, bench.control.last_instruction.?.address);
    }
    bench.control.run();
    try bench.control.play(std.time.ns_per_s);
    try std.testing.expectEqual(State.at_rest, bench.control.state);
}

test "stepping by cycle advances one cycle at a time" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    bench.control.mode = .each_cycle;
    for (1..4) |count| {
        bench.control.run();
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
    bench.control.keyed_word = .fromInt(0xE00000);
    try bench.control.force();
    bench.control.run();
    try bench.control.play(std.time.ns_per_s);
    try std.testing.expectEqual(State.faulted, bench.control.state);
    try std.testing.expectEqual(error.UnassignedCode, bench.control.fault.?);
}
