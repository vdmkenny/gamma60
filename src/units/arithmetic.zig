//! Arithmetic unit (calculateur arithmétique): semi-logarithmic decimal numbers
//! in three registers, P and S forming the accumulator, and O [cours p.65-72].

const std = @import("std");
const catena = @import("../word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const comparison = @import("../word/comparison.zig");
const decimal = @import("../word/decimal.zig");
const Number = decimal.Number;
const timing = @import("../central/timing.zig");
const Time = timing.Time;
const Presence = @import("../central/program_distributor.zig").Presence;
const sheet_module = @import("../code_b/sheet.zig");
const Sheet = sheet_module.Sheet;
const port_module = @import("port.zig");
const Port = port_module.Port;
const Selector = @import("../word/instruction.zig").Selector;

/// Named by code B letters. The values are ours (`code-a-values`).
pub const Operation = enum(u4) {
    add = 0,
    sou = 1,
    mul = 2,
    /// Division, keeping the quotient.
    div = 3,
    /// Division, keeping the remainder.
    dir = 4,
    /// Transfer.
    ter = 5,
    /// Multiply by a power of ten.
    mpd = 6,
    /// Divide by a power of ten.
    dpd = 7,
    /// Change the sign.
    isi = 8,
    /// Take the absolute value.
    pva = 9,
    /// Compare absolute values.
    cva = 10,
    /// Compare.
    cal = 11,
    /// Round.
    arr = 12,
    _,

    /// Which parts of a directive mean something for this operation
    /// [cours p.67, instructions_fr p.2].
    pub const Zones = struct {
        form: enum { none, point, power } = .none,
        first: bool = true,
        second: bool = false,
        result: bool = true,
    };

    pub fn zones(self: Operation) Zones {
        return switch (self) {
            .add, .sou, .mul, .div, .dir => .{ .form = .point, .second = true },
            .ter => .{ .form = .point },
            .mpd, .dpd => .{ .form = .power },
            .isi, .pva, _ => .{},
            .cva, .cal => .{ .second = true, .result = false },
            .arr => .{ .first = false },
        };
    }
};

/// Form of the result: 0 to 10 fixes the point at that place; N normalises; A
/// normalises and rounds. For MPD and DPD it is the power of ten, 0 to 15.
pub const Form = enum(u4) {
    normalised = 14,
    rounded = 15,
    _,

    pub fn point(places: u4) Form {
        return @fromBackingInt(@intCast(places));
    }
};

/// Five groups of four bits, as the course describes [cours p.68]. The order and
/// values are ours (`code-a-values`). The second operand is never P, so its
/// `internal` bit is free to ask for double capacity.
pub const Directive = packed struct(u20) {
    result: Selector = .{},
    second: Selector = .{},
    first: Selector = .{},
    form: Form = .normalised,
    operation: Operation,

    pub fn isDouble(self: Directive) bool {
        return self.second.internal;
    }

    /// Average time of a whole instruction [manual_1961 p.36]
    /// (`arithmetic-times`).
    fn averageTime(self: Directive) Time {
        return std.time.ns_per_us * @as(Time, switch (self.operation) {
            .mul => 350,
            .div, .dir => 550,
            .cva, .cal => 150,
            else => 200,
        });
    }
};

/// Cycles between an element's request and its receiving a directive
/// [cours p.120]. Bull's averages include them.
const feed_cycles = 6;

/// Causes of an incident while computing (`incident-marks`).
const Incident = error{ InvalidDigit, UnknownDirective, LostDigits, ExponentOverflow, DivisionByZero };

/// Directives in code B.
const directives = struct {
    /// P, the first half of the accumulator, as an operand or a result.
    const own_register = 'P';

    /// X is V (two columns), O1, O2, R [cours p.67-69, instructions_fr p.2].
    pub fn assemble(sheet: *const Sheet) sheet_module.Error!u20 {
        try sheet.expectNoFunction();
        const operation = try sheet.operationNamed(Operation);
        const uses = operation.zones();
        const first, const second, const result = sheet.variable[2..5].*;
        var translated: Directive = .{ .operation = operation };
        switch (uses.form) {
            .none => {},
            .power => translated.form = .point(std.math.cast(u4, try sheet.pair() orelse 0) orelse return error.BadVariable),
            .point => translated.form = switch (sheet.codes[0]) {
                'P' => blk: {
                    const places = try sheet.pair() orelse 0;
                    if (places > 10) return error.BadVariable;
                    break :blk .point(@intCast(places));
                },
                'N' => .normalised,
                'A' => .rounded,
                else => return error.BadComplementaryCode,
            },
        }
        if (uses.first) translated.first = try sheet_module.selectorOf(first, own_register);
        if (uses.second) translated.second = try sheet_module.selectorOf(second, null);
        if (uses.result) translated.result = try sheet_module.selectorOf(result, own_register);
        switch (sheet.codes[1]) {
            ' ' => {},
            'D' => {
                // Double capacity needs a register that keeps its value [cours p.69].
                if (!translated.result.held) return error.BadVariable;
                translated.second.internal = true;
            },
            else => return error.BadComplementaryCode,
        }
        return @bitCast(translated);
    }

    pub fn list(characteristic: u20, _: Address) sheet_module.NotExpressible!Sheet {
        const directive: Directive = @bitCast(characteristic);
        const uses = directive.operation.zones();
        var sheet: Sheet = try .of(directive.operation);
        sheet.codes[1] = if (directive.isDouble()) 'D' else ' ';
        switch (uses.form) {
            .none => {},
            .power => sheet.setPair(@backingInt(directive.form)),
            .point => switch (directive.form) {
                .normalised => sheet.codes[0] = 'N',
                .rounded => sheet.codes[0] = 'A',
                _ => |places| {
                    if (@backingInt(places) > 10) return error.NotExpressible;
                    sheet.codes[0] = 'P';
                    sheet.setPair(@backingInt(places));
                },
            },
        }
        if (uses.first) sheet.variable[2] = sheet_module.selectorLetter(directive.first, own_register);
        if (uses.second) sheet.variable[3] = sheet_module.selectorLetter(.{
            .register = directive.second.register,
            .held = directive.second.held,
        }, null);
        if (uses.result) sheet.variable[4] = sheet_module.selectorLetter(directive.result, own_register);
        return sheet;
    }
};

pub const Arithmetic = struct {
    pub const presence: Presence = .takes_none;
    pub const code_b = directives;

    accumulator: Accumulator = .{},
    directive: Directive = undefined,
    received: [4]Catena = undefined,
    awaited: u3 = 0,
    unsent: usize = 0,
    deadline: Time = 0,
    qualitative: Catena = .blank,

    pub fn handle(self: *Arithmetic, input: port_module.Input, port: *Port) port_module.Error!void {
        switch (input) {
            .woken, .obeyed => {},
            .directive => |bits| self.start(@bitCast(bits), port),
            .word => |delivery| {
                self.received[delivery.stream] = delivery.word;
                self.awaited -= 1;
                if (self.awaited == 0) self.compute(port);
            },
            .elapsed => {
                const words = self.accumulator.encode();
                self.unsent = self.resultWords();
                if (self.unsent == 0) return port.finish(self.qualitative);
                port.writeAll(self.directive.result, words[0..self.unsent]);
            },
            .stored => {
                self.unsent -= 1;
                if (self.unsent == 0) port.finish(self.qualitative);
            },
        }
    }

    fn start(self: *Arithmetic, directive: Directive, port: *Port) void {
        self.directive = directive;
        self.deadline = port.now + directive.averageTime() - timing.cycles(feed_cycles);
        const uses = directive.operation.zones();
        const first_words: u3 = if (uses.first and !directive.first.internal) 2 else 0;
        const second_words: u3 = if (uses.second) 2 else 0;
        port.readAll(directive.first, 0, first_words);
        port.readAll(.{ .register = directive.second.register, .held = directive.second.held }, 2, second_words);
        self.awaited = first_words + second_words;
        if (self.awaited == 0) self.compute(port);
    }

    /// Works out the result, then holds it until the average time has passed.
    fn compute(self: *Arithmetic, port: *Port) void {
        self.qualitative = self.evaluate() catch port_module.incident;
        const sending = timing.cycles(self.resultWords());
        port.wait(self.deadline -| (port.now + sending), 0);
    }

    fn resultWords(self: *const Arithmetic) usize {
        if (!self.directive.operation.zones().result or self.directive.result.internal) return 0;
        if (self.qualitative.has(port_module.incident_position)) return 0;
        return if (self.directive.isDouble()) 4 else 2;
    }

    fn evaluate(self: *Arithmetic) Incident!Catena {
        const directive = self.directive;
        const uses = directive.operation.zones();
        // Everything but the operations on P alone clears S first [cours p.70-71].
        const first: Accumulator = if (uses.first and !directive.first.internal)
            .{ .p = try .decode(self.received[0..2].*) }
        else
            self.accumulator;
        const second: Number = if (uses.second) try .decode(self.received[2..4].*) else .zero;

        self.accumulator = switch (directive.operation) {
            .add => try sum(first.p, second).settle(directive.form),
            .sou => try sum(first.p, negated(second)).settle(directive.form),
            .mul => try product(first.p, second).settle(directive.form),
            .div => .{ .p = (try divide(first.p, second, directive.form)).quotient },
            .dir => blk: {
                const result = try divide(first.p, second, directive.form);
                break :blk .{ .p = result.remainder, .s = result.quotient };
            },
            .ter => try first.wide().settle(directive.form),
            .mpd => try first.scaled(@backingInt(directive.form)),
            .dpd => try first.scaled(-@as(i8, @backingInt(directive.form))),
            .isi => first.withSign(!first.p.negative),
            .pva => first.withSign(false),
            .arr => try first.rounded(),
            .cal => return comparison.marks(compare(first.p, second)),
            .cva => return comparison.marks(compare(absolute(first.p), absolute(second))),
            _ => return error.UnknownDirective,
        };
        return signMark(self.accumulator.p);
    }
};

/// Every result is compared with zero: 7 =, 8 <, 9 > [cours p.65].
fn signMark(number: Number) Catena {
    if (number.mantissa == 0) return .marked(&.{7});
    return .marked(if (number.negative) &.{8} else &.{9});
}

/// P holds the leading ten digits and S the ten that follow, with an exponent
/// ten lower [cours p.65]. After a DIR they hold the remainder and the quotient.
pub const Accumulator = struct {
    p: Number = .zero,
    s: Number = .zero,

    fn encode(self: Accumulator) [4]Catena {
        return self.p.encode() ++ self.s.encode();
    }

    fn wide(self: Accumulator) Wide {
        return .{
            .negative = self.p.negative,
            .exponent = self.p.exponent,
            .digits = @as(Wide.Digits, self.p.mantissa) * decimal.register_limit + self.s.mantissa,
        };
    }

    fn withSign(self: Accumulator, negative: bool) Accumulator {
        var result = self;
        result.p.negative = negative;
        result.s.negative = negative;
        return result;
    }

    fn scaled(self: Accumulator, power: i8) Incident!Accumulator {
        var result = self;
        result.p.exponent = try exponentFrom(@as(i16, self.p.exponent) + power);
        result.s.exponent = lowerExponent(result.p.exponent);
        return result;
    }

    /// Adds 5 to the first digit of S, then clears S [cours p.68, p.72].
    fn rounded(self: Accumulator) Incident!Accumulator {
        var up = self.wide();
        up.digits += 5 * decimal.register_limit / 10;
        up.digits -= up.digits % decimal.register_limit;
        return (if (up.digits >= Wide.limit) up.shifted(1) else up).laidOut();
    }
};

/// A value of up to 20 digits, 0.d x 10^(exponent - 40), before it is laid out in
/// the accumulator.
const Wide = struct {
    negative: bool,
    exponent: i16,
    digits: Digits,

    /// Room for 20 digits and the carry of an addition.
    const Digits = u72;
    const limit: Digits = decimal.register_limit * @as(Digits, decimal.register_limit);

    fn of(number: Number) Wide {
        return (Accumulator{ .p = number }).wide();
    }

    /// Moves the digits right, dropping those that fall off.
    fn shifted(self: Wide, places: u16) Wide {
        const kept = if (places > 2 * decimal.register_digits) 0 else self.digits / std.math.pow(Digits, 10, places);
        return .{ .negative = self.negative, .exponent = self.exponent + @as(i16, @intCast(places)), .digits = kept };
    }

    /// (`normalised-zero`)
    fn normalised(self: Wide) Wide {
        if (self.digits == 0) return .{ .negative = false, .exponent = 0, .digits = 0 };
        var result = if (self.digits >= limit) self.shifted(1) else self;
        while (result.digits < limit / 10) {
            result.digits *= 10;
            result.exponent -= 1;
        }
        return result;
    }

    fn settle(self: Wide, form: Form) Incident!Accumulator {
        return switch (form) {
            .normalised => self.normalised().laidOut(),
            .rounded => (try self.normalised().laidOut()).rounded(),
            _ => |places| (try self.withPointAt(@backingInt(places))).laidOut(),
        };
    }

    fn laidOut(self: Wide) Incident!Accumulator {
        const exponent = try exponentFrom(self.exponent);
        return .{
            .p = .{
                .negative = self.negative,
                .exponent = exponent,
                .mantissa = @intCast(self.digits / decimal.register_limit),
            },
            .s = .{
                .negative = self.negative,
                .exponent = lowerExponent(exponent),
                .mantissa = @intCast(self.digits % decimal.register_limit),
            },
        };
    }

    /// Losing leading digits is an incident; losing trailing ones is not
    /// [cours p.71].
    fn withPointAt(self: Wide, places: u4) Incident!Wide {
        if (places > decimal.register_digits) return error.UnknownDirective;
        const exponent = @as(i16, decimal.integer_exponent) - places;
        const value = self.normalised();
        if (value.digits == 0) return .{ .negative = false, .exponent = exponent, .digits = 0 };
        if (value.exponent > exponent) return error.LostDigits;
        return value.shifted(@intCast(exponent - value.exponent));
    }
};

fn exponentFrom(value: i16) error{ExponentOverflow}!u7 {
    if (value < 0 or value > decimal.max_exponent) return error.ExponentOverflow;
    return @intCast(value);
}

/// (`exponent-of-s`)
fn lowerExponent(exponent: u7) u7 {
    return exponent -| decimal.register_digits;
}

fn negated(number: Number) Number {
    var result = number;
    result.negative = !number.negative;
    return result;
}

fn absolute(number: Number) Number {
    var result = number;
    result.negative = false;
    return result;
}

fn sum(a: Number, b: Number) Wide {
    const x = Wide.of(a).normalised();
    const y = Wide.of(b).normalised();
    if (x.digits == 0) return y;
    if (y.digits == 0) return x;
    const high, const low = if (x.exponent >= y.exponent) .{ x, y } else .{ y, x };
    const aligned = low.shifted(@intCast(high.exponent - low.exponent));
    if (high.negative == aligned.negative) return .{
        .negative = high.negative,
        .exponent = high.exponent,
        .digits = high.digits + aligned.digits,
    };
    return .{
        .negative = if (high.digits >= aligned.digits) high.negative else aligned.negative,
        .exponent = high.exponent,
        .digits = @max(high.digits, aligned.digits) - @min(high.digits, aligned.digits),
    };
}

fn product(a: Number, b: Number) Wide {
    return .{
        .negative = a.negative != b.negative,
        .exponent = @as(i16, a.exponent) + b.exponent - 40,
        .digits = @as(Wide.Digits, a.mantissa) * b.mantissa,
    };
}

/// The point applies to the quotient, which stops there; the remainder matches
/// the quotient obtained [cours p.70] (`remainder-sign`).
fn divide(dividend: Number, divisor: Number, form: Form) Incident!struct { quotient: Number, remainder: Number } {
    const x = Wide.of(dividend).normalised();
    const y = Wide.of(divisor).normalised();
    if (y.digits == 0) return error.DivisionByZero;
    const numerator: u128 = x.digits / decimal.register_limit;
    const denominator: u128 = y.digits / decimal.register_limit;

    // Mantissas are read as ten-digit integers, so quotient digits are produced
    // by scaling the dividend by 10^scale.
    const scale: i16 = switch (form) {
        .normalised => if (numerator >= denominator) decimal.register_digits - 1 else decimal.register_digits,
        .rounded => return error.UnknownDirective,
        _ => |places| x.exponent - y.exponent + @backingInt(places),
    };
    if (scale > 2 * decimal.register_digits and numerator != 0) return error.LostDigits;
    const top = if (scale > 0) numerator * std.math.pow(u128, 10, @intCast(@min(scale, 20))) else numerator;
    const bottom = if (scale < 0) denominator * std.math.pow(u128, 10, @intCast(@min(-scale, 20))) else denominator;
    const quotient = top / bottom;
    if (quotient >= decimal.register_limit) return error.LostDigits;

    const remainder: Wide = .{
        .negative = dividend.negative,
        .exponent = x.exponent - @max(scale, 0),
        .digits = @as(Wide.Digits, @intCast(top % bottom)) * decimal.register_limit,
    };
    return .{
        .quotient = .{
            .negative = dividend.negative != divisor.negative,
            .exponent = if (quotient == 0) 0 else try exponentFrom(x.exponent - y.exponent - scale + decimal.integer_exponent),
            .mantissa = @intCast(quotient),
        },
        .remainder = (try remainder.settle(.normalised)).p,
    };
}

fn compare(a: Number, b: Number) std.math.Order {
    const difference = sum(a, negated(b));
    if (difference.digits == 0) return .eq;
    return if (difference.negative) .lt else .gt;
}

fn evaluated(operation: Operation, form: Form, first: Number, second: Number) Incident!struct { Accumulator, Catena } {
    var unit: Arithmetic = .{ .directive = .{ .operation = operation, .form = form } };
    unit.received = first.encode() ++ second.encode();
    const qualitative = try unit.evaluate();
    return .{ unit.accumulator, qualitative };
}

test "the normalised forms of 182 and 185,000 [cours p.63, p.73]" {
    const small, _ = try evaluated(.ter, .normalised, try .fixed(182, 0), .zero);
    try std.testing.expectEqual(Number{ .exponent = 43, .mantissa = 1_820_000_000 }, small.p);
    const large, const mark = try evaluated(.ter, .normalised, try .fixed(185_000, 0), .zero);
    try std.testing.expectEqual(Number{ .exponent = 46, .mantissa = 1_850_000_000 }, large.p);
    try std.testing.expect(mark.has(9));
}

test "fixed point 7 has no room for 4832 [cours p.64]" {
    const number: Number = try .fixed(4832, 0);
    const placed, _ = try evaluated(.ter, .point(5), number, .zero);
    try std.testing.expectEqual(try Number.fixed(4832_00000, 5), placed.p);
    try std.testing.expectError(error.LostDigits, evaluated(.ter, .point(7), number, .zero));
}

test "addition, subtraction and the marks for sign" {
    const total, _ = try evaluated(.add, .point(2), try .fixed(325_42, 2), try .fixed(-25_42, 2));
    try std.testing.expectEqual(try Number.fixed(300_00, 2), total.p);
    const nothing, const mark = try evaluated(.sou, .normalised, try .fixed(7, 0), try .fixed(7_000, 3));
    try std.testing.expectEqual(0, nothing.p.mantissa);
    try std.testing.expect(mark.has(7));
    _, const below = try evaluated(.sou, .normalised, try .fixed(7, 0), try .fixed(8, 0));
    try std.testing.expect(below.has(8));
}

test "a full product fills P and S, and rounding clears S" {
    const nines: Number = try .fixed(9_999_999_999, 0);
    const exact, _ = try evaluated(.mul, .normalised, nines, nines);
    try std.testing.expectEqual(9_999_999_998, exact.p.mantissa);
    try std.testing.expectEqual(1, exact.s.mantissa);
    try std.testing.expectEqual(exact.p.exponent - 10, exact.s.exponent);
    const near, _ = try evaluated(.mul, .rounded, try .fixed(3_333_333_335, 0), try .fixed(3, 0));
    try std.testing.expectEqual(Number{ .exponent = 51, .mantissa = 1_000_000_001 }, near.p);
    try std.testing.expectEqual(0, near.s.mantissa);
}

test "rounding can carry through every digit" {
    const accumulator: Accumulator = .{
        .p = try .fixed(9_999_999_999, 0),
        .s = .{ .exponent = 40, .mantissa = 5_000_000_000 },
    };
    try std.testing.expectEqual(Number{ .exponent = 51, .mantissa = 1_000_000_000 }, (try accumulator.rounded()).p);
}

test "division stops at the point asked for [cours p.70]" {
    const whole, _ = try evaluated(.dir, .point(0), try .fixed(100, 0), try .fixed(7, 0));
    try std.testing.expectEqual(try Number.fixed(14, 0), whole.s);
    try std.testing.expectEqual(Number{ .exponent = 41, .mantissa = 2_000_000_000 }, whole.p);
    const third, _ = try evaluated(.div, .normalised, try .fixed(1, 0), try .fixed(3, 0));
    try std.testing.expectEqual(Number{ .exponent = 40, .mantissa = 3_333_333_333 }, third.p);
    try std.testing.expectError(error.DivisionByZero, evaluated(.div, .normalised, whole.p, .zero));
}

test "comparison ignores how operands are laid out [cours p.71]" {
    _, const equal = try evaluated(.cal, .normalised, try .fixed(5, 0), try .fixed(5_000, 3));
    try std.testing.expect(equal.has(3));
    _, const below = try evaluated(.cal, .normalised, try .fixed(-5, 0), try .fixed(4, 0));
    try std.testing.expect(below.has(2));
    _, const larger = try evaluated(.cva, .normalised, try .fixed(-5, 0), try .fixed(4, 0));
    try std.testing.expect(larger.has(1));
}
