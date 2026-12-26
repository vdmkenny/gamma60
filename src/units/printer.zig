//! Line printer: 120 positions, 300 lines a minute, from a drum that never stops
//! [cours p.130-135, manual_1961 p.45-47, davous p.27].

const std = @import("std");
const Catena = @import("../word/catena.zig").Catena;
const character = @import("../word/character.zig");
const OperandDirective = @import("../word/instruction.zig").OperandDirective;
const paper_module = @import("../media/paper.zig");
const Paper = paper_module.Paper;
const Time = @import("../central/timing.zig").Time;
const port_module = @import("port.zig");
const Port = port_module.Port;

/// Named by code B letters [cours p.134]. The values are ours (`code-a-values`).
pub const Operation = enum(u3) {
    /// Skip on the second paper, with the next line printed.
    sdf = 0,
    /// Skip on the first paper, then print a line.
    imp = 1,
    /// Call the operator after an incident.
    dmi = 2,
    /// Call the operator at the end of a file.
    dmf = 3,
    _,

    pub fn hasLength(self: Operation) bool {
        return self == .sdf or self == .imp;
    }
};

const words_per_line = paper_module.line_length / character.per_word;

/// One turn of the drum, at 300 a minute [manual_1961 p.45].
const turn: Time = 200 * std.time.ns_per_ms;
/// Between two lines the paper can move this far without losing a turn
/// [cours p.134].
const free_skip = 10;
/// How far it moves in each further turn [cours p.134].
const skip_per_turn = 50;
const max_skip = 255;
/// The part of a turn left for skipping: ten lines of 4.24 mm at 1.35 m/s
/// [davous p.27] (`printer-cycle`).
const skipping_time: Time = free_skip * 4240 * std.time.ns_per_ms / 1350;

/// Marks [cours p.135].
const mark = struct {
    const control_hole: Catena = .marked(&.{ 23, 1 });
    /// (`skip-limit`)
    const skip_too_long: Catena = port_module.incident.with(21);
    const bad_directive: Catena = port_module.incident.with(18);
};

pub const Printer = struct {
    gpa: std.mem.Allocator,
    paper: Paper = .{},
    lamp: port_module.Lamp = .off,
    /// A skip asked for on the second paper (`second-paper`).
    second_skip: u15 = 0,
    /// A line ordered while the operator is called.
    waiting: ?u15 = null,
    skip: u15 = 0,
    /// The printer's own core store, one line [davous p.10].
    line: paper_module.Line = undefined,
    received: usize = 0,

    const Label = enum(u3) { printed };

    pub fn init(gpa: std.mem.Allocator) Printer {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Printer) void {
        self.paper.deinit(self.gpa);
        self.* = undefined;
    }

    /// The operator presses the start button, which puts out the lamp
    /// [cours p.135].
    pub fn pressStart(self: *Printer) void {
        self.lamp = .off;
    }

    pub fn handle(self: *Printer, input: port_module.Input, port: *Port) std.mem.Allocator.Error!void {
        switch (input) {
            .directive => |bits| self.start(@bitCast(bits), port),
            .woken => if (self.lamp == .off) {
                if (self.waiting) |skip| self.fetchLine(skip, port);
            },
            .word => |delivery| {
                const first = self.received * character.per_word;
                self.line[first..][0..character.per_word].* = character.unpack(delivery.word);
                self.received += 1;
                if (self.received < words_per_line) port.read(.{ .register = 0 }) else self.awaitDrum(port);
            },
            .elapsed => {
                self.paper.line += self.skip;
                try self.paper.print(self.gpa, self.line);
                port.finish(if (self.paper.atControlHole()) mark.control_hole else .blank);
            },
            .stored => unreachable,
        }
    }

    fn start(self: *Printer, directive: OperandDirective, port: *Port) void {
        const operation: Operation = @fromBackingInt(directive.code);
        const length = directive.operand.address;
        if (operation.hasLength() and length > max_skip) return port.finish(mark.skip_too_long);
        switch (operation) {
            .sdf => self.second_skip = length,
            .imp => {
                // The call for the operator holds back the next line only
                // [cours p.135].
                if (self.lamp == .off) self.fetchLine(length, port) else self.waiting = length;
                return;
            },
            .dmi => self.lamp = .red,
            .dmf => self.lamp = .green,
            _ => return port.finish(mark.bad_directive),
        }
        port.finish(.blank);
    }

    fn fetchLine(self: *Printer, skip: u15, port: *Port) void {
        self.waiting = null;
        self.skip = skip;
        self.received = 0;
        port.read(.{ .register = 0 });
    }

    /// The line is printed in the next turn of the drum, or later if either paper
    /// has far to go.
    fn awaitDrum(self: *Printer, port: *Port) void {
        const longest = @max(self.skip, self.second_skip);
        self.second_skip = 0;
        const further_turns = if (longest > free_skip) std.math.divCeil(Time, longest, skip_per_turn) catch unreachable else 0;
        const next_turn = turn - port.now % turn;
        port.wait(next_turn + further_turns * turn + turn - skipping_time, @backingInt(Label.printed));
    }
};
