//! The units a machine can have, and how they are wired to the central unit: their
//! element numbers and priorities. Nothing outside this file lists them.
//!
//! A unit is a struct with these declarations. It knows only `port.zig`, what it
//! holds, and the programming sheet.
//!
//!     code_b           `assemble` and `list`, its directives in code B, and
//!                      `hasOperand`, whether a directive carries an operand
//!     handle           answers an input with orders
//!
//! and, if it needs them:
//!
//!     init, deinit
//!     call             a field: the `OperatorCall` that its start button answers
//!     takeMedia        takes over what the operator has put in an earlier one
//!     takeStores       takes over what an earlier one holds without power

const std = @import("std");
const Address = @import("../word/catena.zig").Address;
const Number = @import("../central/element.zig").Number;
const Directive = @import("../word/instruction.zig").Directive;
const Rank = @import("../central/data_distributor.zig").Rank;
const sheet_module = @import("../code_b/sheet.zig");
const Sheet = sheet_module.Sheet;
const port_module = @import("port.zig");
const Port = port_module.Port;

const CardUnit = @import("card_unit.zig").CardUnit;
const paper_tape = @import("paper_tape.zig");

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
    /// Card reader-punch. Both names call it, whichever suits the work
    /// [cours p.126], so the two families share their numbers.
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

    /// Rank in both priority chains, 0 first. Tapes before drums and the
    /// desk last [bosset p.350], the rest from navy_1958 (`priority-order`).
    pub fn rank(self: Kind) Rank {
        return switch (self) {
            .lect, .pect => 0,
            .impr => 1,
            .leba => 2,
            .peba => 3,
            .deru => 4,
            .tamb => 5,
            .arit => 6,
            .trad => 7,
            .logi => 8,
            .comp => 9,
            .pupi => 10,
        };
    }

    const Numbers = struct { first: Number, count: Number = 1 };

    /// Printed: the comparator is 2 [cours plate 2] and drum n is 100 + n
    /// [cours p.51]. The others are ours (`element-numbers`).
    fn numbers(self: Kind) Numbers {
        return switch (self) {
            .arit => .{ .first = 1 },
            .comp => .{ .first = 2 },
            .trad => .{ .first = 3 },
            .logi => .{ .first = 4 },
            .pupi => .{ .first = 5 },
            .lect, .pect => .{ .first = 10, .count = 20 },
            .impr => .{ .first = 30, .count = 10 },
            .leba => .{ .first = 40, .count = 10 },
            .peba => .{ .first = 50, .count = 10 },
            .deru => .{ .first = 60, .count = 21 },
            .tamb => .{ .first = 100, .count = 10 },
        };
    }

    /// Number of the `index`th element of the family.
    pub fn number(self: Kind, index: Number) error{NoSuchElement}!Number {
        const range = self.numbers();
        return if (index < range.count) range.first + index else error.NoSuchElement;
    }

    /// Element numbers that one unit answers to. A tape selector is "a double
    /// element with two element numbers" [cours p.148].
    pub fn sides(self: Kind) u2 {
        return if (self == .deru) 2 else 1;
    }

    /// Number of one side of the `index`th unit of the family. Tape selectors are
    /// numbered from 1, and selector n has the consecutive elements 2n - 1 and 2n
    /// [cours p.148] (`selector-numbers`).
    pub fn unitNumber(self: Kind, index: Number, side: u1) error{NoSuchElement}!Number {
        if (self.sides() == 1) return self.number(index);
        if (index < 1 or index > 10) return error.NoSuchElement;
        return self.number(2 * index - 1 + side);
    }

    pub const Identity = struct { kind: Kind, index: Number };

    pub fn identityOf(wanted: Number) ?Identity {
        for (std.enums.values(Kind)) |kind| {
            const range = kind.numbers();
            if (wanted >= range.first and wanted - range.first < range.count) {
                return .{ .kind = kind, .index = wanted - range.first };
            }
        }
        return null;
    }

    pub fn ofNumber(wanted: Number) ?Kind {
        return if (identityOf(wanted)) |identity| identity.kind else null;
    }

    pub fn assemble(self: Kind, sheet: *const Sheet) sheet_module.Error!Directive {
        switch (self) {
            inline else => |kind| {
                const code_b = Device(kind).code_b;
                const characteristic = try code_b.assemble(sheet);
                return .{ .characteristic = characteristic, .has_operand = code_b.hasOperand(characteristic) };
            },
        }
    }

    pub fn list(self: Kind, directive: Directive, line: Address) sheet_module.NotExpressible!Sheet {
        switch (self) {
            inline else => |kind| {
                const code_b = Device(kind).code_b;
                const sheet = try code_b.list(directive.characteristic, line);
                if (directive.has_operand != code_b.hasOperand(directive.characteristic)) return error.NotExpressible;
                return sheet;
            },
        }
    }
};

fn Device(comptime kind: Kind) type {
    return @FieldType(Unit, @tagName(kind));
}

pub const Unit = union(Kind) {
    arit: @import("arithmetic.zig").Arithmetic,
    logi: @import("logic.zig").Logic,
    trad: @import("transcoder.zig").Transcoder,
    comp: @import("comparator.zig").Comparator,
    tamb: @import("drum.zig").Drum,
    lect: CardUnit,
    pect: CardUnit,
    impr: @import("printer.zig").Printer,
    deru: @import("tape_selector.zig").TapeSelector,
    leba: paper_tape.Reader,
    peba: paper_tape.Punch,
    pupi: @import("desk.zig").Desk,

    pub fn init(kind: Kind, setup: port_module.Setup) port_module.Error!Unit {
        switch (kind) {
            .lect => return .{ .lect = .initReader(setup) },
            inline else => |chosen| return @unionInit(
                Unit,
                @tagName(chosen),
                if (@hasDecl(Device(chosen), "init")) try .init(setup) else .{},
            ),
        }
    }

    pub fn deinit(self: *Unit) void {
        switch (self.*) {
            inline else => |*unit| if (@hasDecl(@TypeOf(unit.*), "deinit")) unit.deinit(),
        }
    }

    pub fn handle(self: *Unit, input: port_module.Input, port: *Port) port_module.Error!void {
        switch (self.*) {
            inline else => |*unit| try unit.handle(input, port),
        }
    }

    /// The unit itself, if it is of this type.
    pub fn as(self: *Unit, comptime Wanted: type) ?*Wanted {
        switch (self.*) {
            inline else => |*unit| return if (@TypeOf(unit.*) == Wanted) unit else null,
        }
    }

    pub fn lamp(self: Unit) port_module.Lamp {
        return switch (self) {
            inline else => |unit| if (@hasField(@TypeOf(unit), "call")) unit.call.lamp else .off,
        };
    }

    /// The operator presses the start button. False if there is none.
    pub fn pressStart(self: *Unit) bool {
        switch (self.*) {
            inline else => |*unit| {
                if (!@hasField(@TypeOf(unit.*), "call")) return false;
                unit.call.lamp = .off;
                return true;
            },
        }
    }

    /// `previous` is a unit of the same kind, about to be discarded.
    pub fn takeMedia(self: *Unit, previous: *Unit) void {
        self.take("takeMedia", previous);
    }

    pub fn takeStores(self: *Unit, previous: *Unit) void {
        self.take("takeStores", previous);
    }

    fn take(self: *Unit, comptime what: []const u8, previous: *Unit) void {
        switch (self.*) {
            inline else => |*unit, kind| if (@hasDecl(@TypeOf(unit.*), what)) {
                @field(@TypeOf(unit.*), what)(unit, &@field(previous, @tagName(kind)));
            },
        }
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

test "tapes precede drums, drums the arithmetic unit, and the desk comes last [bosset p.350]" {
    try std.testing.expect(Kind.deru.rank() < Kind.tamb.rank());
    try std.testing.expect(Kind.tamb.rank() < Kind.arit.rank());
    for (std.enums.values(Kind)) |kind| {
        try std.testing.expect(kind == .pupi or kind.rank() < Kind.pupi.rank());
    }
}
