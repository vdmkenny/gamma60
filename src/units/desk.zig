//! The operator's desk as an element: a typewriter of 10 characters a second, with a
//! paper tape reader and punch that keep its pace [davous p.8, p.35, manual_1961 p.47],
//! lamps that programmes light, and switches that they test [maitre software page].
//!
//! No source prints its directives, so they are ours (`desk-directives`).

const std = @import("std");
const catena = @import("../word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const character = @import("../word/character.zig");
const OperandDirective = @import("../word/instruction.zig").OperandDirective;
const PaperTape = @import("../media/paper_tape.zig").PaperTape;
const typescript = @import("../media/typescript.zig");
const Author = typescript.Author;
const Time = @import("../central/timing.zig").Time;
const Presence = @import("../central/program_distributor.zig").Presence;
const OperandForm = @import("../code_b/sheet.zig").OperandForm;
const port_module = @import("port.zig");
const Port = port_module.Port;

/// The three codes in which operator and machine can converse [davous p.35]. Binary
/// is typed in octal (`desk-codes`).
pub const Code = enum {
    alphanumeric,
    numeric,
    binary,

    fn width(self: Code) u5 {
        return switch (self) {
            .alphanumeric => 6,
            .numeric => 4,
            .binary => 3,
        };
    }

    pub fn perWord(self: Code) u5 {
        return 24 / self.width();
    }

    fn accepts(self: Code, typed: character.Code) bool {
        return switch (self) {
            .alphanumeric => true,
            .numeric => typed >= character.digit(0) and typed <= character.digit(9),
            .binary => typed >= character.digit(0) and typed <= character.digit(7),
        };
    }

    fn valueOf(self: Code, typed: character.Code) u24 {
        return if (self == .alphanumeric) typed else typed - character.digit(0);
    }

    fn characterOf(self: Code, value: u24) character.Code {
        return if (self == .alphanumeric) @intCast(value) else character.digit(@intCast(value));
    }
};

/// Named by code B letters, with N or B in C.C. for the numeric and binary codes.
/// LIR is borrowed from the paper tape reader [instructions_fr p.4].
pub const Operation = enum(u3) {
    /// Read an order of X words from the operator.
    lir = 0,
    lirn = 1,
    lirb = 2,
    /// Type X words.
    tap = 3,
    tapn = 4,
    tapb = 5,
    /// Light lamp 1 to 8 of programme 1 to 8, as in 23, or put it out, as in 123.
    voy = 6,
    /// Report which switches are set.
    com = 7,

    pub fn takesOperand(self: Operation) bool {
        return self != .com;
    }

    /// Null if it does not use the typewriter.
    fn code(self: Operation) ?Code {
        return switch (self) {
            .lir, .tap => .alphanumeric,
            .lirn, .tapn => .numeric,
            .lirb, .tapb => .binary,
            .voy, .com => null,
        };
    }
};

/// [davous p.35]
pub const typing_time: Time = 100 * std.time.ns_per_ms;

/// Ours, in the manner of the other elements (`desk-directives`).
const mark = struct {
    const nothing_typed: Catena = .marked(&.{1});
    const bad_operand: Catena = port_module.incident.with(21);
};

pub const Desk = struct {
    pub const presence: Presence = .takes_operand;
    pub const code_b = OperandForm(Operation);

    gpa: std.mem.Allocator,
    log: typescript.Typescript = .{},
    /// The line under the type.
    line: typescript.Line = .{},
    reader: PaperTape = .{},
    /// The reader answers for the operator.
    reader_on: bool = false,
    punched: PaperTape = .{},
    punch_on: bool = false,
    /// Eight for each of eight programmes, lamp 1 in the lowest bit.
    lamps: [8]u8 = @splat(0),
    switches: [6]bool = @splat(false),
    activity: Activity = .idle,
    order: Order = undefined,
    /// A frame is on its way from the reader.
    feeding: bool = false,

    /// While idle, the desk works on its own: the operator can type and punch
    /// without the machine [davous p.8].
    pub const Activity = enum { idle, reading, sending, typing };

    /// The directive being carried out.
    pub const Order = struct {
        code: Code,
        words: usize,
        /// Words already sent to core or received from it.
        done: usize = 0,
        word: Catena = .blank,
        /// Characters of `word` already typed.
        typed: u5 = 0,

        pub fn capacity(self: Order) usize {
            return self.words * self.code.perWord();
        }
    };

    pub const Key = union(enum) { character: character.Code, backspace, end_of_line };

    const Label = enum(u3) { typed, fed };

    pub fn init(setup: port_module.Setup) port_module.Error!Desk {
        return .{ .gpa = setup.gpa };
    }

    pub fn deinit(self: *Desk) void {
        self.log.deinit(self.gpa);
        self.reader.deinit(self.gpa);
        self.punched.deinit(self.gpa);
        self.* = undefined;
    }

    /// What the operator has set: paper tapes and switches.
    pub fn takeMedia(self: *Desk, previous: *Desk) void {
        std.mem.swap(PaperTape, &self.reader, &previous.reader);
        std.mem.swap(PaperTape, &self.punched, &previous.punched);
        self.reader_on = previous.reader_on;
        self.punch_on = previous.punch_on;
        self.switches = previous.switches;
    }

    pub fn takeStores(self: *Desk, previous: *Desk) void {
        std.mem.swap(typescript.Typescript, &self.log, &previous.log);
    }

    /// The machine waits for the operator to type.
    pub fn awaitsOperator(self: *const Desk) bool {
        return self.activity == .reading and !(self.reader_on and !self.reader.isAtEnd());
    }

    /// The operator strikes a key. False if it had no effect. The end of a line sends
    /// an order, for which the desk must then be woken.
    pub fn strike(self: *Desk, key: Key) std.mem.Allocator.Error!bool {
        switch (self.activity) {
            .sending, .typing => return false,
            .idle, .reading => {},
        }
        switch (key) {
            .character => |typed| {
                const limit = if (self.activity == .reading) self.order.capacity() else typescript.line_length;
                if (self.line.len >= limit) return false;
                if (self.activity == .reading and !self.order.code.accepts(typed)) return false;
                self.line.append(typed);
            },
            .backspace => {
                if (self.line.len == 0) return false;
                self.line.len -= 1;
            },
            .end_of_line => if (self.activity == .reading) {
                self.activity = .sending;
            } else try self.endLine(.operator),
        }
        return true;
    }

    /// Puts the punched tape in the reader, in place of the one there, and starts
    /// a new one.
    pub fn transferTape(self: *Desk) void {
        self.reader.deinit(self.gpa);
        self.reader = self.punched;
        self.reader.position = 0;
        self.punched = .{};
    }

    pub fn handle(self: *Desk, input: port_module.Input, port: *Port) port_module.Error!void {
        switch (input) {
            .directive => |bits| try self.start(@bitCast(bits), port),
            .obeyed => unreachable,
            .woken => if (self.activity == .sending and self.order.done == 0) self.sendWord(port) else self.feed(port),
            .stored => if (self.order.done < self.order.words) {
                self.sendWord(port);
            } else {
                const nothing = self.line.len == 0;
                try self.endLine(.operator);
                self.activity = .idle;
                port.finish(if (nothing) mark.nothing_typed else .blank);
            },
            .word => |delivery| {
                self.order.word = delivery.word;
                self.order.typed = 0;
                self.order.done += 1;
                port.wait(typing_time, @backingInt(Label.typed));
            },
            .elapsed => |label| switch (@as(Label, @fromBackingInt(label))) {
                .typed => try self.typeNext(port),
                .fed => {
                    self.feeding = false;
                    if (self.activity != .reading or !self.reader_on) return;
                    const frame = self.reader.next() orelse return;
                    const key: Key = if (frame) |typed| .{ .character = typed } else .end_of_line;
                    _ = try self.strike(key);
                    if (self.reader.isAtEnd() and self.activity == .reading) _ = try self.strike(.end_of_line);
                    if (self.activity == .sending) self.sendWord(port) else self.feed(port);
                },
            },
        }
    }

    fn start(self: *Desk, directive: OperandDirective, port: *Port) std.mem.Allocator.Error!void {
        const operation: Operation = @fromBackingInt(directive.code);
        const operand = directive.operand.address;
        const code = operation.code() orelse
            return port.finish(if (operation == .voy) self.setLamp(operand) else self.switchMarks());
        const order: Order = .{ .code = code, .words = operand };
        if (order.words == 0 or order.capacity() > typescript.line_length) return port.finish(mark.bad_operand);
        if (self.line.len > 0) try self.endLine(.operator);
        self.order = order;
        switch (operation) {
            .lir, .lirn, .lirb => {
                self.activity = .reading;
                self.feed(port);
            },
            .tap, .tapn, .tapb => {
                self.activity = .typing;
                port.read(.{ .register = 0 });
            },
            .voy, .com => unreachable,
        }
    }

    fn setLamp(self: *Desk, operand: Address) Catena {
        const program = operand % 100 / 10;
        const lamp = operand % 10;
        if (operand >= 200 or program < 1 or program > 8 or lamp < 1 or lamp > 8) return mark.bad_operand;
        const row = &self.lamps[program - 1];
        const bit = @as(u8, 1) << @intCast(lamp - 1);
        row.* = if (operand < 100) row.* | bit else row.* & ~bit;
        return .blank;
    }

    fn switchMarks(self: *const Desk) Catena {
        var marks: Catena = .blank;
        for (self.switches, 1..) |set, position| {
            if (set) marks = marks.with(@intCast(position));
        }
        return marks;
    }

    /// Asks the reader for a frame if it is to answer.
    fn feed(self: *Desk, port: *Port) void {
        if (self.feeding or self.activity != .reading or !self.reader_on or self.reader.isAtEnd()) return;
        self.feeding = true;
        port.wait(typing_time, @backingInt(Label.fed));
    }

    /// Text starts at the left of its words and figures end at the right of theirs.
    fn sendWord(self: *Desk, port: *Port) void {
        const code = self.order.code;
        const missing = if (code == .alphanumeric) 0 else self.order.capacity() - self.line.len;
        var bits: u24 = 0;
        for (0..code.perWord()) |index| {
            const place = self.order.done * code.perWord() + index;
            const value = if (place >= missing and place - missing < self.line.len) code.valueOf(self.line.buffer[place - missing]) else 0;
            bits = bits << code.width() | value;
        }
        self.order.done += 1;
        port.write(.{ .register = 0 }, .fromInt(bits));
    }

    fn typeNext(self: *Desk, port: *Port) std.mem.Allocator.Error!void {
        const code = self.order.code;
        const shift = 24 - @as(u5, code.width()) * (self.order.typed + 1);
        const value = self.order.word.toInt() >> shift & (@as(u24, 1) << code.width()) - 1;
        self.line.append(code.characterOf(value));
        self.order.typed += 1;
        if (self.order.typed < code.perWord()) return port.wait(typing_time, @backingInt(Label.typed));
        if (self.order.done < self.order.words) return port.read(.{ .register = 0 });
        try self.endLine(.machine);
        self.activity = .idle;
        port.finish(.blank);
    }

    fn endLine(self: *Desk, author: Author) std.mem.Allocator.Error!void {
        if (self.punch_on) try self.punched.punchLine(self.gpa, self.line.characters());
        try self.log.append(self.gpa, .{ .author = author, .line = self.line });
        self.line = .{};
    }
};
