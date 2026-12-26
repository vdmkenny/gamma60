//! A reel of magnetic tape: blocks of 16 to 4,095 words, mark blocks and erased
//! stretches, and where the heads are [cours p.136-139, manual_1961 p.13].

const std = @import("std");
const Catena = @import("../word/catena.zig").Catena;
const Time = @import("../central/timing.zig").Time;

pub const min_block = 16;
pub const max_block = 4095;

pub const Direction = enum { forward, backward };

/// Lengths of tape are given as the time they take at the normal speed of 1.9 m/s.
///
/// Time for one word [manual_1961 p.13, davous p.23] (`tape-density`).
pub const word_time: Time = 190 * std.time.ns_per_us;
/// Two pilot words and a length word at each end of a block [cours p.137,
/// davous p.22].
pub const lead_words = 3;
/// The space between blocks, 2 cm [cours p.137, manual_1961 p.13].
pub const gap_time = travelTime(20);
/// What one erasing directive clears, "about a dozen centimetres" [cours p.147].
pub const erased_time = travelTime(120);
/// The shorter of the two standard reels [cours p.138, manual_1961 p.13].
pub const reel_time = travelTime(730_000);
/// The end is announced with about 5 m to go [cours p.139].
pub const end_warning_time = travelTime(5_000);

fn travelTime(millimetres: Time) Time {
    return millimetres * std.time.ns_per_s / 1900;
}

pub const Block = struct {
    words: []const Catena,
    /// Its check digits do not agree.
    damaged: bool = false,
};

pub const Item = union(enum) {
    block: Block,
    /// 16 words of zeros on all tracks, without length words [cours p.138].
    mark,
    erased,

    /// From the first pilot word to the last.
    pub fn duration(self: Item) Time {
        return switch (self) {
            .block => |block| (block.words.len + 2 * lead_words) * word_time,
            .mark => (min_block + 2 * (lead_words - 1)) * word_time,
            .erased => erased_time,
        };
    }

    /// With the space before it.
    fn extent(self: Item) Time {
        return self.duration() + if (self == .erased) 0 else gap_time;
    }
};

pub const Tape = struct {
    gpa: std.mem.Allocator,
    items: std.ArrayList(Item) = .empty,
    /// Items between the start of the tape and the heads.
    position: usize = 0,
    /// Tape between its start and the heads.
    travelled: Time = 0,
    changed: bool = false,

    pub fn deinit(self: *Tape) void {
        self.truncate(0);
        self.items.deinit(self.gpa);
        self.* = undefined;
    }

    /// The next item under the heads, null past the last one.
    pub fn next(self: *const Tape, direction: Direction) ?Item {
        return switch (direction) {
            .forward => if (self.position < self.items.items.len) self.items.items[self.position] else null,
            .backward => if (self.position > 0) self.items.items[self.position - 1] else null,
        };
    }

    /// Moves the heads over the next item.
    pub fn pass(self: *Tape, direction: Direction) void {
        const extent = self.next(direction).?.extent();
        switch (direction) {
            .forward => {
                self.position += 1;
                self.travelled += extent;
            },
            .backward => {
                self.position -= 1;
                self.travelled -= extent;
            },
        }
    }

    /// Tape left before the end is announced, or before its start.
    pub fn remaining(self: *const Tape, direction: Direction) Time {
        return switch (direction) {
            .forward => (reel_time - end_warning_time) -| self.travelled,
            .backward => self.travelled,
        };
    }

    pub fn rewind(self: *Tape) void {
        self.position = 0;
        self.travelled = 0;
    }

    /// Records an item at the heads. What followed is lost, since a tape cannot be
    /// updated in part [cours p.142]. The words are copied.
    pub fn record(self: *Tape, item: Item) std.mem.Allocator.Error!void {
        self.truncate(self.position);
        try self.append(item);
        self.pass(.forward);
        self.changed = true;
    }

    /// Adds an item after the last without moving the heads.
    pub fn append(self: *Tape, item: Item) std.mem.Allocator.Error!void {
        try self.items.ensureUnusedCapacity(self.gpa, 1);
        self.items.appendAssumeCapacity(switch (item) {
            .block => |block| .{ .block = .{
                .words = try self.gpa.dupe(Catena, block.words),
                .damaged = block.damaged,
            } },
            .mark, .erased => item,
        });
    }

    fn truncate(self: *Tape, length: usize) void {
        for (self.items.items[length..]) |item| switch (item) {
            .block => |block| self.gpa.free(block.words),
            .mark, .erased => {},
        };
        self.items.shrinkRetainingCapacity(length);
    }
};

test "the geometry gives Bull's average of 230 us a word for blocks of 250 [manual_1961 p.13]" {
    const words: [250]Catena = @splat(.blank);
    const item: Item = .{ .block = .{ .words = &words } };
    const average = item.extent() / words.len / std.time.ns_per_us;
    try std.testing.expect(average >= 230 and average <= 240);
}

test "a reel runs through in Bull's 6 min 20 s [cours p.139, manual_1961 p.13]" {
    const seconds = reel_time / std.time.ns_per_s;
    try std.testing.expect(seconds >= 380 and seconds <= 385);
}

test "recording in the middle loses what followed" {
    var tape: Tape = .{ .gpa = std.testing.allocator };
    defer tape.deinit();
    try tape.record(.{ .block = .{ .words = &@as([20]Catena, @splat(.ones)) } });
    try tape.record(.mark);
    try tape.record(.erased);
    tape.pass(.backward);
    tape.pass(.backward);
    try tape.record(.mark);
    try std.testing.expectEqual(2, tape.items.items.len);
    try std.testing.expectEqual(null, tape.next(.forward));
    while (tape.next(.backward) != null) tape.pass(.backward);
    try std.testing.expectEqual(0, tape.travelled);
}
