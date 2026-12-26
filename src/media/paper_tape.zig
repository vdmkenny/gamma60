//! Paper tape of the desk, as the characters its typewriter would print
//! (`desk-codes`).

const std = @import("std");
const character = @import("../word/character.zig");

/// A character, or null for the end of a line.
pub const Frame = ?character.Code;

pub const PaperTape = struct {
    frames: std.ArrayList(Frame) = .empty,
    /// The next frame to be read.
    position: usize = 0,

    pub const TextError = error{UnknownCharacter} || std.mem.Allocator.Error;

    pub fn fromText(gpa: std.mem.Allocator, text: []const u8) TextError!PaperTape {
        var tape: PaperTape = .{};
        errdefer tape.deinit(gpa);
        var graphics = (std.unicode.Utf8View.init(text) catch return error.UnknownCharacter).iterator();
        while (graphics.nextCodepoint()) |graphic| switch (graphic) {
            '\r' => {},
            '\n' => try tape.frames.append(gpa, null),
            else => try tape.frames.append(gpa, character.codeTyped(graphic) orelse return error.UnknownCharacter),
        };
        return tape;
    }

    pub fn deinit(self: *PaperTape, gpa: std.mem.Allocator) void {
        self.frames.deinit(gpa);
        self.* = undefined;
    }

    pub fn punchLine(self: *PaperTape, gpa: std.mem.Allocator, line: []const character.Code) std.mem.Allocator.Error!void {
        try self.frames.ensureUnusedCapacity(gpa, line.len + 1);
        for (line) |code| self.frames.appendAssumeCapacity(code);
        self.frames.appendAssumeCapacity(null);
    }

    pub fn isAtEnd(self: *const PaperTape) bool {
        return self.position == self.frames.items.len;
    }

    /// Reads one frame and moves the tape on.
    pub fn next(self: *PaperTape) ?Frame {
        if (self.isAtEnd()) return null;
        defer self.position += 1;
        return self.frames.items[self.position];
    }

    pub fn writeText(self: *const PaperTape, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        for (self.frames.items) |frame| {
            const code = frame orelse {
                try writer.writeByte('\n');
                continue;
            };
            try writer.print("{u}", .{character.graphicOf(code) orelse ' '});
        }
    }
};

test "text to tape and back" {
    const gpa = std.testing.allocator;
    var tape: PaperTape = try .fromText(gpa, "Vis M6\n12\n");
    defer tape.deinit(gpa);
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try tape.writeText(&text.writer);
    try std.testing.expectEqualStrings("VIS M6\n12\n", text.written());
    try std.testing.expectError(error.UnknownCharacter, PaperTape.fromText(gpa, "?"));
}
