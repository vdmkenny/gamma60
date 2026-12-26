//! Bull's worked examples and plates, run on the whole machine.

const std = @import("std");
const testing = std.testing;
const Catena = @import("word/catena.zig").Catena;
const Address = @import("word/catena.zig").Address;
const assembler = @import("code_b/assembler.zig");
const drum = @import("units/drum.zig");
const element = @import("central/element.zig");
const machine_module = @import("machine.zig");
const Machine = machine_module.Machine;
const Number = @import("word/decimal.zig").Number;
const ProgramDistributor = @import("central/program_distributor.zig").ProgramDistributor;
const timing = @import("central/timing.zig");

const arithmetic = 1;
const comparator = 2;
const drum_1 = 101;
const drum_2 = 102;

/// A machine that records what its Program Distributor and elements do.
const Rig = struct {
    machine: Machine,
    steps: std.ArrayList(Step) = .empty,
    finishes: std.ArrayList(Finish) = .empty,

    /// Two words whose changes are recorded after each instruction.
    image: ?struct { address: Address, states: *std.ArrayList([2]Catena) } = null,

    const Step = struct { address: Address, after: ProgramDistributor };
    const Finish = struct { time: timing.Time, number: element.Number, qualitative: Catena };

    fn init() !Rig {
        return .{ .machine = try .init(testing.allocator, .{}) };
    }

    fn deinit(self: *Rig) void {
        self.steps.deinit(testing.allocator);
        self.finishes.deinit(testing.allocator);
        self.machine.deinit();
    }

    fn load(self: *Rig, source: []const u8) !void {
        var diagnostic: assembler.Diagnostic = .{};
        const program = try assembler.assemble(testing.allocator, source, &diagnostic);
        defer program.deinit(testing.allocator);
        try self.machine.load(program.origin, program.words);
    }

    fn run(self: *Rig, origin: Address) !void {
        self.machine.observer = .{ .context = self, .notify = record };
        try self.machine.start(origin);
        try testing.expectEqual(.at_rest, try self.machine.run(std.time.ns_per_s));
        // Every sequence ended, so nothing may still be active or waiting.
        const distributor = &self.machine.program_distributor;
        try testing.expectEqual(0, distributor.chain.first);
        for (distributor.sequences) |sequence| {
            try testing.expectEqual(null, sequence.next);
            try testing.expectEqual(0, sequence.chain.first);
        }
    }

    fn record(context: *anyopaque, machine: *const Machine, note: Machine.Observer.Note) void {
        const self: *Rig = @ptrCast(@alignCast(context));
        self.keep(machine, note) catch |err| std.debug.panic("recording failed: {t}", .{err});
    }

    fn keep(self: *Rig, machine: *const Machine, happened: Machine.Observer.Note) !void {
        switch (happened) {
            .instruction => |done| {
                try self.steps.append(testing.allocator, .{ .address = done.address, .after = machine.program_distributor });
                if (self.image) |image| try self.recordImage(image.address, image.states);
            },
            .finished => |done| try self.finishes.append(testing.allocator, .{
                .time = machine.now,
                .number = done.number,
                .qualitative = done.qualitative,
            }),
            .started, .transfer => {},
        }
    }

    fn recordImage(self: *const Rig, address: Address, states: *std.ArrayList([2]Catena)) !void {
        const state: [2]Catena = .{ try self.word(address), try self.word(address + 1) };
        const last = states.getLastOrNull() orelse [2]Catena{ .blank, .blank };
        if (!std.meta.eql(last, state)) try states.append(testing.allocator, state);
    }

    fn after(self: *const Rig, address: Address) *const ProgramDistributor {
        for (self.steps.items) |*step| if (step.address == address) return &step.after;
        @panic("this instruction was never carried out");
    }

    fn cyclesBetween(self: *const Rig, first: usize, last: usize) u64 {
        const elapsed = self.finishes.items[last].time - self.finishes.items[first].time;
        return elapsed / timing.cycle;
    }

    fn word(self: *const Rig, address: Address) !Catena {
        return self.machine.core.read(address);
    }
};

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

const tape_module = @import("media/tape.zig");
const Tape = tape_module.Tape;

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
const zones = [2]Address{ 0o4374, 0o4540 };
const block_length = 100;
const block_time = tape_module.gap_time + (block_length + 2 * tape_module.lead_words) * tape_module.word_time;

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
    try testing.expectEqual(3199, rig.machine.registers[try element.Kind.deru.number(1)][0]);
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
    rig.machine.observer = .{ .context = &rig, .notify = Rig.record };
    try rig.machine.start(10);
    try testing.expectEqual(.at_rest, try rig.machine.run(std.time.ns_per_s));
    try testing.expectEqual(2, rig.finishes.items.len);
    try testing.expectEqual(Catena.marked(&.{ 23, 21 }), rig.finishes.getLast().qualitative);

    try rig.machine.closeDoor(4);
    try testing.expectEqual(.at_rest, try rig.machine.run(std.time.ns_per_s));
    try testing.expectEqual(3, rig.finishes.items.len);
    try testing.expectEqual(1, rig.machine.drives.at(4).tape.?.position);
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

const character = @import("word/character.zig");
const card_module = @import("media/card.zig");
const Card = card_module.Card;
const CodeMatrix = @import("units/translation.zig").CodeMatrix;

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
    try testing.expectEqual(output_origin + expected.len, rig.machine.registers[try element.Kind.trad.number(0)][1]);
}

fn textWords(comptime text: []const u8) [std.math.divCeil(usize, std.unicode.utf8CountCodepoints(text) catch unreachable, 4) catch unreachable]Catena {
    var words: [std.math.divCeil(usize, std.unicode.utf8CountCodepoints(text) catch unreachable, 4) catch unreachable]Catena = undefined;
    var graphics = (std.unicode.Utf8View.initComptime(text)).iterator();
    for (&words) |*word| {
        var codes: [4]character.Code = @splat(character.space);
        for (&codes) |*code| code.* = character.codeOf(graphics.nextCodepoint() orelse break).?;
        word.* = character.pack(codes);
    }
    return words;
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
    try testing.expectEqual(output_origin + 6, rig.machine.registers[try element.Kind.trad.number(0)][1]);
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

const Printer = @import("units/printer.zig").Printer;

fn printerOf(rig: *Rig) !*Printer {
    return &rig.machine.unitOf(try element.Kind.impr.number(0)).?.impr;
}

fn expectPaper(rig: *Rig, expected: []const u8) !void {
    var text: std.Io.Writer.Allocating = .init(testing.allocator);
    defer text.deinit();
    try (try printerOf(rig)).paper.writeText(&text.writer);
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
    rig.machine.observer = .{ .context = &rig, .notify = Rig.record };
    try rig.machine.start(10);
    try testing.expectEqual(.at_rest, try rig.machine.run(10 * std.time.ns_per_s));

    const finishes = rig.finishes.items;
    var line: usize = 0;
    for (cases, 1..) |case, index| {
        const skip, const turns = case;
        try testing.expectEqual(turns * 200 * std.time.ns_per_ms, finishes[index].time - finishes[index - 1].time);
        line += try std.fmt.parseInt(usize, skip, 10);
        try testing.expectEqual(line, (try printerOf(&rig)).paper.impressions.items[index].line);
    }
    // Every line is read from core whole [cours p.133].
    try testing.expectEqual(3030, rig.machine.registers[try element.Kind.impr.number(0)][0]);
}

test "the control hole is marked once a sheet [cours p.133, p.135]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    try rig.load(".origin 10\nIMPR\n\n IMP\n IMP     65\n IMP      1\nSTOP");
    rig.machine.observer = .{ .context = &rig, .notify = Rig.record };
    try rig.machine.start(10);
    try testing.expectEqual(.at_rest, try rig.machine.run(10 * std.time.ns_per_s));
    const hole: Catena = .marked(&.{ 23, 1 });
    for ([_]Catena{ hole, .blank, hole }, rig.finishes.items) |expected, finish| try testing.expectEqual(expected, finish.qualitative);
}

test "a printer that called the operator holds the next line back [cours p.135]" {
    var rig: Rig = try .init();
    defer rig.deinit();
    try rig.machine.load(3000, &textWords("SUITE"));
    try rig.load(".origin 10\nIMPR\n\n DMF\n SDF      1\n   G0  3000\n IMP\nSTOP");
    rig.machine.observer = .{ .context = &rig, .notify = Rig.record };
    try rig.machine.start(10);
    try testing.expectEqual(.at_rest, try rig.machine.run(std.time.ns_per_s));
    try testing.expectEqual(2, rig.finishes.items.len);
    try expectPaper(&rig, "");
    try testing.expectEqual(.green, (try printerOf(&rig)).lamp);

    try rig.machine.pressStart(try element.Kind.impr.number(0));
    try testing.expectEqual(.at_rest, try rig.machine.run(2 * std.time.ns_per_s));
    try expectPaper(&rig, "SUITE\n");
}
