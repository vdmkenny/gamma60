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
