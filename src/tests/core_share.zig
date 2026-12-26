//! The share of the core store that each unit takes, against the table of one of the
//! machine's designers [bosset p.350].

const std = @import("std");
const testing = std.testing;
const CardUnit = @import("../units/card_unit.zig").CardUnit;
const Deck = @import("../media/card.zig").Deck;
const drum = @import("../units/drum.zig");
const tape = @import("../media/tape.zig");
const timing = @import("../central/timing.zig");
const Rig = @import("rig.zig").Rig;

/// Share between the first and the last of a programme's directives.
fn shareOf(rig: *Rig, source: []const u8) !f64 {
    try rig.load(source);
    try rig.begin(10, 10 * std.time.ns_per_s);
    return rig.coreShare(0, rig.finishes.items.len - 1);
}

test "printer: 0.0015" {
    var rig: Rig = try .init();
    defer rig.deinit();
    try testing.expectApproxEqAbs(0.0015, try shareOf(&rig,
        \\.origin 10
        \\IMPR
        \\
        \\   G0  3000
        \\ IMP
        \\   G0  3000
        \\ IMP
        \\   G0  3000
        \\ IMP
        \\STOP
    ), 0.00005);
}

test "card reader: 0.002 for each pair of brushes" {
    var rig: Rig = try .init();
    defer rig.deinit();
    var line: usize = 0;
    rig.machine.first(CardUnit).?.load(try Deck.fromText(testing.allocator, "UN\nDEUX\nTROIS\nQUATRE\n", &line));
    try rig.load(".origin 10\nPECT      1\n\n   G0  3000\n   G1  3000\n LECM1\n LECM1\n LECM1\nSTOP");
    try rig.begin(10, 10 * std.time.ns_per_s);
    try testing.expectApproxEqAbs(0.002, rig.coreShare(1, 2) / 2, 0.0005);
}

test "tape drive: about 0.0435 in blocks of 250 words" {
    const words = 250;
    const time = tape.gap_time + (words + 2 * tape.lead_words) * tape.word_time;
    const share = @as(f64, @floatFromInt(timing.cycles(words))) / @as(f64, @floatFromInt(time));
    try testing.expectApproxEqAbs(0.0435, share, 0.0015);
}

test "drum: 0.125 for tracks of 256 words, less for those of 200 (`drum-size`)" {
    var rig: Rig = try .init();
    defer rig.deinit();
    const share = try shareOf(&rig, ".origin 10\nTAMB      1\n\n   G0  3000\n DAO      0\n TRT   8000\nSTOP");
    try testing.expectApproxEqAbs(0.125 * @as(f64, drum.words_per_track) / 256, share, 0.001);
}
