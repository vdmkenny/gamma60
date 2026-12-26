//! General comparator: compares, copies and clears runs of 1 to 255 words
//! [cours p.73-78, manual_1961 p.36-37].
//!
//! It overlaps transfers with comparison, so its registers end past the last
//! word compared. Requests follow the course's cycle-by-cycle timetable.

const std = @import("std");
const Catena = @import("../word/catena.zig").Catena;
const comparison = @import("../word/comparison.zig");
const timing = @import("../central/timing.zig");
const Address = @import("../word/catena.zig").Address;
const Presence = @import("../central/program_distributor.zig").Presence;
const OperandForm = @import("../code_b/sheet.zig").OperandForm;
const port_module = @import("port.zig");
const Port = port_module.Port;

/// Named by code B letters and register number. The values are ours
/// (`code-a-values`); six codes fit the three bits available [cours p.41].
pub const Operation = enum(u3) { cmp1 = 0, cmp2 = 1, cdb = 2, efl = 3, trr1 = 4, trr2 = 5, _ };

pub const Directive = packed struct(u20) {
    length: Address,
    _: u2 = 0,
    operation: Operation,
};

const max_length = 255;

/// Marks for a length over 255 and for an unknown directive [cours p.78].
const length_incident = port_module.incident.with(23);
const code_incident = port_module.incident.with(22);

pub const Comparator = struct {
    operation: Operation = undefined,
    length: u8 = 0,
    requested: [3]u8 = @splat(0),
    words: [3]Catena = @splat(.blank),
    /// Words compared, copied or cleared so far.
    done: u8 = 0,
    verdict: Verdict = .{},
    /// Changes with every directive, to tell late words from current ones.
    turn: u1 = 0,
    finished: bool = true,

    pub const presence: Presence = .takes_operand;
    pub const code_b = OperandForm(Operation);

    const variable = 0;

    /// Marks each request with its operand and turn.
    const Tag = packed struct(u3) { operand: u2, turn: u1 };

    const Label = enum(u3) { ask_first = 0, ask_second = 1, ask_third = 2, compared, clear };

    /// What the word pairs seen so far have settled.
    const Verdict = struct {
        /// Order of the variable against operands 1 and 2.
        orders: [2]std.math.Order = .{ .eq, .eq },
        blank: [3]bool = @splat(true),
        ones: [3]bool = @splat(true),

        fn note(self: *Verdict, words: [3]Catena, references: []const u2) void {
            self.noteUniformity(words, variable);
            for (references) |other| {
                self.noteUniformity(words, other);
                const order = &self.orders[other - 1];
                if (order.* == .eq) order.* = std.math.order(words[variable].toInt(), words[other].toInt());
            }
        }

        fn noteUniformity(self: *Verdict, words: [3]Catena, index: u2) void {
            self.blank[index] = self.blank[index] and words[index].isBlank();
            self.ones[index] = self.ones[index] and words[index] == Catena.ones;
        }

        /// An operand that is all zeros or all ones so far keeps the comparison
        /// going after the order is known [cours p.75] (`two-way-stop`).
        fn settled(self: Verdict, references: []const u2) bool {
            if (self.blank[variable] or self.ones[variable]) return false;
            for (references) |other| {
                if (self.orders[other - 1] == .eq) return false;
                if (references.len == 1 and (self.blank[other] or self.ones[other])) return false;
            }
            return true;
        }

        /// Marks 1 to 10 [cours p.77] (`comparator-marks`).
        fn single(self: Verdict, other: u2) Catena {
            var word = comparison.marks(self.orders[other - 1]);
            if (self.blank[variable]) word = word.with(7);
            if (self.ones[variable]) word = word.with(8);
            if (self.blank[other]) word = word.with(9);
            if (self.ones[other]) word = word.with(10);
            return word;
        }

        /// Marks 1 to 8 [cours p.78].
        fn double(self: Verdict) Catena {
            const p, const q = self.orders;
            const equal = p == .eq or q == .eq;
            const inside = !equal and p != q;
            var word: Catena = .blank;
            if (p == .gt and q == .gt) word = word.with(1);
            if (p == .lt and q == .lt) word = word.with(2);
            if (inside or equal) word = word.with(3);
            if (p == .eq) word = word.with(4);
            if (q == .eq) word = word.with(5);
            if (inside) word = word.with(6);
            if (self.blank[variable]) word = word.with(7);
            if (self.ones[variable]) word = word.with(8);
            return word;
        }
    };

    pub fn handle(self: *Comparator, input: port_module.Input, port: *Port) port_module.Error!void {
        switch (input) {
            .woken, .obeyed => {},
            .directive => |bits| self.start(@bitCast(bits), port),
            .elapsed => |label| switch (@as(Label, @fromBackingInt(@intCast(label)))) {
                .ask_first, .ask_second, .ask_third => self.ask(@intCast(label), port),
                .clear => port.write(.{ .register = variable }, .blank),
                .compared => {
                    self.done += 1;
                    if (self.done == self.length or self.verdict.settled(self.others())) self.finish(self.marks(), port);
                },
            },
            .word => |delivery| {
                const tag: Tag = @bitCast(delivery.stream);
                // Asked for ahead of a comparison that has since ended (`late-words`).
                if (self.finished or tag.turn != self.turn) return;
                self.words[tag.operand] = delivery.word;
                self.advance(tag.operand, port);
            },
            .stored => {
                self.done += 1;
                if (self.done == self.length) return self.finish(.blank, port);
                if (self.operation == .efl) port.write(.{ .register = variable }, .blank);
            },
        }
    }

    fn start(self: *Comparator, directive: Directive, port: *Port) void {
        self.* = .{ .operation = directive.operation, .turn = self.turn +% 1, .finished = false };
        if (directive.length > max_length) return self.finish(length_incident, port);
        // Nothing is done and the qualitative word stays blank [cours p.75].
        if (directive.length == 0) return self.finish(.blank, port);
        self.length = @intCast(directive.length);

        // The first of the 5 cycles before the first word (`comparison-start`).
        const decoding = timing.cycle;
        switch (self.operation) {
            .cmp1, .cmp2, .cdb => {
                waitToAsk(port, decoding, variable);
                for (self.others(), 1..) |other, position| {
                    waitToAsk(port, decoding + timing.cycles(position), other);
                }
            },
            .trr1, .trr2 => waitToAsk(port, decoding, variable),
            .efl => port.wait(decoding + timing.cycle, @backingInt(Label.clear)),
            _ => self.finish(code_incident, port),
        }
    }

    /// The operands other than the variable, or the destination of a copy.
    fn others(self: *const Comparator) []const u2 {
        return switch (self.operation) {
            .cmp1, .trr1 => &.{1},
            .cmp2, .trr2 => &.{2},
            .cdb => &.{ 1, 2 },
            .efl, _ => &.{},
        };
    }

    /// Reacts to the arrival of a word during a comparison or a copy.
    fn advance(self: *Comparator, operand: u2, port: *Port) void {
        switch (self.operation) {
            .cmp1, .cmp2 => {
                self.ask(operand, port);
                if (operand != variable) self.compare(3, port);
            },
            .cdb => if (operand == 2) {
                self.ask(variable, port);
                if (self.requested[1] < self.length) {
                    waitToAsk(port, timing.cycles(1), 1);
                    waitToAsk(port, timing.cycles(2), 2);
                }
                self.compare(4, port);
            },
            .trr1, .trr2 => {
                self.ask(variable, port);
                port.write(.{ .register = self.others()[0] }, self.words[variable]);
            },
            .efl, _ => unreachable,
        }
    }

    fn compare(self: *Comparator, duration: u64, port: *Port) void {
        self.verdict.note(self.words, self.others());
        port.wait(timing.cycles(duration), @backingInt(Label.compared));
    }

    fn ask(self: *Comparator, operand: u2, port: *Port) void {
        if (self.requested[operand] == self.length) return;
        self.requested[operand] += 1;
        port.read(.{ .register = operand, .stream = @bitCast(Tag{ .operand = operand, .turn = self.turn }) });
    }

    fn finish(self: *Comparator, qualitative: Catena, port: *Port) void {
        self.finished = true;
        port.finish(qualitative);
    }

    fn marks(self: *const Comparator) Catena {
        return if (self.operation == .cdb) self.verdict.double() else self.verdict.single(self.others()[0]);
    }

    fn waitToAsk(port: *Port, duration: timing.Time, operand: u2) void {
        port.wait(duration, operand);
    }
};
