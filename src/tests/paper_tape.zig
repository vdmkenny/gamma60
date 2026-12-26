//! The paper tape units at work.

const std = @import("std");
const testing = std.testing;
const Catena = @import("../word/catena.zig").Catena;
const Kind = @import("../units/catalogue.zig").Kind;
const paper_tape = @import("../units/paper_tape.zig");
const punched_tape = @import("../media/punched_tape.zig");
const Row = punched_tape.Row;
const rig_module = @import("rig.zig");
const Rig = rig_module.Rig;
const rowsWithParity = rig_module.rowsWithParity;

test "300 characters a second in, 25 out [manual_1961 p.43, p.45]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    const rows = rowsWithParity(&.{ 1, 2, 3, 4, 5, 6 });
    rig.machine.first(paper_tape.Reader).?.load(try .fromBytes(testing.allocator, &rows));
    try rig.load(".origin 10\nLEBA\n\n   G0  3000\n LIR      2\nPEBA\n\n   G0  3000\n PBA      2\nSTOP");
    try rig.begin(10, std.time.ns_per_s);
    const finishes = rig.finishes.items;
    try testing.expectEqual(20, finishes[0].time / std.time.ns_per_ms);
    try testing.expectEqual(240, (finishes[1].time - finishes[0].time) / std.time.ns_per_ms);
    for (finishes) |finish| try testing.expectEqual(Catena.blank, finish.qualitative);
    try testing.expectEqualSlices(Row, &rows, rig.machine.first(paper_tape.Punch).?.tape.rows.items);
}

test "the reader stops at a bad row and at the end of the tape [manual_1961 p.45]" {
    const good = rowsWithParity(&.{ 1, 2, 3, 4, 5 });
    var bad = good;
    bad[3] ^= 1;
    const Case = struct { rows: []const Row, channels: u4 = 8, marks: []const u5, second: u24, position: usize };
    const cases = [_]Case{
        .{ .rows = &bad, .marks = &.{ 24, 22 }, .second = 0, .position = 4 },
        .{ .rows = &good, .marks = &.{ 23, 20 }, .second = @as(u24, good[3]) << 16 | @as(u24, good[4]) << 8, .position = 5 },
        // Tape of 5 channels has no parity.
        .{ .rows = &bad, .channels = 5, .marks = &.{ 23, 20 }, .second = 0x050500, .position = 5 },
        .{ .rows = &.{}, .marks = &.{ 23, 20 }, .second = 0, .position = 0 },
    };
    for (cases) |case| {
        var rig: Rig = try .init();
        defer rig.deinit();
        const reader = rig.machine.first(paper_tape.Reader).?;
        reader.load(try .fromBytes(testing.allocator, case.rows));
        reader.channels = case.channels;
        try rig.load(".origin 10\nLEBA\n\n   G0  3000\n LIR      9\nSTOP");
        try rig.begin(10, std.time.ns_per_s);
        var marks: Catena = .blank;
        for (case.marks) |position| marks = marks.with(position);
        try testing.expectEqual(marks, rig.finishes.items[0].qualitative);
        try testing.expectEqual(Catena.fromInt(case.second), try rig.word(3001));
        try testing.expectEqual(case.position, reader.tape.position);
    }
}

test "paper tape units that called the operator hold work back [instructions_fr p.4]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    rig.machine.first(paper_tape.Reader).?.load(try .fromBytes(testing.allocator, &rowsWithParity(&.{ 1, 2, 3 })));
    try rig.load(".origin 10\nLEBA\n\n DMN\n   G0  3000\n LIR      1\nPEBA\n\n DMI\n   G0  3000\n PBA      1\nSTOP");
    try rig.begin(10, std.time.ns_per_s);
    try testing.expectEqual(Catena.blank, try rig.word(3000));
    try testing.expectEqual(.green, rig.machine.first(paper_tape.Reader).?.call.lamp);
    try rig.machine.pressStart(try Kind.leba.number(0));
    try rig.settle(2 * std.time.ns_per_s);
    try testing.expectEqual(0, rig.machine.first(paper_tape.Punch).?.tape.rows.items.len);
    try testing.expectEqual(.red, rig.machine.first(paper_tape.Punch).?.call.lamp);
    try rig.machine.pressStart(try Kind.peba.number(0));
    try rig.settle(3 * std.time.ns_per_s);
    try testing.expectEqualSlices(Row, &rowsWithParity(&.{ 1, 2, 3 }), rig.machine.first(paper_tape.Punch).?.tape.rows.items);
}
