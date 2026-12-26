//! Element numbers, families and priorities.

const std = @import("std");

/// Number held in the 7-bit element number register [cours p.53].
pub const Number = u7;
pub const max_elements = std.math.maxInt(Number) + 1;

/// Families of elements, named by the code B of the cut that calls them
/// [instructions_fr p.1, cours p.51].
pub const Kind = enum {
    /// Arithmetic unit.
    arit,
    /// Logic unit.
    logi,
    /// Transcoder.
    trad,
    /// General comparator.
    comp,
    /// Magnetic drum.
    tamb,
    /// Card reader.
    lect,
    /// Card punch.
    pect,
    /// Printer.
    impr,
    /// Magnetic tape, by half selector.
    deru,
    /// Paper tape reader.
    leba,
    /// Paper tape punch.
    peba,
    /// The operator's desk, pupitre [maitre software page, davous p.8].
    pupi,

    /// Rank in both priority chains, 0 first. Order from navy_1958; the places of
    /// the transcoder, the paper tape units and the desk are assumed (`priority-order`).
    pub fn rank(self: Kind) u4 {
        return switch (self) {
            .lect => 0,
            .pect => 1,
            .impr => 2,
            .leba => 3,
            .peba => 4,
            .tamb => 5,
            .deru => 6,
            .arit => 7,
            .trad => 8,
            .pupi => 9,
            .logi => 10,
            .comp => 11,
        };
    }

    /// Number of the `index`th element of the family. Printed: the comparator is
    /// 2 [cours plate 2] and drum n is 100 + n [cours p.51]. The others are ours
    /// (`element-numbers`).
    pub fn number(self: Kind, index: u7) error{NoSuchElement}!Number {
        const base: Number, const count: u7 = switch (self) {
            .arit => .{ 1, 1 },
            .comp => .{ 2, 1 },
            .trad => .{ 3, 1 },
            .logi => .{ 4, 1 },
            .pupi => .{ 5, 1 },
            .lect => .{ 10, 10 },
            .pect => .{ 20, 10 },
            .impr => .{ 30, 10 },
            .leba => .{ 40, 10 },
            .peba => .{ 50, 10 },
            .deru => .{ 60, 21 },
            .tamb => .{ 100, 10 },
        };
        return if (index < count) base + index else error.NoSuchElement;
    }

    /// Element numbers that one unit answers to. A tape selector is "a double
    /// element with two element numbers" [cours p.148].
    pub fn sides(self: Kind) u2 {
        return if (self == .deru) 2 else 1;
    }

    /// Number of one side of the `index`th unit of the family. Tape selectors are
    /// numbered from 1, and selector n has the consecutive elements 2n - 1 and 2n
    /// [cours p.148] (`selector-numbers`).
    pub fn unitNumber(self: Kind, index: u7, side: u1) error{NoSuchElement}!Number {
        if (self.sides() == 1) return self.number(index);
        if (index < 1 or index > 10) return error.NoSuchElement;
        return self.number(2 * index - 1 + side);
    }

    pub const Identity = struct {
        kind: Kind,
        index: u7,

        pub fn ofNumber(wanted: Number) ?Identity {
            for (std.enums.values(Kind)) |kind| {
                var index: u7 = 0;
                while (kind.number(index)) |candidate| : (index += 1) {
                    if (candidate == wanted) return .{ .kind = kind, .index = index };
                } else |_| {}
            }
            return null;
        }
    };

    pub fn ofNumber(wanted: Number) ?Kind {
        return if (Identity.ofNumber(wanted)) |identity| identity.kind else null;
    }
};

test "printed element numbers" {
    try std.testing.expectEqual(102, try Kind.tamb.number(2));
    try std.testing.expectEqual(Kind.comp, Kind.ofNumber(2).?);
    try std.testing.expectEqual(null, Kind.ofNumber(127));
}

test "the two elements of a tape selector are consecutive" {
    const first = try Kind.deru.unitNumber(3, 0);
    try std.testing.expectEqual(try Kind.deru.number(5), first);
    try std.testing.expectEqual(first + 1, try Kind.deru.unitNumber(3, 1));
    try std.testing.expectError(error.NoSuchElement, Kind.deru.unitNumber(11, 0));
}
