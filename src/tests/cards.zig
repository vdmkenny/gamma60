//! The card units at work.

const std = @import("std");
const testing = std.testing;
const Catena = @import("../word/catena.zig").Catena;
const Kind = @import("../units/catalogue.zig").Kind;
const machine_module = @import("../machine.zig");
const CardUnit = @import("../units/card_unit.zig").CardUnit;
const Deck = @import("../media/card.zig").Deck;
const rig_module = @import("rig.zig");
const Rig = rig_module.Rig;

fn deckOf(text: []const u8) !Deck {
    var line: usize = 0;
    return .fromText(testing.allocator, text, &line);
}

fn expectDeck(expected: []const u8, deck: *const Deck) !void {
    var text: std.Io.Writer.Allocating = .init(testing.allocator);
    defer text.deinit();
    try deck.writeText(&text.writer);
    try testing.expectEqualStrings(expected, text.written());
}

/// Runs directives of the card unit, one a line.
fn runCards(rig: *Rig, directives: []const u8) !void {
    var buffer: [1024]u8 = undefined;
    try rig.load(try std.fmt.bufPrint(&buffer, ".origin 10\nPECT      1\n\n{s}\nSTOP", .{directives}));
    try rig.begin(10, 10 * std.time.ns_per_s);
}

fn expectMarks(rig: *const Rig, expected: []const []const u5) !void {
    try testing.expectEqual(expected.len, rig.finishes.items.len);
    for (expected, rig.finishes.items) |positions, finish| {
        var marks: Catena = .blank;
        for (positions) |position| marks = marks.with(position);
        try testing.expectEqual(marks, finish.qualitative);
    }
}

const card_number = Kind.lect.number(1) catch unreachable;

test "reading a file to its last card, 300 a minute [cours p.122-128]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    const unit = rig.machine.first(CardUnit).?;
    unit.load(try deckOf("UN\nDEUX\n"));
    try runCards(&rig,
        \\   G0  3000
        \\   G1  3000
        \\ LECM1
        \\ LECM1
        \\ LECM1
        \\ LECM1
        \\ LECM1
        \\ APIB2
        \\ APIB2
        \\ APIB2
    );
    try expectMarks(&rig, &.{
        &.{},
        &.{1},
        &.{ 1, 2 },
        &.{ 2, 3, 6 },
        &.{ 3, 4 },
        &.{ 4, 5 },
        &.{5},
        &.{},
    });
    for (rig.finishes.items[1..], rig.finishes.items[0 .. rig.finishes.items.len - 1]) |finish, before| {
        try testing.expectEqual(200 * std.time.ns_per_ms, finish.time - before.time);
    }
    var deck = try deckOf("UN\nDEUX\n");
    defer deck.deinit(testing.allocator);
    for (deck.cards.items, 0..) |card, index| for (card.toImage(), 0..) |word, offset| {
        try testing.expectEqual(word, try rig.word(@intCast(3000 + 48 * index + offset)));
    };
    // A register moves only when a card passes its brushes.
    try testing.expectEqual(3096, rig.machine.registers[card_number][0]);
    try testing.expectEqual(3096, rig.machine.registers[card_number][1]);
    try expectDeck("UN\nDEUX\n", &unit.stackers[0]);
    try testing.expectEqual(0, unit.cardsInTrack());
}

test "a card not read alike twice goes to a pocket [cours p.124-125]" {
    const cases = [_]struct { []const u8, []const u8, []const u8 }{
        .{ " APIB2", "", "UN\n" },
        // The choice is lost if the card is left behind.
        .{ " APIP\n APIB2", "UN\n", "" },
    };
    for (cases) |case| {
        const onward, const stacked, const pocketed = case;
        var rig: Rig = try .init();
        defer rig.deinit();
        const unit = rig.machine.first(CardUnit).?;
        unit.load(try deckOf("UN\n"));
        var buffer: [256]u8 = undefined;
        // Compared with 48 blank words.
        try runCards(&rig, try std.fmt.bufPrint(&buffer,
            \\   G0  3000
            \\   G1  3500
            \\ LECM1
            \\ LECM1
            \\ LECM1
            \\ SCL 2
            \\{s}
            \\ APIP
            \\ APIP
            \\ APIP
        , .{onward}));
        try testing.expectEqual(Catena.marked(&.{ 2, 6, 7 }), rig.finishes.items[2].qualitative);
        try expectDeck(stacked, &unit.stackers[0]);
        try expectDeck("", &unit.stackers[1]);
        try expectDeck(pocketed, &unit.stackers[2]);
    }
}

test "punching adds to what the card has [cours p.124-126]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    const unit = rig.machine.first(CardUnit).?;
    unit.load(try deckOf("AB\n"));
    var wanted = try deckOf("  CD\nABCD\n");
    defer wanted.deinit(testing.allocator);
    const images = [2][48]Catena{ wanted.cards.items[0].toImage(), wanted.cards.items[1].toImage() };
    try rig.machine.load(3000, &images[0]);
    try rig.machine.load(3048, &images[1]);
    try runCards(&rig,
        \\   G0  3000
        \\   G1  3048
        \\ PERM1
        \\ PERM1
        \\ PERM1
        \\ PERM1
        \\ PERM1
        \\ PERP
        \\ APIP
    );
    try expectMarks(&rig, &.{ &.{}, &.{1}, &.{ 2, 6 }, &.{3}, &.{4}, &.{5}, &.{} });
    try expectDeck("ABCD\n", &unit.stackers[0]);
}

test "a card unit stops for its operator [cours p.127]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    const unit = rig.machine.first(CardUnit).?;
    try runCards(&rig, "   G0  3000\n LECM1\n DMI\n LECM1\n LECM1");
    try expectMarks(&rig, &.{ &.{24}, &.{} });
    try testing.expectEqual(.red, unit.call.lamp);
    unit.load(try deckOf("UN\n"));
    try rig.machine.pressStart(card_number);
    try rig.settle(20 * std.time.ns_per_s);
    try expectMarks(&rig, &.{ &.{24}, &.{}, &.{}, &.{1} });
}

test "a card reader has no punching track [cours p.129]" {
    const elements = [_]machine_module.Config.Entry{.{ .kind = .lect, .index = 1 }};
    var rig: Rig = .{ .machine = try .init(testing.allocator, .{ .elements = &elements }) };
    defer rig.deinit();
    const unit = rig.machine.first(CardUnit).?;
    unit.load(try deckOf("UN\n"));
    try runCards(&rig, " APIM1\n APIM1\n APIM1\n APIB2\n PERM1\n SCP 1");
    try expectMarks(&rig, &.{ &.{}, &.{1}, &.{ 2, 6 }, &.{}, &.{ 24, 17 }, &.{ 24, 17 } });
    try expectDeck("UN\n", &unit.stackers[0]);
}
