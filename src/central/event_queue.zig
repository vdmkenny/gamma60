//! Pending events in the order the machine must handle them.

const std = @import("std");
const Time = @import("timing.zig").Time;

/// Order of events at the same instant. Everything that can raise a request
/// comes before the arbitration that chooses between requests.
pub const Phase = enum { elapsed, delivery, arbitration };

pub fn EventQueue(comptime Payload: type) type {
    return struct {
        const Self = @This();

        pub const Event = struct { time: Time, phase: Phase, sequence: u64, payload: Payload };

        heap: std.PriorityQueue(Event, void, earlier) = .empty,
        next_sequence: u64 = 0,

        pub fn deinit(self: *Self, gpa: std.mem.Allocator) void {
            self.heap.deinit(gpa);
        }

        pub fn schedule(self: *Self, gpa: std.mem.Allocator, time: Time, phase: Phase, payload: Payload) !void {
            try self.heap.push(gpa, .{
                .time = time,
                .phase = phase,
                .sequence = self.next_sequence,
                .payload = payload,
            });
            self.next_sequence += 1;
        }

        pub fn peekTime(self: *Self) ?Time {
            return if (self.heap.peek()) |event| event.time else null;
        }

        pub fn next(self: *Self) ?Event {
            return self.heap.pop();
        }

        fn earlier(_: void, a: Event, b: Event) std.math.Order {
            return std.math.order(a.time, b.time)
                .differ() orelse std.math.order(@backingInt(a.phase), @backingInt(b.phase))
                .differ() orelse std.math.order(a.sequence, b.sequence);
        }
    };
}

test "same-instant events follow phase, then order of arrival" {
    const gpa = std.testing.allocator;
    var queue: EventQueue(u8) = .{};
    defer queue.deinit(gpa);
    try queue.schedule(gpa, 5, .arbitration, 'd');
    try queue.schedule(gpa, 5, .delivery, 'b');
    try queue.schedule(gpa, 5, .delivery, 'c');
    try queue.schedule(gpa, 1, .arbitration, 'a');
    for ("abcd") |expected| try std.testing.expectEqual(expected, queue.next().?.payload);
    try std.testing.expectEqual(null, queue.next());
}
