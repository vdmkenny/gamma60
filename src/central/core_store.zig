//! High-speed core store: 1 to 8 blocks of 4,096 words, each word stored with
//! its check digit [cours p.4, manual_1961 p.10, p.26].

const std = @import("std");
const catena = @import("../word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const CheckDigit = catena.CheckDigit;

pub const block_words = 4096;

pub const CoreStore = struct {
    cells: []Cell,

    const Cell = packed struct(u27) {
        word: Catena,
        check: CheckDigit,

        fn holding(word: Catena) Cell {
            return .{ .word = word, .check = .of(word) };
        }
    };

    pub const Error = error{ AddressOutOfRange, CheckFailure };

    pub fn init(gpa: std.mem.Allocator, blocks: u4) !CoreStore {
        if (blocks < 1 or blocks > 8) return error.InvalidBlockCount;
        const cells = try gpa.alloc(Cell, @as(usize, blocks) * block_words);
        @memset(cells, .holding(.blank));
        return .{ .cells = cells };
    }

    pub fn deinit(self: *CoreStore, gpa: std.mem.Allocator) void {
        gpa.free(self.cells);
        self.* = undefined;
    }

    pub fn read(self: *const CoreStore, address: Address) Error!Catena {
        const cell = (try self.at(address)).*;
        if (CheckDigit.of(cell.word) != cell.check) return error.CheckFailure;
        return cell.word;
    }

    pub fn write(self: *CoreStore, address: Address, word: Catena) Error!void {
        (try self.at(address)).* = .holding(word);
    }

    fn at(self: *const CoreStore, address: Address) Error!*Cell {
        return if (address < self.cells.len) &self.cells[address] else error.AddressOutOfRange;
    }
};

test "a damaged cell is caught on reading" {
    var core: CoreStore = try .init(std.testing.allocator, 1);
    defer core.deinit(std.testing.allocator);
    try core.write(100, .fromInt(0o12345670));
    try std.testing.expectEqual(Catena.fromInt(0o12345670), try core.read(100));
    core.cells[100].word = core.cells[100].word.with(24);
    try std.testing.expectError(error.CheckFailure, core.read(100));
    try std.testing.expectError(error.AddressOutOfRange, core.read(4096));
}
