//! The transcoder's own instructions, clichés: 6 bits each, four to a word, which
//! it fetches from core itself [cours p.85-86, p.100-103].

const std = @import("std");
const character = @import("../word/character.zig");

/// First five bits. The values are ours (`code-a-values`).
pub const Operation = enum(u5) {
    /// Does nothing; fills up a word.
    none = 0,
    /// Alphanumerical word, 6 bits a character.
    ma,
    /// Numerical word, 4 bits a digit.
    mn,
    /// Number without its sign.
    na,
    /// Number with its sign.
    ns,
    /// Binary, one bit at a time.
    bn,
    /// Protects the first digit printed.
    ce,
    /// Prints all zeros.
    tz,
    /// Translate.
    t,
    /// Skip at the input.
    e,
    /// Space at the output.
    s,
    /// Constants.
    k,
    /// Constants over the character that follows.
    r,
    /// Return to the programme.
    rp,
    /// Send a character to the qualitative word, and return.
    cq,
    _,

    /// A main positioning or a return to the programme.
    pub fn endsWord(self: Operation) bool {
        return switch (self) {
            .none, .ce, .tz, .t, .e, .s, .k, .r => false,
            else => true,
        };
    }

    fn isRepeatable(self: Operation) bool {
        return switch (self) {
            .t, .e, .s, .k, .r => true,
            else => false,
        };
    }
};

pub const Hexade = u6;

pub const Cliche = packed struct(Hexade) {
    /// The next hexade says how many times [cours p.86].
    counted: bool = false,
    operation: Operation,
};

pub const Error = error{BadCliche};

/// One cell of a cliché sheet in code B: two letters for a cliché, two digits for
/// a count, one character for a constant [cours p.101-103]. "--" is a filler.
pub fn translate(cell: []const u8) Error!Hexade {
    if (std.mem.eql(u8, cell, "--")) return 0;
    const length = std.unicode.utf8CountCodepoints(cell) catch return error.BadCliche;
    if (length == 1) return character.codeOf(std.unicode.utf8Decode(cell) catch return error.BadCliche) orelse error.BadCliche;
    if (cell.len != 2) return error.BadCliche;
    if (std.fmt.parseInt(Hexade, cell, 10)) |count| return count else |_| {}

    var lower: [2]u8 = undefined;
    _ = std.ascii.lowerString(&lower, cell);
    if (std.meta.stringToEnum(Operation, &lower)) |operation| {
        if (!operation.isRepeatable()) return @bitCast(Cliche{ .operation = operation });
    }
    const operation = std.meta.stringToEnum(Operation, lower[0..1]) orelse return error.BadCliche;
    if (!operation.isRepeatable()) return error.BadCliche;
    return @bitCast(Cliche{ .operation = operation, .counted = switch (lower[1]) {
        'l' => true,
        'u' => false,
        else => return error.BadCliche,
    } });
}

test "cells of a sheet" {
    try std.testing.expectEqual(Cliche{ .operation = .t, .counted = true }, @as(Cliche, @bitCast(try translate("TL"))));
    try std.testing.expectEqual(Cliche{ .operation = .t }, @as(Cliche, @bitCast(try translate("TU"))));
    try std.testing.expectEqual(Cliche{ .operation = .tz }, @as(Cliche, @bitCast(try translate("TZ"))));
    try std.testing.expectEqual(63, try translate("63"));
    try std.testing.expectEqual(character.codeOf('8').?, try translate("8"));
    for ([_][]const u8{ "QQ", "64", "MU", "TLL", "" }) |cell| try std.testing.expectError(error.BadCliche, translate(cell));
}
