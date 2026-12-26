//! Paper tape as rows of holes, for the tape reader, the tape punch and the
//! transcoder. A file of it has one byte for each row (`paper-tape-rows`).

const std = @import("std");

/// Channel 1 is the lowest bit. On tape of 8 channels, channel 8 makes the number
/// of holes odd [manual_1961 p.45, patent_1959_transcoder p.4].
pub const Row = u8;

pub fn withParity(holes: u7) Row {
    const parity: Row = ~@popCount(holes) & 1;
    return parity << 7 | holes;
}

pub fn isOdd(row: Row) bool {
    return @popCount(row) % 2 == 1;
}

pub const PunchedTape = struct {
    rows: std.ArrayList(Row) = .empty,
    /// The next row to be read.
    position: usize = 0,

    pub fn fromBytes(gpa: std.mem.Allocator, bytes: []const u8) std.mem.Allocator.Error!PunchedTape {
        var tape: PunchedTape = .{};
        try tape.rows.appendSlice(gpa, bytes);
        return tape;
    }

    pub fn deinit(self: *PunchedTape, gpa: std.mem.Allocator) void {
        self.rows.deinit(gpa);
        self.* = undefined;
    }

    pub fn next(self: *PunchedTape) ?Row {
        if (self.position == self.rows.items.len) return null;
        defer self.position += 1;
        return self.rows.items[self.position];
    }
};

test "channel 8 makes the holes odd in number" {
    for (0..128) |holes| try std.testing.expect(isOdd(withParity(@intCast(holes))));
    try std.testing.expectEqual(0x80, withParity(0));
    try std.testing.expectEqual(0x01, withParity(1));
}
