//! Paper tape reader, 300 characters a second, and paper tape punch, 25 a second.
//! Three characters go to a word, and neither unit translates them
//! [manual_1961 p.43, p.45, cours p.79].

const std = @import("std");
const Catena = @import("../word/catena.zig").Catena;
const OperandDirective = @import("../word/instruction.zig").OperandDirective;
const punched_tape = @import("../media/punched_tape.zig");
const PunchedTape = punched_tape.PunchedTape;
const Row = punched_tape.Row;
const Time = @import("../central/timing.zig").Time;
const Presence = @import("../central/program_distributor.zig").Presence;
const OperandForm = @import("../code_b/sheet.zig").OperandForm;
const OperatorCall = @import("operator_call.zig").OperatorCall;
const port_module = @import("port.zig");
const Port = port_module.Port;

pub const rows_per_word = 3;

/// Named by code B letters [instructions_fr p.4]. The values are ours
/// (`code-a-values`). None reads backwards (`paper-tape-backwards`).
const ReaderOperation = enum(u3) {
    /// Read X words.
    lir = 0,
    /// Call the operator after a normal end.
    dmn = 1,
    /// Call the operator after an incident.
    dmi = 2,
    _,

    pub fn takesOperand(self: ReaderOperation) bool {
        return self == .lir;
    }
};

const PunchOperation = enum(u3) {
    /// Punch X words.
    pba = 0,
    dmn = 1,
    dmi = 2,
    _,

    pub fn takesOperand(self: PunchOperation) bool {
        return self == .pba;
    }
};

/// Ours, in the manner of the other units (`paper-tape-marks`).
const mark = struct {
    const tape_end: Catena = .marked(&.{ 23, 20 });
    const misread: Catena = port_module.incident.with(22);
    const bad_length: Catena = port_module.incident.with(21);
    const bad_directive: Catena = port_module.incident.with(18);
};

/// What either unit does with a directive. The call for the operator holds back the
/// next words (`paper-tape-call`).
fn receive(unit: anytype, operation: anytype, words: u15, port: *Port) void {
    if (operation.takesOperand()) {
        if (words == 0) return port.finish(mark.bad_length);
        if (unit.call.admit(words)) |due| unit.begin(due, port);
        return;
    }
    switch (operation) {
        .dmn => unit.call.lamp = .green,
        .dmi => unit.call.lamp = .red,
        else => return port.finish(mark.bad_directive),
    }
    port.finish(.blank);
}

pub const Reader = struct {
    pub const presence: Presence = .takes_operand;
    pub const code_b = OperandForm(ReaderOperation);

    gpa: std.mem.Allocator,
    tape: PunchedTape = .{},
    /// Set by the operator to suit the tape [manual_1961 p.43].
    channels: Channels = 8,
    call: OperatorCall(u15) = .{},
    words_left: u15 = 0,
    word: Catena = .blank,
    /// Characters in `word`.
    count: usize = 0,
    /// Why the tape stopped early.
    trouble: ?Catena = null,
    stopped: bool = true,
    /// Words on their way to core.
    sending: usize = 0,

    pub const Channels = u4;

    pub fn init(setup: port_module.Setup) port_module.Error!Reader {
        return .{ .gpa = setup.gpa };
    }

    pub fn deinit(self: *Reader) void {
        self.tape.deinit(self.gpa);
        self.* = undefined;
    }

    pub fn load(self: *Reader, tape: PunchedTape) void {
        self.tape.deinit(self.gpa);
        self.tape = tape;
    }

    pub fn takeMedia(self: *Reader, previous: *Reader) void {
        std.mem.swap(PunchedTape, &self.tape, &previous.tape);
        self.tape.position = 0;
        self.channels = previous.channels;
    }

    pub fn handle(self: *Reader, input: port_module.Input, port: *Port) port_module.Error!void {
        switch (input) {
            .directive => |bits| {
                const directive: OperandDirective = @bitCast(bits);
                receive(self, @as(ReaderOperation, @fromBackingInt(directive.code)), directive.operand.address, port);
            },
            .woken => if (self.call.release()) |words| self.begin(words, port),
            .elapsed => {
                if (self.count > 0) {
                    port.write(.{ .register = 0 }, self.word);
                    self.sending += 1;
                    self.words_left -= 1;
                }
                if (self.trouble != null or self.words_left == 0) self.stopped = true else self.passWord(port);
                self.conclude(port);
            },
            .stored => {
                self.sending -= 1;
                self.conclude(port);
            },
            .word, .obeyed => unreachable,
        }
    }

    fn begin(self: *Reader, words: u15, port: *Port) void {
        self.words_left = words;
        self.trouble = null;
        self.stopped = false;
        self.passWord(port);
        self.conclude(port);
    }

    /// The tape runs on while the last word goes to core. It stops before the
    /// character after a bad one, which is not sent, and at the end
    /// [manual_1961 p.45].
    fn passWord(self: *Reader, port: *Port) void {
        self.count = 0;
        var bits: u24 = 0;
        var passed: usize = 0;
        while (passed < rows_per_word and self.trouble == null) {
            const row = self.tape.next() orelse {
                self.trouble = mark.tape_end;
                break;
            };
            passed += 1;
            if (self.channels == 8 and !punched_tape.isOdd(row)) {
                self.trouble = mark.misread;
            } else {
                bits = bits << 8 | self.seen(row);
                self.count += 1;
            }
        }
        if (passed == 0) {
            self.stopped = true;
            return;
        }
        self.word = .fromInt(bits << @intCast(8 * (rows_per_word - self.count) % 24));
        port.wait(rowTime(passed, 300), 0);
    }

    /// What the cells see with the reader set to this width.
    fn seen(self: *const Reader, row: Row) Row {
        return row & @as(Row, @truncate((@as(u16, 1) << self.channels) - 1));
    }

    fn conclude(self: *Reader, port: *Port) void {
        if (self.stopped and self.sending == 0) port.finish(self.trouble orelse .blank);
    }
};

pub const Punch = struct {
    pub const presence: Presence = .takes_operand;
    pub const code_b = OperandForm(PunchOperation);

    gpa: std.mem.Allocator,
    tape: PunchedTape = .{},
    call: OperatorCall(u15) = .{},
    words_left: u15 = 0,
    word: Catena = .blank,

    pub fn init(setup: port_module.Setup) port_module.Error!Punch {
        return .{ .gpa = setup.gpa };
    }

    pub fn deinit(self: *Punch) void {
        self.tape.deinit(self.gpa);
        self.* = undefined;
    }

    pub fn takeStores(self: *Punch, previous: *Punch) void {
        std.mem.swap(PunchedTape, &self.tape, &previous.tape);
    }

    pub fn handle(self: *Punch, input: port_module.Input, port: *Port) port_module.Error!void {
        switch (input) {
            .directive => |bits| {
                const directive: OperandDirective = @bitCast(bits);
                receive(self, @as(PunchOperation, @fromBackingInt(directive.code)), directive.operand.address, port);
            },
            .woken => if (self.call.release()) |words| self.begin(words, port),
            .word => |delivery| {
                self.word = delivery.word;
                port.wait(rowTime(rows_per_word, 25), 0);
            },
            .elapsed => {
                const bits = self.word.toInt();
                try self.tape.rows.appendSlice(self.gpa, &.{ @truncate(bits >> 16), @truncate(bits >> 8), @truncate(bits) });
                self.words_left -= 1;
                if (self.words_left > 0) port.read(.{ .register = 0 }) else port.finish(.blank);
            },
            .stored, .obeyed => unreachable,
        }
    }

    fn begin(self: *Punch, words: u15, port: *Port) void {
        self.words_left = words;
        port.read(.{ .register = 0 });
    }
};

/// (`paper-tape-speed`)
fn rowTime(rows: usize, rows_per_second: Time) Time {
    return rows * std.time.ns_per_s / rows_per_second;
}
