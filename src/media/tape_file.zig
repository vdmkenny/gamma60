//! Tapes as files in the SIMH "tap" format: each record stands between two copies
//! of its length in bytes, and special lengths stand for a mark, an erased stretch
//! and the end [simh_magtape].
//!
//! A word takes three bytes, its leftmost first (`tape-file`).

const std = @import("std");
const catena = @import("../word/catena.zig");
const Catena = catena.Catena;
const tape_module = @import("tape.zig");
const Tape = tape_module.Tape;

const Marker = enum(u32) {
    tape_mark = 0,
    erase_gap = 0xFFFF_FFFE,
    end_of_medium = 0xFFFF_FFFF,
    _,
};

/// Set in the length of a record that was read with errors.
const error_flag: u32 = 0x8000_0000;
const word_bytes = 3;

pub const ReadError = error{ NotATape, UnsuitableBlock, OutOfMemory };

pub fn read(gpa: std.mem.Allocator, file: []const u8) ReadError!Tape {
    var tape: Tape = .{ .gpa = gpa };
    errdefer tape.deinit();
    const buffer = try gpa.alloc(Catena, tape_module.max_block);
    defer gpa.free(buffer);

    var reader: std.Io.Reader = .fixed(file);
    while (reader.takeInt(u32, .little)) |value| {
        switch (@as(Marker, @fromBackingInt(value))) {
            .tape_mark => try tape.append(.mark),
            .erase_gap => try tape.append(.erased),
            .end_of_medium => break,
            _ => try tape.append(.{ .block = .{
                .words = try readWords(&reader, value & ~error_flag, buffer),
                .damaged = value & error_flag != 0,
            } }),
        }
    } else |err| switch (err) {
        error.EndOfStream => if (reader.bufferedLen() != 0) return error.NotATape,
        error.ReadFailed => unreachable,
    }
    return tape;
}

fn readWords(reader: *std.Io.Reader, length: u32, buffer: []Catena) ReadError![]const Catena {
    const count = length / word_bytes;
    if (length % word_bytes != 0 or count < tape_module.min_block or count > tape_module.max_block) return error.UnsuitableBlock;
    for (buffer[0..count]) |*word| word.* = .fromInt(reader.takeInt(u24, .big) catch return error.NotATape);
    if (length % 2 == 1) _ = reader.takeByte() catch return error.NotATape;
    const trailer = reader.takeInt(u32, .little) catch return error.NotATape;
    if (trailer & ~error_flag != length) return error.NotATape;
    return buffer[0..count];
}

pub fn write(tape: *const Tape, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    for (tape.items.items) |item| switch (item) {
        .mark => try writeMarker(writer, .tape_mark),
        .erased => try writeMarker(writer, .erase_gap),
        .block => |block| {
            const length: u32 = @intCast(block.words.len * word_bytes);
            const bracket = length | if (block.damaged) error_flag else 0;
            try writer.writeInt(u32, bracket, .little);
            for (block.words) |word| try writer.writeInt(u24, word.toInt(), .big);
            if (length % 2 == 1) try writer.writeByte(0);
            try writer.writeInt(u32, bracket, .little);
        },
    };
    try writeMarker(writer, .end_of_medium);
}

fn writeMarker(writer: *std.Io.Writer, marker: Marker) std.Io.Writer.Error!void {
    try writer.writeInt(u32, @backingInt(marker), .little);
}

test "a tape survives being written and read" {
    const gpa = std.testing.allocator;
    var tape: Tape = .{ .gpa = gpa };
    defer tape.deinit();
    var words: [17]Catena = undefined;
    for (&words, 0..) |*word, index| word.* = .fromInt(@intCast(0xABCD00 + index));
    try tape.append(.{ .block = .{ .words = &words } });
    try tape.append(.mark);
    try tape.append(.erased);
    try tape.append(.{ .block = .{ .words = words[0..16], .damaged = true } });

    var file: std.Io.Writer.Allocating = .init(gpa);
    defer file.deinit();
    try write(&tape, &file.writer);
    var copy = try read(gpa, file.written());
    defer copy.deinit();
    try std.testing.expectEqual(tape.items.items.len, copy.items.items.len);
    for (tape.items.items, copy.items.items) |expected, actual| try std.testing.expectEqualDeep(expected, actual);
}

test "files that are not Gamma 60 tapes are refused" {
    const gpa = std.testing.allocator;
    try std.testing.expectError(error.NotATape, read(gpa, "abc"));
    try std.testing.expectError(error.UnsuitableBlock, read(gpa, &.{ 80, 0, 0, 0 }));
    try std.testing.expectError(error.NotATape, read(gpa, &.{ 48, 0, 0, 0, 1, 2 }));
}
