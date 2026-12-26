//! A machine that records what it does, for the tests that run a whole machine.

const std = @import("std");
const testing = std.testing;
const Catena = @import("../word/catena.zig").Catena;
const Address = @import("../word/catena.zig").Address;
const assembler = @import("../code_b/assembler.zig");
const element = @import("../central/element.zig");
const machine_module = @import("../machine.zig");
const Machine = machine_module.Machine;
const ProgramDistributor = @import("../central/program_distributor.zig").ProgramDistributor;
const timing = @import("../central/timing.zig");
const character = @import("../word/character.zig");
const punched_tape = @import("../media/punched_tape.zig");
const Row = punched_tape.Row;

pub const arithmetic = 1;

pub const comparator = 2;

/// A machine that records what its Program Distributor and elements do.
pub const Rig = struct {
    machine: Machine,
    steps: std.ArrayList(Step) = .empty,
    finishes: std.ArrayList(Finish) = .empty,
    /// Words that each element has exchanged with core so far.
    words_moved: [element.max_elements]u64 = @splat(0),

    /// Two words whose changes are recorded after each instruction.
    image: ?struct { address: Address, states: *std.ArrayList([2]Catena) } = null,

    const Step = struct { address: Address, after: ProgramDistributor };
    const Finish = struct { time: timing.Time, number: element.Number, qualitative: Catena, words_moved: u64 };

    pub fn init() !Rig {
        return .{ .machine = try .init(testing.allocator, .{}) };
    }

    pub fn deinit(self: *Rig) void {
        self.steps.deinit(testing.allocator);
        self.finishes.deinit(testing.allocator);
        self.machine.deinit();
    }

    pub fn load(self: *Rig, source: []const u8) !void {
        var diagnostic: assembler.Diagnostic = .{};
        const program = try assembler.assemble(testing.allocator, source, &diagnostic);
        defer program.deinit(testing.allocator);
        try self.machine.load(program.origin, program.words);
    }

    /// Records from here on, and runs until nothing moves, which may be because a unit
    /// waits for its operator.
    pub fn begin(self: *Rig, origin: Address, limit: timing.Time) !void {
        self.machine.observer = .{ .context = self, .notify = record };
        try self.machine.start(origin);
        try self.settle(limit);
    }

    pub fn settle(self: *Rig, limit: timing.Time) !void {
        try testing.expectEqual(.at_rest, try self.machine.run(limit));
    }

    /// Runs a programme that ends by itself.
    pub fn run(self: *Rig, origin: Address) !void {
        try self.begin(origin, std.time.ns_per_s);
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
                .words_moved = self.words_moved[done.number],
            }),
            .transfer => |transfer| if (transfer.request.target == .register) {
                self.words_moved[transfer.request.element] += 1;
            },
            .started => {},
        }
    }

    fn recordImage(self: *const Rig, address: Address, states: *std.ArrayList([2]Catena)) !void {
        const state: [2]Catena = .{ try self.word(address), try self.word(address + 1) };
        const last = states.getLastOrNull() orelse [2]Catena{ .blank, .blank };
        if (!std.meta.eql(last, state)) try states.append(testing.allocator, state);
    }

    pub fn after(self: *const Rig, address: Address) *const ProgramDistributor {
        for (self.steps.items) |*step| if (step.address == address) return &step.after;
        @panic("this instruction was never carried out");
    }

    /// Words that an element moved from one of its finishes to another, for each core
    /// cycle that passed.
    pub fn coreShare(self: *const Rig, first: usize, last: usize) f64 {
        const words = self.finishes.items[last].words_moved - self.finishes.items[first].words_moved;
        return @as(f64, @floatFromInt(words)) / @as(f64, @floatFromInt(self.cyclesBetween(first, last)));
    }

    pub fn cyclesBetween(self: *const Rig, first: usize, last: usize) u64 {
        const elapsed = self.finishes.items[last].time - self.finishes.items[first].time;
        return elapsed / timing.cycle;
    }

    pub fn word(self: *const Rig, address: Address) !Catena {
        return self.machine.core.read(address);
    }
};

pub fn textWords(comptime text: []const u8) [std.math.divCeil(usize, std.unicode.utf8CountCodepoints(text) catch unreachable, 4) catch unreachable]Catena {
    var words: [std.math.divCeil(usize, std.unicode.utf8CountCodepoints(text) catch unreachable, 4) catch unreachable]Catena = undefined;
    var graphics = (std.unicode.Utf8View.initComptime(text)).iterator();
    for (&words) |*word| {
        var codes: [4]character.Code = @splat(character.space);
        for (&codes) |*code| code.* = character.codeOf(graphics.nextCodepoint() orelse break).?;
        word.* = character.pack(codes);
    }
    return words;
}

pub fn rowsWithParity(comptime holes: []const u7) [holes.len]Row {
    var rows: [holes.len]Row = undefined;
    for (&rows, holes) |*row, code| row.* = punched_tape.withParity(code);
    return rows;
}
