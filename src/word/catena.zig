//! The 24-bit word, its bit numbering and its check digit.

const std = @import("std");

/// Core address. Wrapping arithmetic on 15 bits is Bull's "complement to 32,768"
/// for negative relative addresses [cours p.45, manual_1961 p.29].
pub const Address = u15;

/// Bit position as Bull numbers them: 1 is the rightmost, 24 the leftmost.
pub const Position = u5;

/// Most words split into a 15-bit address part and a 9-bit part, which central
/// directives treat separately [cours p.55, manual_1961 p.26].
pub const Catena = packed struct(u24) {
    address: Address = 0,
    upper: u9 = 0,

    pub const blank: Catena = .{};
    pub const ones: Catena = .fromInt(std.math.maxInt(u24));

    pub fn fromInt(value: u24) Catena {
        return @bitCast(value);
    }

    pub fn toInt(self: Catena) u24 {
        return @bitCast(self);
    }

    /// A word with a 1 in each of the given positions.
    pub fn marked(positions: []const Position) Catena {
        var word: Catena = .blank;
        for (positions) |position| word = word.with(position);
        return word;
    }

    pub fn has(self: Catena, position: Position) bool {
        return self.toInt() & mask(position) != 0;
    }

    pub fn with(self: Catena, position: Position) Catena {
        return .fromInt(self.toInt() | mask(position));
    }

    pub fn merged(self: Catena, other: Catena) Catena {
        return .fromInt(self.toInt() | other.toInt());
    }

    pub fn isBlank(self: Catena) bool {
        return self == blank;
    }

    pub fn format(self: Catena, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.print("{o:0>8}", .{self.toInt()});
    }

    fn mask(position: Position) u24 {
        std.debug.assert(position >= 1 and position <= 24);
        return @as(u24, 1) << (position - 1);
    }
};

/// The three check bits stored beside every word: the parity of the upper 9 bits
/// and the remainder by 3 of the lower 15 [manual_1961 p.26] (`check-digit`).
pub const CheckDigit = packed struct(u3) {
    remainder: u2,
    /// 1 when the count of ones is even [davous p.3].
    parity: u1,

    pub fn of(word: Catena) CheckDigit {
        return .{
            .remainder = @intCast(word.address % 3),
            .parity = @intFromBool(@popCount(word.upper) % 2 == 0),
        };
    }
};

test "positions are numbered from the right starting at 1" {
    try std.testing.expectEqual(0x800001, Catena.marked(&.{ 1, 24 }).toInt());
    try std.testing.expect(Catena.marked(&.{17}).has(17));
    try std.testing.expect(!Catena.marked(&.{17}).has(16));
}

test "the check digit of a blank word is not blank" {
    try std.testing.expectEqual(CheckDigit{ .remainder = 0, .parity = 1 }, CheckDigit.of(.blank));
}

test "the check digit detects any single wrong bit" {
    var random: std.Random.DefaultPrng = .init(60);
    for (0..200) |_| {
        const word = random.random().int(u24);
        for (0..24) |bit| {
            const damaged = word ^ (@as(u24, 1) << @intCast(bit));
            try std.testing.expect(CheckDigit.of(.fromInt(word)) != CheckDigit.of(.fromInt(damaged)));
        }
    }
}
