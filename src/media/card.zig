//! A punched card and its image in core: 48 words, 12 for each group of 24
//! columns, one word a row from the 9s to the 12s [cours p.88-89].

const std = @import("std");
const Catena = @import("../word/catena.zig").Catena;
const character = @import("../word/character.zig");
const Column = character.Column;
const Row = character.Row;

pub const columns = 80;
pub const group_columns = 24;
pub const group_rows = 12;
pub const image_words = 48;

/// What the transcoder's transposition matrix holds: 24 columns as 12 words.
pub const Group = struct {
    columns: [group_columns]Column = @splat(.empty),

    /// Column 1 is taken as the leftmost position (`card-image`).
    pub fn row(self: *const Group, index: usize) Catena {
        var bits: u24 = 0;
        for (self.columns) |column| bits = bits << 1 | @intFromBool(column.contains(rowAt(index)));
        return .fromInt(bits);
    }

    pub fn setRow(self: *Group, index: usize, word: Catena) void {
        for (&self.columns, 0..) |*column, place| {
            column.setPresent(rowAt(index), word.toInt() >> @intCast(group_columns - 1 - place) & 1 == 1);
        }
    }

    fn rowAt(index: usize) Row {
        return @fromBackingInt(@intCast(index));
    }
};

pub const Card = struct {
    columns: [columns]Column = @splat(.empty),

    /// A card punched with a text, from its first column.
    pub fn punch(text: []const u8) error{UnknownCharacter}!Card {
        var card: Card = .{};
        var graphics = (std.unicode.Utf8View.init(text) catch return error.UnknownCharacter).iterator();
        var place: usize = 0;
        while (graphics.nextCodepoint()) |graphic| : (place += 1) {
            if (place == columns) return error.UnknownCharacter;
            card.columns[place] = character.columnOf(character.codeOf(graphic) orelse return error.UnknownCharacter).?;
        }
        return card;
    }

    /// The holes of both cards.
    pub fn with(self: Card, other: Card) Card {
        var both = self;
        for (&both.columns, other.columns) |*column, more| column.setUnion(more);
        return both;
    }

    /// Text in which a column that is no character stands between braces, by its rows:
    /// `{3.}` is a 3 with an 11 over it. Rows 11 and 12 are written as in code B
    /// [cours p.103] (`card-file`).
    pub fn parse(text: []const u8) error{BadCard}!Card {
        var card: Card = .{};
        var graphics = (std.unicode.Utf8View.init(text) catch return error.BadCard).iterator();
        var place: usize = 0;
        while (graphics.nextCodepoint()) |graphic| : (place += 1) {
            if (place == columns) return error.BadCard;
            const column = &card.columns[place];
            if (graphic != '{') {
                column.* = character.columnOf(character.codeTyped(graphic) orelse return error.BadCard).?;
                continue;
            }
            while (true) {
                const row = graphics.nextCodepoint() orelse return error.BadCard;
                if (row == '}') break;
                column.insert(rowNamed(row) orelse return error.BadCard);
            }
        }
        return card;
    }

    pub fn format(self: *const Card, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        var width: usize = columns;
        while (width > 0 and self.columns[width - 1].count() == 0) width -= 1;
        for (self.columns[0..width]) |column| {
            if (character.codeOfColumn(column)) |code| {
                try writer.print("{u}", .{character.graphicOf(code).?});
                continue;
            }
            try writer.writeByte('{');
            for (row_names, 0..) |name, index| {
                if (column.contains(@fromBackingInt(@intCast(index)))) try writer.writeByte(name);
            }
            try writer.writeByte('}');
        }
    }

    const row_names = "9876543210.*";

    fn rowNamed(graphic: u21) ?Row {
        const name = std.math.cast(u8, graphic) orelse return null;
        return @fromBackingInt(@intCast(std.mem.findScalar(u8, row_names, name) orelse return null));
    }

    pub fn toImage(self: *const Card) [image_words]Catena {
        var image: [image_words]Catena = undefined;
        for (0..image_words / group_rows) |index| {
            var group: Group = .{};
            const first = index * group_columns;
            const present = @min(columns - first, group_columns);
            @memcpy(group.columns[0..present], self.columns[first..][0..present]);
            for (0..group_rows) |row| image[index * group_rows + row] = group.row(row);
        }
        return image;
    }

    pub fn fromImage(image: *const [image_words]Catena) Card {
        var card: Card = .{};
        for (0..image_words / group_rows) |index| {
            var group: Group = .{};
            for (0..group_rows) |row| group.setRow(row, image[index * group_rows + row]);
            const first = index * group_columns;
            const present = @min(columns - first, group_columns);
            @memcpy(card.columns[first..][0..present], group.columns[0..present]);
        }
        return card;
    }
};

/// Cards in a magazine or a stacker.
pub const Deck = struct {
    cards: std.ArrayList(Card) = .empty,
    /// The next one to leave the magazine.
    position: usize = 0,

    /// One card a line.
    pub fn fromText(gpa: std.mem.Allocator, text: []const u8, line_number: *usize) (std.mem.Allocator.Error || error{BadCard})!Deck {
        var deck: Deck = .{};
        errdefer deck.deinit(gpa);
        line_number.* = 0;
        var lines = std.mem.splitScalar(u8, std.mem.cutSuffix(u8, text, "\n") orelse text, '\n');
        if (text.len > 0) while (lines.next()) |line| {
            line_number.* += 1;
            try deck.cards.append(gpa, try .parse(std.mem.trimEnd(u8, line, " \r")));
        };
        return deck;
    }

    pub fn deinit(self: *Deck, gpa: std.mem.Allocator) void {
        self.cards.deinit(gpa);
        self.* = undefined;
    }

    pub fn next(self: *Deck) ?Card {
        if (self.remaining() == 0) return null;
        defer self.position += 1;
        return self.cards.items[self.position];
    }

    pub fn remaining(self: *const Deck) usize {
        return self.cards.items.len - self.position;
    }

    pub fn writeText(self: *const Deck, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        for (self.cards.items) |*card| try writer.print("{f}\n", .{card});
    }
};

test "a deck as text" {
    const gpa = std.testing.allocator;
    const text = "DUPONT  12{9.}\n\n{9876543210.*}A\n";
    var line: usize = undefined;
    var deck: Deck = try .fromText(gpa, text, &line);
    defer deck.deinit(gpa);
    try std.testing.expectEqual(3, deck.remaining());
    var written: std.Io.Writer.Allocating = .init(gpa);
    defer written.deinit();
    try deck.writeText(&written.writer);
    // 9 and 11 together are an S.
    try std.testing.expectEqualStrings("DUPONT  12S\n\n{9876543210.*}A\n", written.written());
    try std.testing.expectError(error.BadCard, Deck.fromText(gpa, "A\n{3\n", &line));
    try std.testing.expectEqual(2, line);
}

test "a card's image, where the course puts each row [cours p.89]" {
    // 9 in column 1, A (7 and 11) in column 25, 1 in column 80.
    var text: [columns]u8 = @splat(' ');
    text[0] = '9';
    text[24] = 'A';
    text[79] = '1';
    const card: Card = try .punch(&text);
    const image = card.toImage();
    try std.testing.expect(image[0].has(24));
    try std.testing.expect(image[12 + 2].has(24));
    try std.testing.expect(image[12 + 10].has(24));
    try std.testing.expect(image[36 + 8].has(24 - 7));
    var punched: usize = 0;
    for (image) |word| punched += @popCount(word.toInt());
    try std.testing.expectEqual(4, punched);
    try std.testing.expectEqual(card, Card.fromImage(&image));
}
