//! Logic unit (calculateur logique): binary arithmetic and bit handling on two
//! 24-bit shift registers, K and L [cours p.110-121]. The course lists no
//! incident marks of its own for this unit (`incident-marks`).

const std = @import("std");
const catena = @import("../word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const comparison = @import("../word/comparison.zig");
const data = @import("../central/data_distributor.zig");
const timing = @import("../central/timing.zig");
const Presence = @import("../central/program_distributor.zig").Presence;
const sheet_module = @import("../code_b/sheet.zig");
const Sheet = sheet_module.Sheet;
const port_module = @import("port.zig");
const Port = port_module.Port;
const Selector = @import("../word/instruction.zig").Selector;

/// Named by their code B letters. The values are ours (`code-a-values`).
pub const Operation = enum(u4) {
    tck = 0,
    tcl = 1,
    tkl = 2,
    mcl = 3,
    ikl = 4,
    fzl = 5,
    ful = 6,
    add = 7,
    sou = 8,
    mul = 9,
    div = 10,
    fcl = 11,
    int = 12,
    reu = 13,
    cbl = 14,
    _,
};

/// The field layout is ours (`code-a-values`).
pub const Directive = packed struct(u20) {
    selector: Selector,
    /// Bull's "l": a length, a shift, or both.
    length: u5,
    operation: Operation,
    _: u7 = 0,
};

const width = 24;

/// Loading an operand takes 6 cycles and storing a result 3 [cours p.121]. These
/// are what remains beside the transfer.
const load_cycles = 6 - data.read_cycles;
const store_cycles = 3 - data.write_cycles;

/// Directives in code B.
const directives = struct {
    const own_register = 'L';

    /// X is l (two columns), two unused, R [cours p.111, instructions_fr p.4].
    pub fn assemble(sheet: *const Sheet) sheet_module.Error!u20 {
        try sheet.expectNoFunction();
        const result = sheet.variable[4];
        return @bitCast(Directive{
            .operation = try sheet.operationNamed(Operation),
            .length = try sheet.pair() orelse 0,
            .selector = try sheet_module.selectorOf(if (result == ' ') own_register else result, own_register),
        });
    }

    pub fn list(characteristic: u20, _: Address) sheet_module.NotExpressible!Sheet {
        const directive: Directive = @bitCast(characteristic);
        var sheet: Sheet = try .of(directive.operation);
        sheet.setPair(directive.length);
        sheet.variable[4] = sheet_module.selectorLetter(directive.selector, own_register);
        return sheet;
    }
};

pub const Logic = struct {
    pub const presence: Presence = .takes_none;
    pub const code_b = directives;

    k: u24 = 0,
    l: u24 = 0,
    directive: Directive = undefined,
    qualitative: Catena = .blank,

    const Label = enum(u3) { operated, sent };

    pub fn handle(self: *Logic, input: port_module.Input, port: *Port) port_module.Error!void {
        switch (input) {
            .woken, .obeyed => {},
            .directive => |bits| {
                self.directive = @bitCast(bits);
                switch (self.directive.operation) {
                    .tck, .tcl => port.readAll(self.directive.selector, 0, 1),
                    else => {
                        const duration = self.operatingTime();
                        self.qualitative = self.operate();
                        port.wait(duration, @backingInt(Label.operated));
                    },
                }
            },
            .word => |delivery| {
                const register = if (self.directive.operation == .tck) &self.k else &self.l;
                register.* = rotated(delivery.word.toInt(), self.directive.length);
                self.qualitative = .blank;
                port.wait(timing.cycles(load_cycles) + self.shiftTime(), @backingInt(Label.operated));
            },
            .elapsed => |label| switch (@as(Label, @fromBackingInt(@intCast(label)))) {
                .operated => if (self.storesResult())
                    port.wait(timing.cycles(store_cycles), @backingInt(Label.sent))
                else
                    port.finish(self.qualitative),
                .sent => port.writeAll(self.directive.selector, &.{.fromInt(self.l)}),
            },
            .stored => port.finish(self.qualitative),
        }
    }

    fn storesResult(self: *const Logic) bool {
        return switch (self.directive.operation) {
            .tck, .tcl, .cbl => false,
            else => !self.directive.selector.internal,
        };
    }

    /// [cours p.120-121].
    fn operatingTime(self: *const Logic) timing.Time {
        const length: u64 = self.directive.length;
        return switch (self.directive.operation) {
            .mcl, .ikl, .fzl, .ful => self.shiftTime(),
            .sou => timing.cycles(24),
            .mul => timing.cycles(36 + 12 * @as(u64, @popCount(self.l))) - self.shiftTime(),
            .div => timing.cycles(24 + 12 * (width -| length)),
            else => timing.cycles(12),
        };
    }

    fn shiftTime(self: *const Logic) timing.Time {
        return self.directive.length * timing.half_cycle;
    }

    /// Carries out the operation and returns the qualitative word.
    fn operate(self: *Logic) Catena {
        const length = self.directive.length;
        if (length > width) return port_module.incident;
        const mask = lowMask(length);
        const operand = self.k & mask;
        switch (self.directive.operation) {
            .tck, .tcl => unreachable,
            .tkl => self.l = operand,
            .mcl => self.l = rotated(self.l, length),
            .ikl => {
                self.l = rotated((self.l & ~mask) | operand, length);
                self.k = rotated(self.k, length);
            },
            .fzl => self.l = rotated(self.l & ~mask, length),
            .ful => self.l = rotated(self.l | mask, length),
            .add => self.l +%= operand,
            .sou => self.l = if (self.l >= operand) self.l - operand else operand - self.l,
            .mul => {
                self.k = operand;
                self.l = @truncate(std.math.mulWide(u24, self.l, operand));
            },
            .div => {
                self.k = operand;
                if (operand == 0 or self.l / operand > lowMask(width - length)) return port_module.incident;
                const quotient = self.l / operand;
                const remainder = self.l % operand;
                self.l = std.math.shl(u24, remainder, width - length) | quotient;
            },
            .fcl => self.l ^= mask,
            .int => self.l &= self.k | ~mask,
            .reu => self.l |= operand,
            .cbl => return compare(self.l & mask, operand, mask),
            _ => return port_module.incident,
        }
        return .blank;
    }

    /// Marks 1 to 6 as elsewhere, then the set relations [cours p.119].
    fn compare(l: u24, k: u24, mask: u24) Catena {
        const l_in_k = l & ~k == 0;
        const k_in_l = k & ~l == 0;
        return comparison.marks(std.math.order(l, k)).merged(.marked(&.{
            if (l_in_k) 7 else 8,
            if (k_in_l) 9 else 10,
            if (l & k == 0) 11 else 12,
            if (l | k == mask) 13 else 14,
        }));
    }
};

fn lowMask(length: u5) u24 {
    return std.math.shl(u24, 1, length) -% 1;
}

/// Loads and shifts go to the right, and bits leaving on the right come back on
/// the left [cours p.112].
fn rotated(value: u24, length: u5) u24 {
    return std.math.rotr(u24, value, length);
}

fn operated(k: u24, l: u24, operation: Operation, length: u5) struct { u24, u24, Catena } {
    var unit: Logic = .{ .k = k, .l = l };
    unit.directive = .{ .selector = .{ .internal = true }, .length = length, .operation = operation };
    const qualitative = unit.operate();
    return .{ unit.k, unit.l, qualitative };
}

test "isolating bits 11 to 17 with TCK 10, TKL 7, MCL 14 [cours p.113]" {
    const word: u24 = 0b1010101_1100101_0110011010;
    const k = rotated(word, 10);
    _, const filtered, _ = operated(k, 0, .tkl, 7);
    _, const placed, _ = operated(k, filtered, .mcl, 14);
    try std.testing.expectEqual(0b0000000_1100101_0000000000, placed);
}

test "division [cours p.117-118]" {
    const dividend = 0b11110110111111;
    const k, const l, const qualitative = operated(0b111_00000000000000101, dividend, .div, 10);
    try std.testing.expectEqual(0b101, k);
    try std.testing.expectEqual(0b0000000010_00110001011001, l);
    try std.testing.expect(qualitative.isBlank());

    _, _, const overflow = operated(0b101, dividend, .div, 16);
    try std.testing.expect(overflow.has(port_module.incident_position));

    _, const high_digits, _ = operated(0b1010000, dividend, .div, 16);
    try std.testing.expectEqual(0b0000000000101111_11000101, high_digits);
}

test "complement, intersection and union [cours p.118]" {
    _, const complement, _ = operated(0, 0b1011001, .fcl, 6);
    try std.testing.expectEqual(0b1100110, complement);
    _, const intersection, _ = operated(0b0110000, 0b1010100, .int, 7);
    try std.testing.expectEqual(0b0010000, intersection);
    _, const both, _ = operated(0b0110000, 0b1010100, .reu, 7);
    try std.testing.expectEqual(0b1110100, both);
}

test "comparison marks for inclusion [cours p.119]" {
    _, _, const included = operated(0b1011, 0b1001, .cbl, 4);
    try std.testing.expect(included.has(7) and included.has(2) and !included.has(8));
    _, _, const apart = operated(0b10101, 0b11100, .cbl, 5);
    try std.testing.expect(apart.has(8) and apart.has(1));
}

test "TCL 17, FUL 5, MCL 2 does the work of the central directive FT [cours p.120]" {
    const branch: u24 = 0b00_00000_01_000001111101000;
    _, const forced, _ = operated(0, rotated(branch, 17), .ful, 5);
    _, const placed, _ = operated(0, forced, .mcl, 2);
    try std.testing.expectEqual(0b00_11111_01_000001111101000, placed);
}
