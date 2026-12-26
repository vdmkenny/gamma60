//! Bull's plates and examples for the central unit: sequences, calls and addresses.

const std = @import("std");
const testing = std.testing;
const Catena = @import("../word/catena.zig").Catena;
const Address = @import("../word/catena.zig").Address;
const drum = @import("../units/drum.zig");
const element = @import("../central/element.zig");
const timing = @import("../central/timing.zig");
const rig_module = @import("rig.zig");
const Rig = rig_module.Rig;
const arithmetic = rig_module.arithmetic;
const comparator = rig_module.comparator;

const drum_1 = 101;
const drum_2 = 102;

test "plate 2: a drum transfer, then a comparison [cours p.21-23]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    for (0..5) |index| try rig.machine.core.write(@intCast(2545 + index), .fromInt(@intCast(0o100 + index)));
    for (0..2) |index| {
        try rig.machine.core.write(@intCast(1623 + index), .fromInt(@intCast(0o200 + index)));
        try rig.machine.core.write(@intCast(2500 + index), .fromInt(@intCast(0o300 + index)));
        try rig.machine.core.write(@intCast(3125 + index), .fromInt(@intCast(0o300 + index)));
    }
    try rig.load(
        \\.origin 98
        \\TAMB      2
        \\
        \\   G0  2545
        \\ DAO    310
        \\ TRT      5
        \\   G0  1623
        \\ DAO  14832
        \\ TRT      2
        \\COMP
        \\
        \\   G0  2500
        \\   G1  3125
        \\ CMP1     2
        \\STOP
    );
    try rig.run(98);

    const surface = rig.machine.unitOf(drum_2).?.tamb.surface;
    for (surface[310..315], 0..) |stored, index| try testing.expectEqual(0o100 + index, stored.toInt());
    for (surface[14832..14834], 0..) |stored, index| try testing.expectEqual(0o200 + index, stored.toInt());

    // Registers after the first transfer: RAC 2550, RAE 315, RAI 103.
    const first_transfer = rig.finishes.items[1];
    try testing.expectEqual(drum_2, first_transfer.number);
    const end: drum.Location = try .fromIndex(315);
    try testing.expectEqual(@as(Address, @bitCast(end)), first_transfer.qualitative.address);
    try testing.expectEqual(103, rig.after(102).sequences[drum_2].next);
    try testing.expectEqual(107, rig.after(106).sequences[comparator].next);
    try testing.expectEqual(111, rig.after(110).sequences[comparator].next);

    try testing.expectEqual([2]Address{ 2502, 3127 }, rig.machine.registers[comparator][0..2].*);
    try testing.expectEqual(1625, rig.machine.registers[drum_2][0]);
    try testing.expect(rig.finishes.getLast().qualitative.has(3));
}

test "plate 3: four sequences queue for the arithmetic unit [cours p.25-26]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    // The first sequence keeps the unit busy while the others arrive.
    try rig.load(
        \\.origin 100
        \\SIMU    540
        \\
        \\SIMU    112
        \\
        \\SIMU   5647
        \\
        \\ARIT
        \\
        \\   G0   600
        \\ TERN   0 P
        \\STOP
    );
    for ([_][]const u8{ "540", "112", "5647" }) |origin| {
        var buffer: [96]u8 = undefined;
        try rig.load(try std.fmt.bufPrint(&buffer, ".origin {s}\nARIT\n\nTAMB      1\n\nSTOP", .{origin}));
    }
    try rig.run(100);

    var order: std.ArrayList(Address) = .empty;
    defer order.deinit(testing.allocator);
    for (rig.steps.items) |step| switch (step.address) {
        107, 541, 113, 5648 => try order.append(testing.allocator, step.address),
        else => {},
    };
    // Resumed in the order in which they asked.
    try testing.expectEqualSlices(Address, &.{ 541, 113, 5648, 107 }, order.items);
}

test "figure 2: the registers of a chain of four sequences [bosset p.352]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    try rig.load(".origin 50\nSIMU    200\n\nSIMU    300\n\nSIMU    400\n\n  31    100");
    // SIMU goes to its new sequence at once, so the one at 100 starts last.
    const origins = [_]Address{ 200, 300, 400, 100 };
    for (origins) |origin| {
        var buffer: [96]u8 = undefined;
        try rig.load(try std.fmt.bufPrint(&buffer, ".origin {d}\nARIT\n\n   G0   600\n TERN   0 P\nSTOP", .{origin}));
    }
    try rig.run(50);

    const Chain = @TypeOf(rig.after(100).chain);
    const on_arrival = [_]Chain{ .{}, .{ .first = 301, .last = 301 }, .{ .first = 301, .last = 401 }, .{ .first = 301, .last = 101 } };
    const on_leaving = [_]Chain{ .{ .first = 401, .last = 101 }, .{ .first = 101, .last = 101 }, .{} };
    for (origins, on_arrival) |origin, chain| try testing.expectEqual(chain, rig.after(origin).sequences[arithmetic].chain);
    // The first instruction of a resumed sequence shows what its call left behind.
    for (origins[1..], on_leaving) |origin, chain| {
        const resumed = rig.after(origin + 2);
        try testing.expectEqual(chain, resumed.sequences[arithmetic].chain);
        try testing.expectEqual(origin + 3, resumed.current);
    }
    try testing.expectEqual(null, rig.machine.program_distributor.sequences[arithmetic].next);
}

test "plate 4: three sequences share one virtual element [cours p.31]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    try rig.load(
        \\.origin 50
        \\SIMU    200
        \\
        \\SIMU    300
        \\
        \\  31    100
    );
    // The first sequence holds the element for a turn of the drum.
    try rig.load(
        \\.origin 100
        \\TAMB      1
        \\
        \\PROT   1000
        \\
        \\   G0   600
        \\ TTR      1
        \\LIBE   1000
        \\
        \\STOP
    );
    inline for (.{ "200\nLOGI", "300\nCOMP" }) |start| {
        try rig.load(".origin " ++ start ++
            \\
            \\
            \\PROT   1000
            \\
            \\TAMB      2
            \\
            \\LIBE   1000
            \\
            \\STOP
        );
    }
    const image: Address = 1000;
    var images: std.ArrayList([2]Catena) = .empty;
    defer images.deinit(testing.allocator);
    rig.image = .{ .address = image, .states = &images };
    try rig.run(50);

    const occupied: Catena = .marked(&.{24});
    const expected = [_][2]Catena{
        .{ occupied, .blank },
        .{ occupied.merged(.{ .address = 203 }), .{ .address = 203 } },
        .{ occupied.merged(.{ .address = 203 }), .{ .address = 303 } },
        .{ occupied.merged(.{ .address = 303 }), .{ .address = 303 } },
        .{ occupied, .blank },
        .{ .blank, .blank },
    };
    try testing.expectEqualSlices([2]Catena, &expected, images.items);
}

test "plate 5: a cascade of SIMU [cours p.36-37]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    // Bull's third branch uses a tape selector; drum 1 stands in for it.
    try rig.load(
        \\.origin 95
        \\ARIT
        \\
        \\  31    100
        \\
        \\
        \\SIMU    200
        \\
        \\   G0   600
        \\   G1   600
        \\ ADDN   01P
        \\STOP
    );
    try rig.load(".origin 200\nSIMU    300\n\nTAMB      1\n\nSTOP");
    try rig.load(".origin 300\nSIMU    400\n\nCOMP\n\nSTOP");
    try rig.load(".origin 400\nTAMB      2\n\nSTOP");
    try rig.run(95);

    const order = [_]Address{ 95, 96, 97, 100, 200, 300, 400, 101, 102, 103, 104, 201, 202, 301, 302 };
    for (order, rig.steps.items[0..order.len]) |address, step| try testing.expectEqual(address, step.address);

    const Chain = @TypeOf(rig.after(100).chain);
    try testing.expectEqual(Chain{ .first = 101, .last = 101 }, rig.after(100).chain);
    try testing.expectEqual(200, rig.after(100).current);
    try testing.expectEqual(Chain{ .first = 101, .last = 201 }, rig.after(200).chain);
    try testing.expectEqual(Chain{ .first = 101, .last = 301 }, rig.after(300).chain);
    try testing.expectEqual(Chain{ .first = 201, .last = 301 }, rig.after(101).chain);
    try testing.expectEqual(Chain{ .first = 301, .last = 301 }, rig.after(201).chain);
    try testing.expectEqual(Chain{}, rig.after(301).chain);

    try testing.expectEqual(401, rig.after(400).sequences[drum_2].next);
    try testing.expectEqual(105, rig.after(104).sequences[arithmetic].next);
    try testing.expectEqual(203, rig.after(202).sequences[drum_1].next);
    try testing.expectEqual(303, rig.after(302).sequences[comparator].next);
}

test "a join takes effect on the last call only [cours p.35]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    try rig.load(
        \\.origin 100
        \\SIMU    110
        \\
        \\SIMU    120
        \\
        \\COMP
        \\
        \\  31    130
    );
    try rig.load(".origin 110\nTAMB      1\n\n TTR      1\n  31    130");
    try rig.load(".origin 120\nTAMB      2\n\n TTR      1\n  31    130");
    try rig.load(".origin 130\nLOGI2\n\n  PC    500\nSTOP");
    try rig.run(100);
    try testing.expectEqual(1, (try rig.word(500)).address);
    try testing.expect((try rig.word(131)).isBlank());
}

test "computing an address with register B [cours p.58-59]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    try rig.machine.core.write(100, .{ .address = 36 });
    try rig.load(".origin 1025\n  31      0 S");
    const before = try rig.word(1025);
    try rig.load(".origin 10\n  TB   1025\n  GB     64\n  AB    100 S\n  RB   1025\nSTOP");
    try rig.run(10);
    const changed = try rig.word(1025);
    try testing.expectEqual(100, changed.address);
    try testing.expectEqual(before.upper, changed.upper);
}

test "a subroutine returns through its first line [cours p.30, p.54]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    try rig.load(".origin 10\nLOGI\n\n  31    300\n  PC    500\nSTOP");
    try rig.load(".origin 300\n.memory 1\n  RI      0M\n  PC    501\n  31      0MS");
    try rig.run(10);
    try testing.expectEqual(1, (try rig.word(500)).address);
    try testing.expectEqual(1, (try rig.word(501)).address);
}

test "DI repeats a loop N times and restores its count [cours p.57]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    for ([_]Address{ 400, 401 }) |address| try rig.machine.core.write(address, .{ .address = 5 });
    try rig.load(".origin 10\nLOGI\n\n  DI    400\n  14     16\n  PC    500\n  31     12\nSTOP");
    try rig.run(10);
    try testing.expectEqual(5, (try rig.word(500)).address);
    try testing.expectEqual(5, (try rig.word(400)).address);
}

test "a relative address holds its instruction for one cycle [patent_1959 German version]" {
    var durations: [2]u64 = undefined;
    for (&durations, [_][]const u8{ "13 ", "13R" }) |*duration, address| {
        var rig: Rig = try .init();
        defer rig.deinit();
        var buffer: [64]u8 = undefined;
        try rig.load(try std.fmt.bufPrint(&buffer, ".origin 10\nCOMP\n\n   G0    {s}\nSTOP", .{address}));
        try rig.run(10);
        duration.* = rig.machine.now;
    }
    try testing.expectEqual(durations[0] + timing.cycle, durations[1]);
}
