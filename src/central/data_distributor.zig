//! Data Distributor: gives the core store to one requester per cycle, in a fixed
//! order of priority [cours p.4-6, manual_1961 p.23-24, davous p.4-5].

const std = @import("std");
const catena = @import("../word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const CoreStore = @import("core_store.zig").CoreStore;
const element = @import("element.zig");

/// Current-address registers (RAC). They sit in the central unit, and the
/// distributor steps them as it serves each transfer [davous p.5, p.16]
/// (`register-lines`).
pub const RegisterMatrix = [element.max_elements][4]Address;

/// Cycles from the grant to the arrival of the word, read off the timetable of
/// a comparison: requested in cycle 2, received in cycle 5 [cours p.76].
pub const read_cycles = 3;
/// Cycles from the grant to the end of a write, which gives the printed times of
/// EFL and TRR [cours p.78].
pub const write_cycles = 1;

/// Place in the order of priority, 0 first.
pub const Rank = u4;
pub const lowest_rank = std.math.maxInt(Rank);

/// Which of an element's own transfers a delivery answers.
pub const Stream = u3;

pub const Request = struct {
    element: element.Number,
    rank: Rank,
    target: Target,
    operation: Operation,

    pub const Operation = union(enum) { read, write: Catena };

    pub const Target = union(enum) {
        /// The Program Distributor working for `element`, with its own address.
        program: Address,
        /// The element itself, through one of its registers.
        register: struct { index: u2, step: i8, stream: Stream },
    };

    /// An element's data comes before instructions fetched for an element of the
    /// same rank, and after those fetched for a more urgent one [cours p.6].
    fn urgency(self: Request) u8 {
        return @as(u8, self.rank) * 2 + @intFromBool(self.target == .program);
    }
};

pub const Transfer = struct {
    request: Request,
    /// The word read, or the word written.
    word: Catena,

    pub fn cycles(self: Transfer) u64 {
        return switch (self.request.operation) {
            .read => read_cycles,
            .write => write_cycles,
        };
    }
};

pub const DataDistributor = struct {
    waiting: std.PriorityQueue(Waiting, void, first) = .empty,
    next_sequence: u64 = 0,

    const Waiting = struct { request: Request, sequence: u64 };

    pub fn deinit(self: *DataDistributor, gpa: std.mem.Allocator) void {
        self.waiting.deinit(gpa);
    }

    pub fn submit(self: *DataDistributor, gpa: std.mem.Allocator, request: Request) !void {
        try self.waiting.push(gpa, .{ .request = request, .sequence = self.next_sequence });
        self.next_sequence += 1;
    }

    pub fn isIdle(self: *const DataDistributor) bool {
        return self.waiting.items.len == 0;
    }

    /// Performs the most urgent waiting transfer.
    pub fn grant(self: *DataDistributor, core: *CoreStore, registers: *RegisterMatrix) CoreStore.Error!?Transfer {
        const request = (self.waiting.pop() orelse return null).request;
        const address = switch (request.target) {
            .program => |address| address,
            .register => |target| step(&registers[request.element][target.index], target.step),
        };
        const word = switch (request.operation) {
            .read => try core.read(address),
            .write => |word| blk: {
                try core.write(address, word);
                break :blk word;
            },
        };
        return .{ .request = request, .word = word };
    }

    /// Advances a register and returns the address it held.
    fn step(register: *Address, amount: i8) Address {
        defer register.* +%= @bitCast(@as(i15, amount));
        return register.*;
    }

    fn first(_: void, a: Waiting, b: Waiting) std.math.Order {
        return std.math.order(a.request.urgency(), b.request.urgency())
            .differ() orelse std.math.order(a.sequence, b.sequence);
    }
};

test "one transfer at a time, most urgent first" {
    const gpa = std.testing.allocator;
    var core: CoreStore = try .init(gpa, 1);
    defer core.deinit(gpa);
    var registers: RegisterMatrix = @splat(@splat(0));
    registers[102][0] = 50;
    var distributor: DataDistributor = .{};
    defer distributor.deinit(gpa);

    const own: Request.Target = .{ .register = .{ .index = 0, .step = 1, .stream = 0 } };
    try distributor.submit(gpa, .{ .element = 1, .rank = 2, .target = own, .operation = .read });
    try distributor.submit(gpa, .{ .element = 1, .rank = 2, .target = .{ .program = 9 }, .operation = .read });
    try distributor.submit(gpa, .{ .element = 10, .rank = 0, .target = .{ .program = 9 }, .operation = .read });
    try distributor.submit(gpa, .{ .element = 102, .rank = 1, .target = own, .operation = .{ .write = .ones } });

    const expected = [_]struct { element.Number, std.meta.Tag(Request.Target) }{
        .{ 10, .program }, .{ 102, .register }, .{ 1, .register }, .{ 1, .program },
    };
    for (expected) |entry| {
        const transfer = (try distributor.grant(&core, &registers)).?;
        try std.testing.expectEqual(entry[0], transfer.request.element);
        try std.testing.expectEqual(entry[1], std.meta.activeTag(transfer.request.target));
    }
    try std.testing.expect(distributor.isIdle());
    try std.testing.expectEqual(51, registers[102][0]);
    try std.testing.expectEqual(Catena.ones, try core.read(50));
}
