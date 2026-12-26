//! What the desk's typewriter has typed, for the operator and for the machine. It
//! forms the log of the machine's work [manual_1961 p.47].

const std = @import("std");
const character = @import("../word/character.zig");

/// Characters on a line (`typewriter-line`).
pub const line_length = 72;

pub const Author = enum { operator, machine };

/// A line not yet finished.
pub const Line = struct {
    buffer: [line_length]character.Code = undefined,
    len: usize = 0,

    pub fn characters(self: *const Line) []const character.Code {
        return self.buffer[0..self.len];
    }

    pub fn append(self: *Line, code: character.Code) void {
        self.buffer[self.len] = code;
        self.len += 1;
    }

    pub fn format(self: *const Line, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        for (self.characters()) |code| try writer.print("{u}", .{character.graphicOf(code) orelse ' '});
    }
};

pub const Typescript = struct {
    lines: std.ArrayList(Entry) = .empty,

    pub const Entry = struct { author: Author, line: Line };

    pub fn deinit(self: *Typescript, gpa: std.mem.Allocator) void {
        self.lines.deinit(gpa);
        self.* = undefined;
    }

    pub fn append(self: *Typescript, gpa: std.mem.Allocator, entry: Entry) std.mem.Allocator.Error!void {
        try self.lines.append(gpa, entry);
    }

    pub fn writeText(self: *const Typescript, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        for (self.lines.items) |*entry| {
            var text: [4 * line_length]u8 = undefined;
            const written = std.fmt.bufPrint(&text, "{f}", .{entry.line}) catch unreachable;
            try writer.print("{s}\n", .{std.mem.trimEnd(u8, written, " ")});
        }
    }
};
