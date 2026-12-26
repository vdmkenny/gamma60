//! What a printer has printed: continuous paper in sheets, line by line.

const std = @import("std");
const character = @import("../word/character.zig");

/// The print positions of the drum [cours p.130, manual_1961 p.45].
pub const line_length = 120;

/// Lines on a sheet. Paper came in lengths of half an inch, or three lines
/// [cours p.133]; the eleven inches are our choice (`sheet-length`).
pub const sheet_lines = 66;

pub const Line = [line_length]character.Code;

pub const Paper = struct {
    /// In the order of printing. Two on the same line lie over each other.
    impressions: std.ArrayList(Impression) = .empty,
    /// The line now under the hammers. Paper is loaded at the first of a sheet.
    line: usize = 0,

    pub const Impression = struct {
        line: usize,
        characters: Line,

        /// Columns up to the last character that is not a space.
        pub fn width(self: *const Impression) usize {
            const last = std.mem.findLastNone(character.Code, &self.characters, &.{character.space}) orelse return 0;
            return last + 1;
        }

        pub fn format(self: *const Impression, writer: *std.Io.Writer) std.Io.Writer.Error!void {
            for (self.characters[0..self.width()]) |code| {
                try writer.print("{u}", .{character.graphicOf(code) orelse ' '});
            }
        }
    };

    pub fn deinit(self: *Paper, gpa: std.mem.Allocator) void {
        self.impressions.deinit(gpa);
        self.* = undefined;
    }

    pub fn print(self: *Paper, gpa: std.mem.Allocator, characters: Line) std.mem.Allocator.Error!void {
        try self.impressions.append(gpa, .{ .line = self.line, .characters = characters });
    }

    /// The control hole, one on each sheet, is under its brush [cours p.133].
    pub fn atControlHole(self: *const Paper) bool {
        return self.line % sheet_lines == 0;
    }

    /// As plain text. A line printed over another follows a carriage return.
    pub fn writeText(self: *const Paper, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        var line: usize = 0;
        for (self.impressions.items, 0..) |*impression, index| {
            if (index > 0 and impression.line == line) try writer.writeByte('\r');
            try writer.splatByteAll('\n', impression.line - line);
            line = impression.line;
            try writer.print("{f}", .{impression});
        }
        if (self.impressions.items.len > 0) try writer.writeByte('\n');
    }
};

test "paper as text" {
    const gpa = std.testing.allocator;
    var paper: Paper = .{};
    defer paper.deinit(gpa);
    var line: Line = @splat(character.space);
    line[2] = character.codeOf('A').?;
    try paper.print(gpa, line);
    paper.line += 2;
    try paper.print(gpa, line);
    line[2] = character.codeOf('-').?;
    try paper.print(gpa, line);
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try paper.writeText(&text.writer);
    try std.testing.expectEqualStrings("  A\n\n  A\r  -\n", text.written());
}
