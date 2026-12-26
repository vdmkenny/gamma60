//! Tape selectors at work, after Bull's course.

const std = @import("std");
const testing = std.testing;
const Catena = @import("../word/catena.zig").Catena;
const Address = @import("../word/catena.zig").Address;
const element = @import("../central/element.zig");
const Kind = @import("../units/catalogue.zig").Kind;
const tape_module = @import("../media/tape.zig");
const Tape = tape_module.Tape;
const rig_module = @import("rig.zig");
const Rig = rig_module.Rig;

/// Program of p.149, reading into two zones in turn until a mark or a bad block.
const continuous_reading =
    \\.origin 2000
    \\DERU      1                             0
    \\                                        1
    \\ LAV     10                             2
    \\SIMU      5R                            3
    \\                                        4
    \\  FI      6R                            5
    \\  31     10R                            6
    \\DERU      1                             7
    \\                                        8
    \\  31     12R                            9
    \\DERU      2                            10
    \\                                       11
    \\SIMU     19R                           12
    \\                                       13
    \\  TA     25R                           14
    \\  TB     26R                           15
    \\  RA     26R                           16
    \\  RB     25R                           17
    \\STOP                                   18
    \\   G0    25RS                          19
    \\ TRA                                   20
    \\  19     24R                           21
    \\  18     24R                           22
    \\  31      5R                           23
    \\STOP                                   24
    \\.word 4374
    \\.word 4540
;

const block_length = 100;

const block_time = tape_module.gap_time + (block_length + 2 * tape_module.lead_words) * tape_module.word_time;

const zones = [2]Address{ 0o4374, 0o4540 };

/// Blocks filled with their own number, then two marks.
fn numberedTape(count: u24, damaged: ?usize) !Tape {
    var tape: Tape = .{ .gpa = testing.allocator };
    errdefer tape.deinit();
    for (0..count) |index| {
        const words: [block_length]Catena = @splat(.fromInt(@intCast(index + 1)));
        try tape.append(.{ .block = .{ .words = &words, .damaged = index == damaged } });
    }
    for (0..2) |_| try tape.append(.mark);
    return tape;
}

test "in continuous running the tape does not stop between blocks [cours p.148-150]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    try rig.machine.mount(10, try numberedTape(4, null));
    try rig.load(continuous_reading);
    try rig.run(2000);

    // LAV, four blocks and two marks.
    const finishes = rig.finishes.items;
    try testing.expectEqual(7, finishes.len);
    for (1..4) |index| {
        try testing.expectEqual(block_time, finishes[index + 1].time - finishes[index].time);
        try testing.expectEqual(finishes[index].number ^ finishes[index + 1].number, finishes[1].number ^ finishes[2].number);
    }
    // The mark does not stop the other element's block.
    for (finishes[5..]) |finish| try testing.expectEqual(Catena.marked(&.{ 23, 19 }), finish.qualitative);
    for (zones, [_]u24{ 3, 4 }) |zone, expected| {
        for (0..block_length) |offset| {
            try testing.expectEqual(expected, (try rig.word(zone + @as(Address, @intCast(offset)))).toInt());
        }
    }
}

test "a bad block cancels the order waiting in the other element [cours p.149]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    try rig.machine.mount(10, try numberedTape(4, 1));
    try rig.load(continuous_reading);
    try rig.run(2000);

    const finishes = rig.finishes.items;
    try testing.expectEqual(4, finishes.len);
    for (finishes[2..]) |finish| {
        try testing.expectEqual(finishes[2].time, finish.time);
        try testing.expectEqual(Catena.marked(&.{ 23, 18 }), finish.qualitative);
    }
    try testing.expectEqual(2, rig.machine.drives.at(10).tape.?.position);
}

test "a block recorded from core reads back the same both ways [cours p.141-142]" {
    const length = 20;
    var rig: Rig = try .init();
    defer rig.deinit();
    try rig.machine.mount(3, .{ .gpa = testing.allocator });
    const block = try numberedWords(length);
    try rig.machine.load(3000, &block);
    try rig.load(
        \\.origin 10
        \\DERU      1
        \\
        \\ ECR      3
        \\   G0  3000
        \\ TRA
        \\ ECM
        \\ REB      3
        \\ LAV      3
        \\   G0  3100
        \\ TRA
        \\ LAR      3
        \\   G0  3219
        \\ TRA
        \\STOP
    );
    try rig.run(10);

    for (block[1..][0..length], 0..) |expected, offset| {
        try testing.expectEqual(expected, try rig.word(@intCast(3100 + offset)));
        try testing.expectEqual(expected, try rig.word(@intCast(3200 + offset)));
    }
    try testing.expectEqual(3199, rig.machine.registers[try Kind.deru.number(1)][0]);
    // The rewinding drive is busy when it is prepared, and the reading waits.
    const expected_marks = [_][]const u5{ &.{}, &.{}, &.{}, &.{}, &.{ 23, 21 }, &.{}, &.{}, &.{} };
    try testing.expectEqual(expected_marks.len, rig.finishes.items.len);
    for (expected_marks, rig.finishes.items) |marks, finish| try testing.expectEqual(Catena.marked(marks), finish.qualitative);
}

fn numberedWords(comptime length: usize) ![length + 2]Catena {
    var words: [length + 2]Catena = undefined;
    for (&words, 0..) |*each, index| each.* = .fromInt(@intCast(0o1000 + index));
    words[0] = .fromInt(length);
    words[length + 1] = .fromInt(length);
    return words;
}

test "marks for tape orders that cannot be carried out [cours p.150-151]" {
    const cases = [_]struct { []const u8, []const u5 }{
        .{ " ECR      4", &.{ 23, 16 } },
        // Selector 1 does not reach drive 13.
        .{ " LAV     13", &.{ 24, 17 } },
        // Nothing prepared.
        .{ " TRA", &.{ 24, 17 } },
        // No tape.
        .{ " LAV      5\n TRA", &.{ 24, 22 } },
        .{ " LAV      4\n ECM", &.{24} },
        .{ " ECR      6\n SAU", &.{24} },
        // The zone holds no length.
        .{ " ECR      6\n   G0  3000\n TRA", &.{24} },
    };
    for (cases) |case| {
        const directives, const marks = case;
        var rig: Rig = try .init();
        defer rig.deinit();
        try rig.machine.mount(4, try numberedTape(1, null));
        try rig.machine.mount(6, .{ .gpa = testing.allocator });
        rig.machine.drives.at(4).write_protected = true;
        var buffer: [128]u8 = undefined;
        try rig.load(try std.fmt.bufPrint(&buffer, ".origin 10\nDERU      1\n\n{s}\nSTOP", .{directives}));
        try rig.run(10);
        try testing.expectEqual(Catena.marked(marks), rig.finishes.getLast().qualitative);
    }
}

test "a drive that called the operator holds work back until its door is shut [cours p.147-148]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    try rig.machine.mount(4, try numberedTape(1, null));
    try rig.load(".origin 10\nDERU      1\n\n MAN      4\n LAV      4\n SAU\nSTOP");
    try rig.begin(10, std.time.ns_per_s);
    try testing.expectEqual(2, rig.finishes.items.len);
    try testing.expectEqual(Catena.marked(&.{ 23, 21 }), rig.finishes.getLast().qualitative);

    try rig.machine.closeDoor(4);
    try rig.settle(std.time.ns_per_s);
    try testing.expectEqual(3, rig.finishes.items.len);
    try testing.expectEqual(1, rig.machine.drives.at(4).tape.?.position);
}
