//! Line printer: 120 positions, 300 lines a minute, from a drum that never stops
//! [cours p.130-135, manual_1961 p.45-47, davous p.27].

const std = @import("std");
const Catena = @import("../word/catena.zig").Catena;
const character = @import("../word/character.zig");
const OperandDirective = @import("../word/instruction.zig").OperandDirective;
const paper_module = @import("../media/paper.zig");
const Paper = paper_module.Paper;
const Time = @import("../central/timing.zig").Time;
const Presence = @import("../central/program_distributor.zig").Presence;
const OperandForm = @import("../code_b/sheet.zig").OperandForm;
const OperatorCall = @import("operator_call.zig").OperatorCall;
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

    pub fn takesOperand(self: Operation) bool {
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
    const exceptional = 23;
    const first_hole = 1;
    const second_hole = 2;
    /// (`skip-limit`)
    const skip_too_long: Catena = port_module.incident.with(21);
    const bad_directive: Catena = port_module.incident.with(18);
};

pub const Printer = struct {
    pub const presence: Presence = .takes_operand;
    pub const code_b = OperandForm(Operation);

    gpa: std.mem.Allocator,
    paper: Paper = .{},
    /// The second drive is an option [cours p.130-134].
    second: ?SecondPaper = null,
    /// Holds back the skip of the next line.
    call: OperatorCall(u15) = .{},
    /// A skip asked for on the second paper.
    second_skip: u15 = 0,
    skip: u15 = 0,
    /// The printer's own core store, one line [davous p.10].
    line: paper_module.Line = undefined,
    received: usize = 0,

    const Label = enum(u3) { printed };

    /// Lies beside the first, or over it if it begins at column 0 (`second-paper`).
    pub const SecondPaper = struct { paper: Paper = .{}, first_column: usize };

    pub fn init(setup: port_module.Setup) port_module.Error!Printer {
        return .{ .gpa = setup.gpa };
    }

    pub fn deinit(self: *Printer) void {
        self.paper.deinit(self.gpa);
        if (self.second) |*second| second.paper.deinit(self.gpa);
        self.* = undefined;
    }

    /// The second drive is loaded alike, with nothing printed.
    pub fn takeMedia(self: *Printer, previous: *Printer) void {
        if (previous.second) |second| self.second = .{ .first_column = second.first_column };
    }

    pub fn takeStores(self: *Printer, previous: *Printer) void {
        std.mem.swap(Paper, &self.paper, &previous.paper);
        std.mem.swap(?SecondPaper, &self.second, &previous.second);
    }

    pub fn handle(self: *Printer, input: port_module.Input, port: *Port) port_module.Error!void {
        switch (input) {
            .directive => |bits| self.start(@bitCast(bits), port),
            .woken => if (self.call.release()) |skip| self.fetchLine(skip, port),
            .word => |delivery| {
                const first = self.received * character.per_word;
                self.line[first..][0..character.per_word].* = character.unpack(delivery.word);
                self.received += 1;
                if (self.received < words_per_line) port.read(.{ .register = 0 }) else self.awaitDrum(port);
            },
            .elapsed => port.finish(try self.print()),
            .stored, .obeyed => unreachable,
        }
    }

    /// Both papers get the same strokes of the hammers, wherever they lie.
    fn print(self: *Printer) std.mem.Allocator.Error!Catena {
        var marks: Catena = .blank;
        var line = self.line;
        if (self.second) |*second| {
            var other = line;
            @memset(other[0..second.first_column], character.space);
            if (second.first_column > 0) @memset(line[second.first_column..], character.space);
            second.paper.line += self.second_skip;
            try second.paper.print(self.gpa, other);
            if (second.paper.atControlHole()) marks = marks.with(mark.exceptional).with(mark.second_hole);
        }
        self.second_skip = 0;
        self.paper.line += self.skip;
        try self.paper.print(self.gpa, line);
        if (self.paper.atControlHole()) marks = marks.with(mark.exceptional).with(mark.first_hole);
        return marks;
    }

    fn start(self: *Printer, directive: OperandDirective, port: *Port) void {
        const operation: Operation = @fromBackingInt(directive.code);
        const length = directive.operand.address;
        if (operation.takesOperand() and length > max_skip) return port.finish(mark.skip_too_long);
        switch (operation) {
            .sdf => self.second_skip = length,
            .imp => {
                // The call for the operator holds back the next line only
                // [cours p.135].
                if (self.call.admit(length)) |skip| self.fetchLine(skip, port);
                return;
            },
            .dmi => self.call.lamp = .red,
            .dmf => self.call.lamp = .green,
            _ => return port.finish(mark.bad_directive),
        }
        port.finish(.blank);
    }

    fn fetchLine(self: *Printer, skip: u15, port: *Port) void {
        self.skip = skip;
        self.received = 0;
        port.read(.{ .register = 0 });
    }

    /// The line is printed in the next turn of the drum, or later if either paper
    /// has far to go.
    fn awaitDrum(self: *Printer, port: *Port) void {
        const longest = @max(self.skip, self.second_skip);
        const further_turns = if (longest > free_skip) std.math.divCeil(Time, longest, skip_per_turn) catch unreachable else 0;
        const next_turn = turn - port.now % turn;
        port.wait(next_turn + further_turns * turn + turn - skipping_time, @backingInt(Label.printed));
    }
};
