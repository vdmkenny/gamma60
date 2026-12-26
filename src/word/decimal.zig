//! Semi-logarithmic decimal numbers: two words holding a sign, an exponent
//! biased by 40 and a ten-digit mantissa 0.m [cours p.62-64, manual_1961 p.18].

const std = @import("std");
const Catena = @import("catena.zig").Catena;

/// Ten decimal digits, the capacity of one register.
pub const register_digits = 10;
pub const register_limit = std.math.pow(u64, 10, register_digits);

/// Exponent that puts the decimal point just right of the tenth digit.
pub const integer_exponent = 50;
pub const max_exponent = 79;

pub const Number = struct {
    negative: bool = false,
    exponent: u7 = 0,
    mantissa: u34 = 0,

    pub const zero: Number = .{};

    const High = packed struct(u24) {
        digits: u16,
        exponent_units: u4,
        exponent_tens: u3,
        negative: bool,
    };

    pub fn decode(words: [2]Catena) error{InvalidDigit}!Number {
        const high: High = @bitCast(words[0]);
        const leading = try fromBcd(u16, high.digits);
        const trailing = try fromBcd(u24, words[1].toInt());
        return .{
            .negative = high.negative,
            .exponent = @as(u7, high.exponent_tens) * 10 + try digitValue(high.exponent_units),
            .mantissa = @intCast(leading * 1_000_000 + trailing),
        };
    }

    pub fn encode(self: Number) [2]Catena {
        std.debug.assert(self.exponent <= max_exponent and self.mantissa < register_limit);
        const high: High = .{
            .digits = toBcd(u16, self.mantissa / 1_000_000),
            .exponent_units = @intCast(self.exponent % 10),
            .exponent_tens = @intCast(self.exponent / 10),
            .negative = self.negative,
        };
        return .{ @bitCast(high), .fromInt(toBcd(u24, self.mantissa % 1_000_000)) };
    }

    /// Fixed-point number with `places` digits right of the point [cours p.63].
    pub fn fixed(value: i64, places: u4) error{Overflow}!Number {
        std.debug.assert(places <= register_digits);
        const magnitude = @abs(value);
        if (magnitude >= register_limit) return error.Overflow;
        return .{
            .negative = value < 0,
            .exponent = integer_exponent - @as(u7, places),
            .mantissa = @intCast(magnitude),
        };
    }

    pub fn format(self: Number, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        const sign: u8 = if (self.negative) '-' else '+';
        try writer.print("{c}0.{d:0>10}e{d}", .{ sign, self.mantissa, @as(i8, self.exponent) - 40 });
    }
};

fn digitValue(digit: u4) error{InvalidDigit}!u4 {
    return if (digit < 10) digit else error.InvalidDigit;
}

fn fromBcd(comptime Digits: type, packed_digits: Digits) error{InvalidDigit}!u64 {
    const digits: [@bitSizeOf(Digits) / 4]u4 = splitDigits(Digits, packed_digits);
    var value: u64 = 0;
    for (digits) |digit| value = value * 10 + try digitValue(digit);
    return value;
}

fn splitDigits(comptime Digits: type, packed_digits: Digits) [@bitSizeOf(Digits) / 4]u4 {
    var digits: [@bitSizeOf(Digits) / 4]u4 = undefined;
    var rest = packed_digits;
    var index = digits.len;
    while (index > 0) : (rest >>= 4) {
        index -= 1;
        digits[index] = @truncate(rest);
    }
    return digits;
}

fn toBcd(comptime Digits: type, value: u64) Digits {
    var digits: Digits = 0;
    var rest = value;
    for (0..@bitSizeOf(Digits) / 4) |index| {
        digits |= @as(Digits, @intCast(rest % 10)) << @intCast(index * 4);
        rest /= 10;
    }
    std.debug.assert(rest == 0);
    return digits;
}

fn expectWords(high: u24, low: u24, number: Number) !void {
    try std.testing.expectEqual([2]Catena{ .fromInt(high), .fromInt(low) }, number.encode());
    try std.testing.expectEqual(number, try Number.decode(number.encode()));
}

test "printed representations [manual_1961 p.18, cours p.63-64]" {
    try expectWords(0x390482, 0x000000, .{ .exponent = 39, .mantissa = 482_000_000 });
    try expectWords(0x433254, 0x200000, .{ .exponent = 43, .mantissa = 3_254_200_000 });
    try expectWords(0x500000, 0x004832, try .fixed(4832, 0));
    try expectWords(0x450483, 0x200000, try .fixed(4832_00000, 5));
}

test "the sign is the leftmost bit" {
    try std.testing.expect((try Number.fixed(-1, 0)).encode()[0].has(24));
}

test "letters are not digits" {
    try std.testing.expectError(error.InvalidDigit, Number.decode(.{ .blank, .fromInt(0x00000A) }));
}
