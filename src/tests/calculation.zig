//! Bull's examples and timings for the arithmetic unit and the comparator, and whole programmes.

const std = @import("std");
const testing = std.testing;
const Catena = @import("../word/catena.zig").Catena;
const Address = @import("../word/catena.zig").Address;
const Number = @import("../word/decimal.zig").Number;
const rig_module = @import("rig.zig");
const Rig = rig_module.Rig;
const arithmetic = rig_module.arithmetic;
const comparator = rig_module.comparator;

test "a 12 by 6 bit product takes 215 cycles one way and 158 the other [cours p.121]" {
    const a = 0b111111111111;
    const b = 0b111111;
    var rig: Rig = try .init();
    defer rig.deinit();
    try rig.machine.core.write(600, .fromInt(a));
    try rig.machine.core.write(601, .fromInt(0b10010110_111111_0110100101));
    // The first TKL takes in the address instructions, which Bull does not count.
    try rig.load(
        \\.origin 10
        \\LOGI
        \\
        \\   G0   600
        \\   G1   601
        \\   G2   700
        \\   G3   701
        \\ TKL  01  L
        \\ TCK  10  U
        \\ TCL  00  Z
        \\ MUL  06  D
        \\ TCK  10  U
        \\ TKL  06  L
        \\ TCK  00  Z
        \\ MUL  12  T
        \\STOP
    );
    try rig.run(10);
    try testing.expectEqual(215, rig.cyclesBetween(0, 3));
    try testing.expectEqual(158, rig.cyclesBetween(3, 7));
    try testing.expectEqual(a * b, (try rig.word(700)).toInt());
    try testing.expectEqual(a * b, (try rig.word(701)).toInt());
}

const run_length = 6;

/// Cycles between a request and a usable directive [cours p.120].
const feed = 6;

fn writeRun(rig: *Rig, origin: Address) !void {
    for (0..run_length) |index| try rig.machine.core.write(origin + @as(Address, @intCast(index)), .fromInt(@intCast(index + 1)));
}

test "a two-way comparison takes 5 + 5 cycles a word [cours p.78]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    for ([_]Address{ 600, 700, 800 }) |origin| try writeRun(&rig, origin);
    try rig.load(
        \\.origin 10
        \\COMP
        \\
        \\   G0   600
        \\   G1   700
        \\   G2   800
        \\ EFL
        \\ CDB      6
        \\STOP
    );
    try rig.run(10);
    try testing.expectEqual(feed + 5 + 5 * run_length, rig.cyclesBetween(0, 1));
    const marks = rig.finishes.items[1].qualitative;
    try testing.expectEqual(Catena.marked(&.{ 3, 4, 5 }), marks);
    try testing.expectEqual([3]Address{ 606, 706, 806 }, rig.machine.registers[comparator][0..3].*);
}

test "a comparison stops at the first difference, its registers further on [cours p.76]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    for ([_]Address{ 600, 800 }) |origin| try writeRun(&rig, origin);
    try rig.machine.core.write(802, .ones);
    try rig.load(
        \\.origin 10
        \\COMP
        \\
        \\   G0   600
        \\   G2   800
        \\ EFL
        \\ CMP2     6
        \\STOP
    );
    try rig.run(10);
    const words_compared = 3;
    try testing.expectEqual(feed + 5 + 3 * words_compared, rig.cyclesBetween(0, 1));
    try testing.expectEqual(Catena.marked(&.{ 2, 5, 6 }), rig.finishes.items[1].qualitative);
    // Last pair compared at 602 and 802: registers end 3 and 2 further.
    try testing.expectEqual(605, rig.machine.registers[comparator][0]);
    try testing.expectEqual(804, rig.machine.registers[comparator][2]);
}

test "copying takes 2 + 3 cycles a word and clearing 2 + 1 [cours p.78]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    try writeRun(&rig, 600);
    try rig.load(
        \\.origin 10
        \\COMP
        \\
        \\   G0   600
        \\   G1   900
        \\ EFL
        \\ TRR1     6
        \\ EFL
        \\ EFL      6
        \\STOP
    );
    try rig.machine.core.write(606, .ones);
    try rig.run(10);
    try testing.expectEqual(feed + 2 + 3 * run_length, rig.cyclesBetween(0, 1));
    try testing.expectEqual(feed + 2 + run_length, rig.cyclesBetween(2, 3));
    for (0..run_length) |index| try testing.expectEqual(index + 1, (try rig.word(@intCast(900 + index))).toInt());
    try testing.expect((try rig.word(606)).isBlank());
}

test "running a sum of prices" {
    var rig: Rig = try .init();
    defer rig.deinit();
    try rig.load(".origin 600\n.number 1250 2\n.number 399 2\n.number -149 2");
    try rig.load(
        \\.origin 10
        \\ARIT
        \\
        \\   G0   600
        \\   G1   700
        \\ ADDP  200P
        \\ ADDP  2P0U
        \\  09     18
        \\STOP
        \\  PC    500
        \\STOP
    );
    try rig.run(10);
    const total: Number = try .decode(.{ try rig.word(700), try rig.word(701) });
    try testing.expectEqual(try Number.fixed(1500, 2), total);
    try testing.expectEqual(1, (try rig.word(500)).address);
    try testing.expectEqual([2]Address{ 606, 700 }, rig.machine.registers[arithmetic][0..2].*);
}

test "ten towns are put in alphabetical order" {
    const towns = 1042;
    const length = 3;
    var rig: Rig = try .init();
    defer rig.deinit();
    try rig.load(@embedFile("sort.g60"));
    const strasbourg = try rig.word(towns);
    const angouleme = try rig.word(towns + 7 * length);
    try rig.run(1000);
    try testing.expectEqual(angouleme, try rig.word(towns));
    try testing.expectEqual(strasbourg, try rig.word(towns + 9 * length));
    for (0..9) |index| {
        const place: Address = @intCast(towns + index * length);
        const first = try rig.word(place);
        const second = try rig.word(place + length);
        try testing.expect(first.toInt() <= second.toInt());
    }
}
