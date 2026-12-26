//! One word of a table for the transcoder's code matrix, written as a cell such as
//! `A`, `a|101` or `TBD6|--`. The notation is ours (`matrix-notation`).
//!
//!     A ' 5      a character of the internal code, SP for a space
//!     a          the same, of category 1: small letters
//!     101        seven bits in octal, such as a code of the tape
//!     TBN TRC    tabulation, and tabulation with carriage return
//!     TBD6       decimal tabulation before 6 figures, from 0 to 15
//!     ANC        cancelled row
//!     CCI        cliché code out of place
//!     DEM0 DEM1  go to the first or second half of a zone, for 5 channels
//!     ZON0 ZON1  go to the first or second zone of two, for 6 or 8 channels
//!     --         nothing, which is an incident if it is chosen
//!
//! Zones 1 and 3 use the code before the bar, 2 and 4 the one after it.

const std = @import("std");
const Catena = @import("../word/catena.zig").Catena;
const character = @import("../word/character.zig");
const CodeMatrix = @import("../units/code_matrix.zig").CodeMatrix;
const Entry = CodeMatrix.Entry;

pub const Error = error{BadMatrixCode};

pub fn translate(address: character.Code, cell: []const u8) Error!Catena {
    const first, const second = std.mem.cutScalar(u8, cell, '|') orelse .{ cell, "--" };
    return CodeMatrix.tableWord(try entryOf(address, first), try entryOf(address, second));
}

fn entryOf(address: character.Code, text: []const u8) Error!Entry {
    if (std.mem.eql(u8, text, "--")) return .{};
    if (std.mem.eql(u8, text, "SP")) return .of(address, character.space);
    const length = std.unicode.utf8CountCodepoints(text) catch return error.BadMatrixCode;
    if (length == 1) {
        const graphic = std.unicode.utf8Decode(text) catch return error.BadMatrixCode;
        const small = graphic < 128 and std.ascii.isLower(@intCast(graphic));
        const code = character.codeTyped(graphic) orelse return error.BadMatrixCode;
        return .of(address, @as(u7, @intFromBool(small)) << 6 | code);
    }
    if (text.len < 3) return error.BadMatrixCode;
    if (std.ascii.isDigit(text[0])) return .of(address, std.fmt.parseInt(u7, text, 8) catch return error.BadMatrixCode);

    const Name = enum { TBN, TRC, TBD, ANC, CCI, DEM, ZON };
    const function: CodeMatrix.Function, const highest: ?u4 = switch (std.meta.stringToEnum(Name, text[0..3]) orelse return error.BadMatrixCode) {
        .TBN => .{ .tabulation, null },
        .TRC => .{ .carriage_return, null },
        .TBD => .{ .decimal_tabulation, 15 },
        .ANC => .{ .cancellation, null },
        .CCI => .{ .stray_cliche, null },
        .DEM => .{ .shift_half, 1 },
        .ZON => .{ .shift_zone, 1 },
    };
    const limit = highest orelse return if (text.len == 3) .ofFunction(address, function, 0) else error.BadMatrixCode;
    const argument = std.fmt.parseInt(u4, text[3..], 10) catch return error.BadMatrixCode;
    return if (argument <= limit) .ofFunction(address, function, argument) else error.BadMatrixCode;
}

test "cells of a table" {
    try std.testing.expectEqual(CodeMatrix.tableWord(.of(5, 2), .{}), try translate(5, "B"));
    try std.testing.expectEqual(CodeMatrix.tableWord(.of(5, 0x42), .of(5, 0o101)), try translate(5, "b|101"));
    try std.testing.expectEqual(CodeMatrix.tableWord(.{}, .ofFunction(9, .decimal_tabulation, 12)), try translate(9, "--|TBD12"));
    for ([_][]const u8{ "TBD", "TBD16", "DEM2", "TBN1", "200", "12", "?", "XYZ", "" }) |cell| {
        try std.testing.expectError(error.BadMatrixCode, translate(0, cell));
    }
}
