//! The 6-bit internal code and Bull's card code for it [manual_1961 p.16-17].

const std = @import("std");
const Catena = @import("catena.zig").Catena;

/// Characters of 6 bits, the first one leftmost [manual_1961 p.17].
pub const per_word = 4;

/// Fields are in the order of their positions in a word, first leftmost.
pub const Code = u6;

pub const space: Code = 0;
/// Ends a word whose spaces have been dropped [cours p.83, p.102].
pub const tabulation: Code = 31;
pub const certification = codeOf('*').?;
/// (`sign-codes`)
pub const plus = codeOf('+').?;
pub const minus = codeOf('−').?;

/// The rows of a card, in the order in which a reader meets them [cours p.89].
pub const Row = enum(u4) { nine, eight, seven, six, five, four, three, two, one, zero, eleven, twelve };

/// The 12 perforations of a card column.
pub const Column = std.EnumSet(Row);

/// 28 to 31 have no graphic. 29 and 30 change case on paper tape [cours p.95].
const table: [64]?struct { u21, Column } = .{
    .{ ' ', punched("") },
    .{ 'A', punched("7Y") },
    .{ 'B', punched("70") },
    .{ 'C', punched("71") },
    .{ 'D', punched("72") },
    .{ 'E', punched("73") },
    .{ 'F', punched("74") },
    .{ 'G', punched("75") },
    .{ 'H', punched("76") },
    .{ 'I', punched("8X") },
    .{ 'J', punched("8Y") },
    .{ 'K', punched("80") },
    .{ 'L', punched("81") },
    .{ 'M', punched("82") },
    .{ 'N', punched("83") },
    .{ 'O', punched("7X") },
    .{ 'P', punched("84") },
    .{ 'Q', punched("85") },
    .{ 'R', punched("86") },
    .{ 'S', punched("9Y") },
    .{ 'T', punched("90") },
    .{ 'U', punched("91") },
    .{ 'V', punched("92") },
    .{ 'W', punched("93") },
    .{ 'X', punched("94") },
    .{ 'Y', punched("95") },
    .{ 'Z', punched("96") },
    .{ '.', punched("Y") },
    null,
    null,
    null,
    null,
    .{ '0', punched("0") },
    .{ '1', punched("1") },
    .{ '2', punched("2") },
    .{ '3', punched("3") },
    .{ '4', punched("4") },
    .{ '5', punched("5") },
    .{ '6', punched("6") },
    .{ '7', punched("7") },
    .{ '8', punched("8") },
    .{ '9', punched("9") },
    .{ '*', punched("X") },
    .{ ',', punched("98Y") },
    .{ '◇', punched("9X") },
    .{ '-', punched("98") },
    .{ '£', punched("97Y") },
    .{ '$', punched("97X") },
    .{ 'Δ', punched("970") },
    .{ ':', punched("971") },
    .{ '\'', punched("972") },
    .{ '×', punched("973") },
    .{ '%', punched("974") },
    .{ '<', punched("975") },
    .{ '>', punched("976") },
    .{ '/', punched("97") },
    .{ '(', punched("980") },
    .{ ')', punched("981") },
    .{ '−', punched("982") },
    .{ '+', punched("983") },
    .{ '≠', punched("984") },
    .{ 'Π', punched("985") },
    .{ 'Σ', punched("986") },
    .{ '□', punched("98X") },
};

/// Rows by digit, with X for 12 and Y for 11.
fn punched(comptime rows: []const u8) Column {
    var column: Column = .empty;
    for (rows) |row| column.insert(switch (row) {
        'X' => .twelve,
        'Y' => .eleven,
        '0'...'9' => @fromBackingInt(@as(u4, @intCast('9' - row))),
        else => unreachable,
    });
    return column;
}

pub fn codeOf(graphic: u21) ?Code {
    for (table, 0..) |entry, code| if (entry) |known| if (known[0] == graphic) return @intCast(code);
    return null;
}

/// As `codeOf`, for text from a modern keyboard.
pub fn codeTyped(graphic: u21) ?Code {
    const upper: u21 = if (graphic < 128) std.ascii.toUpper(@intCast(graphic)) else graphic;
    return codeOf(upper);
}

pub fn graphicOf(code: Code) ?u21 {
    return (table[code] orelse return null)[0];
}

pub fn columnOf(code: Code) ?Column {
    return (table[code] orelse return null)[1];
}

pub fn codeOfColumn(column: Column) ?Code {
    for (table, 0..) |entry, code| if (entry) |known| if (known[1].eql(column)) return @intCast(code);
    return null;
}

pub fn digit(value: u4) Code {
    return @as(Code, 0b10) << 4 | value;
}

pub fn pack(codes: [per_word]Code) Catena {
    var bits: u24 = 0;
    for (codes) |code| bits = bits << 6 | code;
    return .fromInt(bits);
}

pub fn unpack(word: Catena) [per_word]Code {
    var bits = word.toInt();
    var codes: [per_word]Code = undefined;
    for (0..per_word) |index| {
        codes[per_word - 1 - index] = @truncate(bits);
        bits >>= 6;
    }
    return codes;
}

/// A word shown as its four characters, with "~" where there is no graphic.
pub const Shown = struct {
    word: Catena,

    pub fn format(self: Shown, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        for (unpack(self.word)) |code| try writer.print("{u}", .{graphicOf(code) orelse '~'});
    }
};

test "BULL as Bull prints it [manual_1961 p.17]" {
    const word = pack(.{ codeOf('B').?, codeOf('U').?, codeOf('L').?, codeOf('L').? });
    try std.testing.expectEqual(0b000010_010101_001100_001100, word.toInt());
    try std.testing.expectFmt("BULL", "{f}", .{Shown{ .word = word }});
}

test "60 characters, each with perforations of its own [manual_1961 p.17]" {
    var count: usize = 0;
    for (0..table.len) |index| {
        const code: Code = @intCast(index);
        const column = columnOf(code) orelse continue;
        count += 1;
        try std.testing.expectEqual(code, codeOfColumn(column).?);
        try std.testing.expectEqual(code, codeOf(graphicOf(code).?).?);
        try std.testing.expect(column.count() <= 3);
    }
    try std.testing.expectEqual(60, count);
}

test "injected signs are the 11 and 12 perforations alone [cours p.103]" {
    try std.testing.expectEqual(punched("Y"), columnOf(codeOf('.').?).?);
    try std.testing.expectEqual(punched("X"), columnOf(codeOf('*').?).?);
}
