//! The printer at work.

const std = @import("std");
const testing = std.testing;
const Catena = @import("../word/catena.zig").Catena;
const Kind = @import("../units/catalogue.zig").Kind;
const Printer = @import("../units/printer.zig").Printer;
const rig_module = @import("rig.zig");
const Rig = rig_module.Rig;
const textWords = rig_module.textWords;

fn printerOf(rig: *Rig) *Printer {
    return rig.machine.first(Printer).?;
}

fn expectPaper(rig: *Rig, expected: []const u8) !void {
    var text: std.Io.Writer.Allocating = .init(testing.allocator);
    defer text.deinit();
    try printerOf(rig).paper.writeText(&text.writer);
    try testing.expectEqualStrings(expected, text.written());
}

test "300 lines a minute, and a turn lost for each 50 lines of a long skip [cours p.130, p.134]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    try rig.machine.load(3000, &textWords("GAMMA 60"));
    const cases = [_]struct { []const u8, u64 }{
        .{ "1", 1 }, .{ "10", 1 }, .{ "11", 2 }, .{ "50", 2 }, .{ "51", 3 }, .{ "255", 7 },
    };
    var source: std.Io.Writer.Allocating = .init(testing.allocator);
    defer source.deinit();
    try source.writer.writeAll(".origin 10\nIMPR\n\n   G0  3000\n IMP");
    for (cases) |case| try source.writer.print("\n   G0  3000\n IMP  {s:>5}", .{case[0]});
    try source.writer.writeAll("\nSTOP");
    try rig.load(source.written());
    try rig.begin(10, 10 * std.time.ns_per_s);

    const finishes = rig.finishes.items;
    var line: usize = 0;
    for (cases, 1..) |case, index| {
        const skip, const turns = case;
        try testing.expectEqual(turns * 200 * std.time.ns_per_ms, finishes[index].time - finishes[index - 1].time);
        line += try std.fmt.parseInt(usize, skip, 10);
        try testing.expectEqual(line, printerOf(&rig).paper.impressions.items[index].line);
    }
    // Every line is read from core whole [cours p.133].
    try testing.expectEqual(3030, rig.machine.registers[try Kind.impr.number(0)][0]);
}

test "the control hole is marked once a sheet [cours p.133, p.135]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    try rig.load(".origin 10\nIMPR\n\n IMP\n IMP     65\n IMP      1\nSTOP");
    try rig.begin(10, 10 * std.time.ns_per_s);
    const hole: Catena = .marked(&.{ 23, 1 });
    for ([_]Catena{ hole, .blank, hole }, rig.finishes.items) |expected, finish| try testing.expectEqual(expected, finish.qualitative);
}

test "a printer that called the operator holds the next line back [cours p.135]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    try rig.machine.load(3000, &textWords("SUITE"));
    try rig.load(".origin 10\nIMPR\n\n DMF\n SDF      1\n   G0  3000\n IMP\nSTOP");
    try rig.begin(10, std.time.ns_per_s);
    try testing.expectEqual(2, rig.finishes.items.len);
    try expectPaper(&rig, "");
    try testing.expectEqual(.green, printerOf(&rig).call.lamp);

    try rig.machine.pressStart(try Kind.impr.number(0));
    try rig.settle(2 * std.time.ns_per_s);
    try expectPaper(&rig, "SUITE\n");
}

test "both papers get the line, each at its own pace [cours p.130-135]" {
    const cases = [_]struct { usize, []const u8, []const u8 }{
        .{ 0, "GAMMA 60\nGAMMA 60\n", "GAMMA 60\n\n\nGAMMA 60\n" },
        .{ 6, "GAMMA\nGAMMA\n", "      60\n\n\n      60\n" },
    };
    for (cases) |case| {
        const first_column, const first, const second = case;
        var rig: Rig = try .init();
        defer rig.deinit();
        printerOf(&rig).second = .{ .first_column = first_column };
        try rig.machine.load(3000, &textWords("GAMMA 60"));
        try rig.load(".origin 10\nIMPR\n\n   G0  3000\n IMP\n SDF      3\n   G0  3000\n IMP      1\nSTOP");
        try rig.begin(10, std.time.ns_per_s);
        try expectPaper(&rig, first);
        var text: std.Io.Writer.Allocating = .init(testing.allocator);
        defer text.deinit();
        try printerOf(&rig).second.?.paper.writeText(&text.writer);
        try testing.expectEqualStrings(second, text.written());
        try testing.expectEqual(Catena.marked(&.{ 23, 1, 2 }), rig.finishes.items[0].qualitative);
        try testing.expectEqual(Catena.blank, rig.finishes.items[rig.finishes.items.len - 1].qualitative);
    }
}
