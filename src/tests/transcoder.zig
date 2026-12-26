//! Bull's worked translations, from core to core.

const std = @import("std");
const testing = std.testing;
const Catena = @import("../word/catena.zig").Catena;
const Address = @import("../word/catena.zig").Address;
const Kind = @import("../units/catalogue.zig").Kind;
const Number = @import("../word/decimal.zig").Number;
const timing = @import("../central/timing.zig");
const character = @import("../word/character.zig");
const CodeMatrix = @import("../units/code_matrix.zig").CodeMatrix;
const card_module = @import("../media/card.zig");
const Card = card_module.Card;
const punched_tape = @import("../media/punched_tape.zig");
const Row = punched_tape.Row;
const rig_module = @import("rig.zig");
const Rig = rig_module.Rig;
const textWords = rig_module.textWords;
const rowsWithParity = rig_module.rowsWithParity;

const table_origin: Address = 4000;
const input_origin: Address = 1200;
const output_origin: Address = 1500;

/// A table that leaves the wired codes as they are, in both quarters.
fn loadCodeTable(rig: *Rig) !void {
    for (0..64) |index| {
        const code: character.Code = @intCast(index);
        const entry: CodeMatrix.Entry = .of(code, code);
        try rig.machine.core.write(table_origin + code, CodeMatrix.tableWord(entry, entry));
    }
}

/// Runs one translation: a phase directive and its clichés.
fn translate(rig: *Rig, phase: []const u8, cliches: []const u8, input: []const Catena) !void {
    try loadCodeTable(rig);
    try rig.machine.load(input_origin, input);
    var buffer: [256]u8 = undefined;
    try rig.load(try std.fmt.bufPrint(&buffer,
        \\.origin 10
        \\TRAD
        \\
        \\   G2  4000
        \\ GMIG
        \\ {s}
        \\   G0  1200
        \\   G1  1500
        \\   G2    21
        \\ RCL
        \\ FIN
        \\STOP
        \\.cliche {s}
    , .{ phase, cliches }));
    try rig.run(10);
}

fn expectOutput(rig: *const Rig, expected: []const Catena) !void {
    for (expected, 0..) |word, offset| try testing.expectEqual(word, try rig.word(output_origin + @as(Address, @intCast(offset))));
    // Nothing beyond, and the register has counted every word.
    try testing.expectEqual(output_origin + expected.len, rig.machine.registers[try Kind.trad.number(0)][1]);
}

/// Bits read from the start of the output.
fn outputBits(rig: *const Rig, comptime count: usize) !u256 {
    var bits: u256 = 0;
    const words = comptime std.math.divCeil(usize, count, 24) catch unreachable;
    for (0..words) |offset| bits = bits << 24 | (try rig.word(output_origin + @as(Address, @intCast(offset)))).toInt();
    return bits >> words * 24 - count;
}

test "the course's card, from punches to storage [cours p.89-91]" {
    // A number in columns 1 to 6, a name of 13 letters in 10 to 38, and a signed
    // number of 6 digits in 51 to 56.
    var card: Card = try .punch("001234   LETTRES TREIZ                            000325");
    card.columns[50].insert(.eleven);
    var rig: Rig = try .init();
    defer rig.deinit();
    try translate(&rig, "CAMP 01", "MN TL 06 EL 03 MA TL 29 EL 12 NS TL 06 RP", &card.toImage());

    var expected: u256 = 0x001234;
    for (textWords("LETTRES TREIZ")[0..3]) |word| expected = expected << 24 | word.toInt();
    expected = expected << 6 | character.codeOf('Z').?;
    expected = expected << 6 | character.tabulation;
    expected = expected << 1 | 1;
    expected = expected << 24 | 0x000325;
    // Bull: "the index of register S will finally be on the 13th bit".
    const length = 24 + 14 * 6 + 1 + 6 * 4;
    try testing.expectEqual(13, length % 24);
    try testing.expectEqual(expected, try outputBits(&rig, length));
    // FIN rounds off the sixth word and sends it.
    try testing.expectEqual(output_origin + 6, rig.machine.registers[try Kind.trad.number(0)][1]);
}

test "storage opens out into whole words, and packs again [cours p.80-84]" {
    const price = try Number.fixed(-12550, 2);
    const processing = textWords("DUPONT      ") ++ [_]Catena{.fromInt(0x001234)} ++ price.encode();
    const cliches = "MA TL 12 MN TL 06 NS TL 10 RP";
    var packing: Rig = try .init();
    defer packing.deinit();
    try translate(&packing, "TVMN", cliches, &processing);
    // Name and tabulation, digits, sign, exponent, mantissa.
    const length = 7 * 6 + 6 * 4 + 1 + 8 + 10 * 4;
    const packed_words = comptime std.math.divCeil(usize, length, 24) catch unreachable;
    var stored: [packed_words]Catena = undefined;
    for (&stored, 0..) |*word, offset| word.* = try packing.word(output_origin + @as(Address, @intCast(offset)));

    var opening: Rig = try .init();
    defer opening.deinit();
    try translate(&opening, "MVTN", cliches, &stored);
    try expectOutput(&opening, &processing);

    var copying: Rig = try .init();
    defer copying.deinit();
    try translate(&copying, "MVMN", cliches, &stored);
    try expectOutput(&copying, &stored);
}

test "the same negative number by standard form and step by step [cours p.103-104]" {
    // 325 with its point after the second digit.
    const expected = (Number{ .negative = true, .exponent = 42, .mantissa = 3250000000 }).encode();
    var signed: Card = try .punch("325");
    signed.columns[0].insert(.eleven);
    const plain: Card = try .punch("325");
    const cases = [_]struct { []const u8, []const u8, Card }{
        .{ "CATP 01", "NS 4 2 TL 03 MA RP", signed },
        .{ "CAT  02", "MN RU 8 KL 02 4 2 TL 03 SL 02 RP", plain },
    };
    for (cases) |case| {
        const phase, const cliches, const card = case;
        var rig: Rig = try .init();
        defer rig.deinit();
        try translate(&rig, phase, cliches, &card.toImage());
        try expectOutput(&rig, &expected);
    }
}

test "constants, in digits and in bits [cours p.102]" {
    const cases = [_]struct { []const u8, Catena }{
        .{ "MN KL 03 2 1 9 RP", .fromInt(0x219000) },
        // Bull's 19 in binary, 10011.
        .{ "BN KU SL 02 KL 02 RP", .fromInt(0b10011 << 19) },
    };
    for (cases) |case| {
        const cliches, const expected = case;
        var rig: Rig = try .init();
        defer rig.deinit();
        try translate(&rig, "MVT", cliches, &.{});
        try expectOutput(&rig, &.{expected});
    }
}

test "editing for the printer [cours p.101-103]" {
    const amount: Catena = .fromInt(0x001050);
    const number = (try Number.fixed(-325, 0)).encode();
    const cases = [_]struct { []const u8, []const u8, []const Catena, []const Catena }{
        .{ "TIP", "MN TL 06 SL 02 RP", &.{amount}, &textWords("  1050  ") },
        .{ "TIP", "MN TZ TL 06 SL 02 RP", &.{amount}, &textWords("001050  ") },
        .{ "TIP", "MN CE TL 06 SL 02 RP", &.{amount}, &textWords(" *1050  ") },
        // Zeros to the right keep printing across a full stop.
        .{ "TIP", "MN TL 03 KU . TL 03 SU RP", &.{amount}, &textWords("  1.050 ") },
        .{ "TIPP", "NS SU EL 05 TL 05 SU RP", &number, &textWords("−   325 ") },
        .{ "TIPN", "NS SU EL 05 TL 05 SL 02 RP", &number, &textWords("− 50   325  ") },
        // What was left of the first word is passed over.
        .{ "TIP", "MA TL 02 MA TL 04 SL 02 RP", &textWords("ABCDEFGH"), &textWords("ABEFGH  ") },
    };
    for (cases) |case| {
        const phase, const cliches, const input, const expected = case;
        var rig: Rig = try .init();
        defer rig.deinit();
        try translate(&rig, phase, cliches, input);
        try expectOutput(&rig, expected);
    }
}

fn outputCard(rig: *const Rig) !Card {
    var image: [card_module.image_words]Catena = undefined;
    for (&image, 0..) |*word, offset| word.* = try rig.word(output_origin + @as(Address, @intCast(offset)));
    return .fromImage(&image);
}

test "numbers and signs punched into cards [cours p.83, p.102-103, p.105]" {
    var expected: Card = try .punch("ABC 00325 00100");
    expected.columns[4].insert(.eleven);
    expected.columns[10].insert(.twelve);
    // Four perforations over one another, a combination that is no character.
    expected.columns[16] = .initMany(&.{ .nine, .seven, .four, .twelve });
    const input = textWords("ABC ") ++ (try Number.fixed(-325, 5)).encode() ++ (try Number.fixed(100, 5)).encode();
    var rig: Rig = try .init();
    defer rig.deinit();
    try translate(&rig, "TCAPS01", "MA TL 04 NS EL 05 TL 05 SU NS EL 05 TL 05 SL 01 RL 03 9 7 4 KU * RP", &input);
    try testing.expectEqual(expected, try outputCard(&rig));
}

test "a character takes 15 to 20 microseconds [manual_1961 p.39]" {
    const input: [30]Catena = @splat(textWords("ABCD")[0]);
    const Case = struct { []const u8, []const u8 };
    for ([_]Case{ .{ "TIP", "MA TL 63 TL 57 RP" }, .{ "TVM", "MA TL 63 TL 57 RP" } }) |case| {
        var rig: Rig = try .init();
        defer rig.deinit();
        try translate(&rig, case[0], case[1], &input);
        // From the end of the phase directive to that of RCL.
        const average = rig.cyclesBetween(1, 2) * timing.cycle / std.time.ns_per_us / (4 * input.len);
        try testing.expect(average >= 15 and average <= 20);
    }
}

test "marks of the transcoder [cours p.103-104, p.109]" {
    const minus: Card = try .punch("−325");
    const blank: Card = .{};
    const cases = [_]struct { []const u8, []const u8, Card, []const u5 }{
        // The column of a sign 9-8-2, for the programme to test.
        .{ "CAT  01", "CQ", minus, &.{ 1, 2, 8 } },
        .{ "CAT  01", "MA TL 04 RP", minus, &.{} },
        .{ "CAT  01", "MA TL 04 MA RP", blank, &.{14} },
        // This quarter of the matrix was never loaded.
        .{ "CAT  03", "MA TL 04 RP", minus, &.{ 14, 24 } },
    };
    for (cases) |case| {
        const phase, const cliches, const card, const marks = case;
        var rig: Rig = try .init();
        defer rig.deinit();
        try translate(&rig, phase, cliches, &card.toImage());
        try testing.expectEqual(Catena.marked(marks), rig.finishes.items[2].qualitative);
        const zone_absent = card.columns[0].count() == 0 or std.mem.eql(u8, cliches, "CQ") or marks.len == 2;
        try testing.expectEqual(zone_absent, rig.finishes.items[3].qualitative.has(13));
    }
}

test "an exponent punched across two groups of columns" {
    // The exponent stands in columns 24 and 25.
    var card: Card = try .punch("                       42325");
    card.columns[23].insert(.eleven);
    const number = (Number{ .negative = true, .exponent = 42, .mantissa = 3250000000 }).encode();
    var reading: Rig = try .init();
    defer reading.deinit();
    try translate(&reading, "CATNS01", "MA EL 23 NS TL 03 RP", &card.toImage());
    try expectOutput(&reading, &number);

    var punching: Rig = try .init();
    defer punching.deinit();
    try translate(&punching, "TCANS01", "MA SL 23 NS TL 03 SL 21 RP", &number);
    try testing.expectEqual(card, try outputCard(&punching));
}

/// One translation from or to paper tape. Each line of the table gives a memory of the
/// matrix and the cells from there on. Returns the marks at the return to the
/// programme.
fn translateTape(rig: *Rig, phase: []const u8, table: []const u8, cliches: []const u8, input: []const Catena) !Catena {
    return translateWithDatum(rig, phase, table, " RCL", " FIN", cliches, input);
}

/// With the restart datum at 1400.
fn translateWithDatum(rig: *Rig, phase: []const u8, table: []const u8, call: []const u8, finish: []const u8, cliches: []const u8, input: []const Catena) !Catena {
    try rig.machine.load(input_origin, input);
    var lines = std.mem.tokenizeScalar(u8, table, '\n');
    while (lines.next()) |line| {
        const first, const cells = std.mem.cutScalar(u8, line, ' ').?;
        const memory = try std.fmt.parseInt(u7, first, 10);
        var source: [128]u8 = undefined;
        try rig.load(try std.fmt.bufPrint(&source, ".origin {d}\n.mic {d} {s}", .{ @as(Address, 4000) + memory, memory % 64, cells }));
    }
    var buffer: [512]u8 = undefined;
    try rig.load(try std.fmt.bufPrint(&buffer,
        \\.origin 10
        \\TRAD
        \\
        \\   G2  4000
        \\ GMIG
        \\ GMID
        \\ {s}
        \\   G0  1200
        \\   G1  1500
        \\   G2    23
        \\   G3  1400
        \\{s}
        \\{s}
        \\STOP
        \\.cliche {s}
    , .{ phase, call, finish, cliches }));
    try rig.run(10);
    return rig.finishes.items[3].qualitative;
}

/// Three rows to a word, the last filled up with `filler`.
fn rowWords(comptime rows: []const Row, comptime filler: Row) [std.math.divCeil(usize, rows.len, 3) catch unreachable]Catena {
    var words: [std.math.divCeil(usize, rows.len, 3) catch unreachable]Catena = undefined;
    for (&words, 0..) |*word, index| {
        var bits: u24 = 0;
        for (index * 3..index * 3 + 3) |place| bits = bits << 8 | (if (place < rows.len) rows[place] else filler);
        word.* = .fromInt(bits);
    }
    return words;
}

const table_of_eight_channels =
    \\0 SP|000 A|001 B|002
    \\28 --|100
    \\31 --|120
    \\32 0|040 1|041 2|042 3|043
    \\64 TBD0 TBD1 TBD2 TBD3
    \\80 TBN TRC CCI
    \\127 ANC
;

test "words in their true length on paper tape and back [cours p.82-84, p.92-93]" {
    const number = (try Number.fixed(12, 0)).encode();
    const core = textWords("AB  ") ++ number;
    const tape = comptime rowWords(&rowsWithParity(&.{ 1, 2, 80, 66, character.plus, 33, 34 }), 0x80);
    var punching: Rig = try .init();
    defer punching.deinit();
    const matrix = comptime std.fmt.comptimePrint("{s}\n{d} +|{o:0>3}", .{ table_of_eight_channels, character.plus, character.plus });
    try testing.expectEqual(Catena.blank, try translateTape(&punching, "TBPP 08", matrix, "MA TL 04 NS TL 10 RP", &core));
    try expectOutput(&punching, &tape);

    // Cancelled rows may stand anywhere.
    const corrected = comptime rowWords(&rowsWithParity(&.{ 1, 127, 2, 80, 127, 66, character.plus, 33, 127, 34 }), 0x80);
    for ([_][]const Catena{ &tape, &corrected }) |rows| {
        var reading: Rig = try .init();
        defer reading.deinit();
        try testing.expectEqual(Catena.marked(&.{15}), try translateTape(&reading, "BPTP 07", matrix, "MA TL 04 NS 5 0 TL 10 RP", rows));
        try expectOutput(&reading, &core);
    }
}

test "what a programme learns from rows out of place [cours p.92-93]" {
    const cases = [_]struct { [4]u7, []const u5 }{
        .{ .{ 1, 81, 0, 0 }, &.{16} },
        // Row 122 octal is a cliché code: its holes go to positions 1 to 8.
        .{ .{ 1, 82, 0, 0 }, &.{ 24, 17, 7, 5, 2 } },
        // Too long a word loses its end.
        .{ .{ 1, 2, 1, 80 }, &.{ 24, 15 } },
        // Nothing stands in the matrix for this one, and the word is left empty.
        .{ .{ 5, 80, 0, 0 }, &.{ 24, 15, 14 } },
    };
    inline for (cases) |case| {
        const holes, const positions = case;
        var rig: Rig = try .init();
        defer rig.deinit();
        const input = comptime rowWords(&rowsWithParity(&holes), 0x80);
        var expected: Catena = .blank;
        for (positions) |position| expected = expected.with(position);
        try testing.expectEqual(expected, try translateTape(&rig, "BPTP 07", table_of_eight_channels, "MA TL 02 RP", &input));
    }
}

test "five channels go between two halves of a quarter [cours p.93]" {
    const table =
        \\0 SP A B
        \\31 DEM1
        \\33 1 2 TBN
        \\59 DEM0
    ;
    var rig: Rig = try .init();
    defer rig.deinit();
    const input = comptime rowWords(&.{ 1, 31, 1, 2, 27, 2, 31, 3 }, 0);
    try testing.expectEqual(Catena.marked(&.{15}), try translateTape(&rig, "BPTP 01", table, "MA TL 04 RP", &input));
    try expectOutput(&rig, &textWords("A12B"));
}

test "small letters cost a code on either side [cours p.95-96]" {
    const table =
        \\0 SP|SP A|a B|b
        \\29 033|033 036|036 037|037
    ;
    const core = [_]Catena{character.pack(.{ 30, 1, 29, 2 })};
    var punching: Rig = try .init();
    defer punching.deinit();
    _ = try translateTape(&punching, "TBPP 05", table, "MA TL 02 RP", &core);
    try expectOutput(&punching, &comptime rowWords(&.{ 0o36, 1, 0o33, 2, 0o37 }, 0));

    const back =
        \\0 SP|SP A|a B|b
        \\27 ZON0|ZON0 -- -- ZON1|ZON1 TBN|TBN
    ;
    var reading: Rig = try .init();
    defer reading.deinit();
    try testing.expectEqual(Catena.marked(&.{15}), try translateTape(&reading, "BPTP 05", back, "MA TL 02 RP", &comptime rowWords(&.{ 0o36, 1, 0o33, 2, 0o37 }, 0)));
    try expectOutput(&reading, &core);
}

/// A restart datum at 1400 for register `managed`, whose zones of `length` words
/// follow the address at 1410.
fn loadDatum(rig: *Rig, managed: u8, length: usize, first_length: usize) !void {
    var buffer: [256]u8 = undefined;
    try rig.load(try std.fmt.bufPrint(&buffer,
        \\.origin 1400
        \\.word {d}
        \\.word 0
        \\.word 0
        \\.word 0
        \\   G{c}  1410 S
        \\.word {d}
        \\   S3     7
    , .{ first_length, managed, length }));
}

test "the transcoder changes zones in the middle of a word [cours p.105-109]" {
    // Two words of tape, cut after the first; the rest stands elsewhere.
    const table = table_of_eight_channels;
    const rows = comptime rowWords(&rowsWithParity(&.{ 1, 2, 1, 2, 80, 2, 1, 2, 1, 80 }), 0x80);
    var rig: Rig = try .init();
    defer rig.deinit();
    try loadDatum(&rig, '0', 30, 1);
    try rig.machine.load(1410, &.{.fromInt(1300)});
    try rig.machine.load(1300, rows[1..]);
    const marks = try translateWithDatum(&rig, "BPTP 07", table, " RCLGE", " FIN", "MA TL 04 MA TL 04 RP", rows[0..1]);
    try testing.expectEqual(Catena.marked(&.{ 15, 18 }), marks);
    try expectOutput(&rig, &textWords("ABABBABA"));
    // Register 3 is back at the datum, and register 0 is in the new zone.
    const registers = rig.machine.registers[try Kind.trad.number(0)];
    try testing.expectEqual(1400, registers[3]);
    try testing.expectEqual(1300 + rows.len - 1, registers[0]);
}

test "the datum manages the output as well [cours p.108]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    try loadDatum(&rig, '1', 30, 1);
    try rig.machine.load(1410, &.{.fromInt(1700)});
    var whole: Rig = try .init();
    defer whole.deinit();
    const matrix = comptime std.fmt.comptimePrint("{s}", .{table_of_eight_channels});
    const text = textWords("ABBAAB");
    _ = try translateTape(&whole, "TBPP 08", matrix, "MA TL 06 RP", &text);
    const marks = try translateWithDatum(&rig, "TBPP 08", matrix, " RCLGS", " FIN", "MA TL 06 RP", &text);
    try testing.expect(marks.has(18));
    try testing.expectEqual(try whole.word(output_origin), try rig.word(output_origin));
    try testing.expectEqual(Catena.blank, try rig.word(output_origin + 1));
    for (0..2) |offset| {
        const place: Address = @intCast(offset);
        try testing.expectEqual(try whole.word(output_origin + 1 + place), try rig.word(1700 + place));
    }
}

test "a bad restart datum [cours p.106-108]" {
    for ([_][]const u8{ " RCLGE", " FINR" }) |directive| {
        var rig: Rig = try .init();
        defer rig.deinit();
        try testing.expectEqual(Catena.marked(&.{24}), try translateWithDatum(&rig, "BPTP 07", table_of_eight_channels, directive, " FIN", "MA RP", &.{}));
    }
}
