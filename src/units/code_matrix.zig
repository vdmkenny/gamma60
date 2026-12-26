//! The matrix for the interpretation of codes, which a programme loads with the
//! meaning of each code that comes in or goes out [cours p.87-95].

const std = @import("std");
const Catena = @import("../word/catena.zig").Catena;
const Code = @import("../word/character.zig").Code;
const Row = @import("../media/punched_tape.zig").Row;

/// The part of the matrix that a phase uses: a quarter from 1 to 4, or more for
/// paper tape, 5 to 9 [cours p.93-94].
pub const Zone = u4;

/// On zones 7 and 8 the tape has codes enough to do without changes of case or of
/// figures [cours p.94].
pub fn hasShifts(zone: Zone) bool {
    return zone != 7 and zone != 8;
}

/// 128 memories of two codes
/// [cours p.87, p.91]. How a table fills a word of core is ours (`mic-layout`).
pub const CodeMatrix = struct {
    memories: [128]Memory = @splat(.{ .codes = @splat(.{}) }),

    pub const Entry = packed struct(u10) {
        code: u7 = 0,
        code_parity: u1 = 0,
        address_parity: u1 = 0,
        /// Stands for a function rather than a character.
        special: bool = false,

        pub fn of(address: Code, code: u7) Entry {
            return .{ .code = code, .code_parity = parity(code), .address_parity = parity(address) };
        }

        pub fn ofFunction(address: Code, function: Function, argument: u4) Entry {
            var entry: Entry = .of(address, @bitCast(Special{ .argument = argument, .function = function }));
            entry.special = true;
            return entry;
        }

        /// Position 7 tells letters from figures, or small letters from the rest
        /// [cours p.95].
        pub fn category(self: Entry) u1 {
            return @truncate(self.code >> 6);
        }
    };

    /// Complementary operations, for what stands on paper tape between the
    /// characters [cours p.91-94]. The values are ours (`special-functions`).
    pub const Function = enum(u3) {
        /// End of a word (TBN).
        tabulation = 1,
        /// End of a word and of a line (TRC).
        carriage_return,
        /// Before as many figures as the argument says (TBD).
        decimal_tabulation,
        /// A row punched over to cancel it (ANC).
        cancellation,
        /// A cliché code of the tape where none was foreseen.
        stray_cliche,
        /// Tape of 5 channels goes to this half of the zone.
        shift_half,
        /// Tape of 6 or 8 channels goes to this zone of the two.
        shift_zone,
        _,
    };

    pub const Special = packed struct(u7) { argument: u4, function: Function };

    const Memory = struct { codes: [2]Entry };

    /// Which of the codes in the matrix.
    pub const Place = struct {
        side: u1,
        memory: u7,

        /// Quarters 1 and 2 are memories 0 to 63, 3 and 4 the others [cours p.94].
        pub fn inQuarter(zone: Zone, code: Code) ?Place {
            if (zone < 1 or zone > 4) return null;
            return .{ .side = @truncate(zone - 1), .memory = @as(u7, @intCast(zone - 1 >> 1)) << 6 | code };
        }

        /// Null if the zone has no memory for these holes. Tape of 8 channels leaves
        /// its parity out [cours p.93-94].
        pub fn ofRow(zone: Zone, row: Row, shifted: u1) ?Place {
            const holes: u7 = @truncate(row);
            switch (zone) {
                7, 8 => return .{ .side = @intCast(zone - 7), .memory = holes },
                9 => return .{ .side = shifted, .memory = holes },
                else => {},
            }
            const code = std.math.cast(Code, row) orelse return null;
            if (zone == 5 or zone == 6) return .{ .side = shifted, .memory = @as(u7, @intCast(zone - 5)) << 6 | code };
            return inQuarter(zone, code | @as(Code, shifted) << 5);
        }

        /// On the way to tape. A change of case moves to the other zone, or adds the
        /// weight 64 that it stands for [cours p.95] (`tape-zones`).
        pub fn forTape(zone: Zone, code: Code, case: u1) ?Place {
            return switch (zone) {
                5, 6 => .{ .side = case, .memory = @as(u7, @intCast(zone - 5)) << 6 | code },
                7, 8 => .{ .side = @intCast(zone - 7), .memory = @as(u7, case) << 6 | code },
                9 => .{ .side = case, .memory = code },
                else => inQuarter(zone, code),
            };
        }
    };

    /// 1 when the count of ones is even, as in core (`check-digit`).
    fn parity(value: anytype) u1 {
        return @truncate(~@popCount(value));
    }

    /// One word of a table.
    const TableWord = packed struct(u24) { first: Entry, second: Entry, _: u4 = 0 };

    pub fn tableWord(first: Entry, second: Entry) Catena {
        return @bitCast(TableWord{ .first = first, .second = second });
    }

    pub fn load(self: *CodeMatrix, index: u7, word: Catena) void {
        const pair: TableWord = @bitCast(word);
        self.memories[index].codes = .{ pair.first, pair.second };
    }

    /// Null if there is no such place or a parity is wrong.
    pub fn select(self: *const CodeMatrix, chosen: ?Place) ?Entry {
        const place = chosen orelse return null;
        const entry = self.memories[place.memory].codes[place.side];
        const address: Code = @truncate(place.memory);
        if (entry.code_parity != parity(entry.code) or entry.address_parity != parity(address)) return null;
        return entry;
    }

    pub fn selectCharacter(self: *const CodeMatrix, chosen: ?Place) ?Entry {
        const entry = self.select(chosen) orelse return null;
        return if (entry.special) null else entry;
    }
};
