//! Code A: the layout of an instruction word [cours p.33-46].
//!
//! The course prints the field positions but not the value of every field.
//! Values it does not print are marked "Ours" and listed in the assumption
//! register as `code-a-values`. Programs written in code B do not depend on them.

const std = @import("std");
const catena = @import("catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;

/// The address part and its two address functions [cours p.44-46].
pub const Operand = packed struct(u17) {
    address: Address = 0,
    /// Replace the address by the contents of that address.
    substituted: bool = false,
    /// The address is relative to the instruction's own address.
    relative: bool = false,

    /// The address after the relative function, which comes before substitution.
    pub fn located(self: Operand, origin: Address) Address {
        return if (self.relative) origin +% self.address else self.address;
    }
};

/// Sourced: 0 never, 31 always, 1 to 24 test that position of register A
/// [cours p.42]. The course leaves 25 to 30 undefined (`undefined-codes`).
pub const Condition = enum(u5) {
    never = 0,
    always = 31,
    _,

    pub fn holds(self: Condition, analysis: Catena) error{UnassignedCode}!bool {
        return switch (self) {
            .never => false,
            .always => true,
            _ => |position| if (@backingInt(position) <= 24)
                analysis.has(@backingInt(position))
            else
                error.UnassignedCode,
        };
    }
};

/// The seven kinds of cut [cours p.35]. Ours: the values.
pub const CutKind = enum(u3) {
    /// Activate a real element, or queue on its recall chain.
    normal = 0,
    /// Code B "A": as normal, without releasing the requesting element.
    keep_requester = 1,
    /// Code B "B": as normal, without checking that the element is available.
    ignore_occupation = 2,
    /// PROT: occupy a virtual element.
    protect = 3,
    /// LIBE: release a virtual element.
    release = 4,
    /// SIMU: start a second branch.
    simu = 5,
    /// STOP: end the sequence.
    stop = 6,
    _,
};

/// Instructions on an element's current-address registers, named by their code B
/// letter: Garnir (load), Ranger (store), Additionner, Soustraire
/// [cours p.43, p.49]. Ours: the values.
pub const AddressOperation = enum(u2) { g = 0, r = 1, a = 2, s = 3 };

/// Central directives, named by their code B letters [cours p.54-60].
/// Ours: the values.
pub const CentralOperation = enum(u5) {
    ri = 0,
    ge = 1,
    re = 2,
    ta = 3,
    ra = 4,
    tb = 5,
    rb = 6,
    gb = 7,
    ab = 8,
    sb = 9,
    cb = 10,
    sq = 11,
    si = 12,
    fj = 13,
    ft = 14,
    fi = 15,
    fz = 16,
    fu = 17,
    di = 18,
    pc = 19,
    _,
};

pub const Branch = packed struct(u24) {
    operand: Operand,
    condition: Condition,
    family: u2 = 0b00,
};

pub const Cut = packed struct(u24) {
    operand: Operand = .{},
    /// Calls to wait for beyond the first.
    awaited: u2 = 0,
    kind: CutKind,
    family: u2 = 0b01,
};

pub const Central = packed struct(u24) {
    operand: Operand = .{},
    operation: CentralOperation,
    family: u2 = 0b10,
};

pub const RegisterInstruction = packed struct(u24) {
    operand: Operand,
    register: u2,
    operation: AddressOperation,
    family: u3 = 0b110,
};

/// An order for the element itself. Only the element knows what the 20 bits
/// mean.
pub const Directive = packed struct(u24) {
    characteristic: u20,
    /// Whether the lower 17 bits are an operand [cours p.41, p.162]
    /// (`directive-prefix`).
    has_operand: bool,
    family: u3 = 0b111,
};

/// The 20 bits of a directive that carries an operand. An element has at most
/// eight of these [cours p.41].
pub const OperandDirective = packed struct(u20) { operand: Operand, code: u3 };

/// How a directive names a current-address register: 0 to 3 let it progress,
/// Z U D T leave it as it was. `internal` names the unit's own register instead:
/// P in the arithmetic unit, L in the logic unit [cours p.69, p.112].
pub const Selector = packed struct(u4) {
    register: u2 = 0,
    held: bool = false,
    internal: bool = false,
};

pub const Instruction = union(enum) {
    branch: Branch,
    cut: Cut,
    central: Central,
    register: RegisterInstruction,
    directive: Directive,

    pub fn decode(word: Catena) Instruction {
        const family: u4 = @truncate(word.toInt() >> 20);
        return switch (family) {
            0b0000...0b0011 => .{ .branch = @bitCast(word) },
            0b0100...0b0111 => .{ .cut = @bitCast(word) },
            0b1000...0b1011 => .{ .central = @bitCast(word) },
            0b1100, 0b1101 => .{ .register = @bitCast(word) },
            0b1110, 0b1111 => .{ .directive = @bitCast(word) },
        };
    }

    pub fn encode(self: Instruction) Catena {
        return switch (self) {
            inline else => |layout| @bitCast(layout),
        };
    }
};

test "the printed branch pattern [cours p.45]" {
    const word: Catena = .fromInt(0b00_11111_1_0_000000000001010);
    const branch = Instruction.decode(word).branch;
    try std.testing.expectEqual(Condition.always, branch.condition);
    try std.testing.expectEqual(536, branch.operand.located(526));
    try std.testing.expectEqual(word, (Instruction{ .branch = branch }).encode());
}

test "a directive's prefix tells whether it has an operand [cours p.41, p.162]" {
    const with: Instruction = .{ .directive = .{ .characteristic = 5, .has_operand = true } };
    const without: Instruction = .{ .directive = .{ .characteristic = 5, .has_operand = false } };
    try std.testing.expectEqual(0b1111 << 20 | 5, with.encode().toInt());
    try std.testing.expectEqual(0b1110 << 20 | 5, without.encode().toInt());
    try std.testing.expectEqual(without, Instruction.decode(without.encode()));
}

test "a blank word is a branch that is never taken [cours p.42]" {
    const branch = Instruction.decode(.blank).branch;
    try std.testing.expect(!try branch.condition.holds(.ones));
}

test "relative addresses wrap at 32,768" {
    const operand: Operand = .{ .address = @as(Address, 0) -% 10, .relative = true };
    try std.testing.expectEqual(10, operand.located(20));
}
