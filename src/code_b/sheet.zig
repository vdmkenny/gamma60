//! One line of the programming sheet, in its fixed columns [cours p.47-52, plate 6]:
//!
//!     columns  1-4  T.O.  type of operation, set to the right
//!              5-6  C.C.  complementary codes
//!              7-11 X     free variable, set to the right
//!             12-13 F.A.  R relative or M working memory, then S substitution
//!
//! Each unit reads its own directives from it and writes them back to it.

const std = @import("std");
const Address = @import("../word/catena.zig").Address;
const instruction = @import("../word/instruction.zig");
const Operand = instruction.Operand;
const OperandDirective = instruction.OperandDirective;
const Selector = instruction.Selector;

pub const Error = error{
    UnknownDirective,
    BadComplementaryCode,
    BadVariable,
    BadAddressFunction,
    NoSuchLocation,
};

/// Code B has no line for this word.
pub const NotExpressible = error{NotExpressible};

pub const Sheet = struct {
    /// In small letters, set to the right.
    operation: [4]u8 = @splat(' '),
    codes: [2]u8 = @splat(' '),
    variable: [5]u8 = @splat(' '),
    function: [2]u8 = @splat(' '),
    /// Relative addresses are counted from this line.
    line: Address = 0,
    /// Line of working memory 0.
    memory_base: Address = 0,

    pub fn init(text: []const u8) Sheet {
        var columns: [13]u8 = @splat(' ');
        const used = @min(text.len, columns.len);
        @memcpy(columns[0..used], text[0..used]);
        var sheet: Sheet = .{ .codes = columns[4..6].*, .variable = columns[6..11].*, .function = columns[11..13].* };
        _ = std.ascii.lowerString(&sheet.operation, columns[0..4]);
        return sheet;
    }

    pub fn named(text: []const u8) Sheet {
        var sheet: Sheet = .{};
        @memcpy(sheet.operation[sheet.operation.len - text.len ..], text);
        return sheet;
    }

    /// Named after the tag of an enumeration. A fourth letter belongs in C.C.
    pub fn of(operation: anytype) NotExpressible!Sheet {
        const tag = std.enums.tagName(@TypeOf(operation), operation) orelse return error.NotExpressible;
        var sheet: Sheet = .named(tag[0..@min(3, tag.len)]);
        if (tag.len > 3) sheet.codes[0] = std.ascii.toUpper(tag[3]);
        return sheet;
    }

    pub fn withOperand(self: Sheet, taken: Operand, line: Address) Sheet {
        var sheet = self;
        sheet.setNumber(taken.located(line));
        if (taken.relative) sheet.function[0] = 'R';
        if (taken.substituted) sheet.function[1] = 'S';
        return sheet;
    }

    pub fn setNumber(self: *Sheet, value: Address) void {
        _ = std.fmt.bufPrint(&self.variable, "{d:>5}", .{value}) catch unreachable;
    }

    pub fn setPair(self: *Sheet, value: u5) void {
        self.variable[0..2].* = pairOf(value);
    }

    pub fn format(self: Sheet, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        var columns: [13]u8 = self.operation ++ self.codes ++ self.variable ++ self.function;
        for (columns[0..4]) |*letter| letter.* = std.ascii.toUpper(letter.*);
        try writer.writeAll(std.mem.trimEnd(u8, &columns, " "));
    }

    pub fn name(self: *const Sheet) []const u8 {
        return std.mem.trim(u8, &self.operation, " ");
    }

    /// The operation whose tag is T.O.
    pub fn operationNamed(self: *const Sheet, comptime Operation: type) Error!Operation {
        return std.meta.stringToEnum(Operation, self.name()) orelse error.UnknownDirective;
    }

    /// The operation whose tag is T.O., followed by the letter in C.C. if there is one.
    fn operationWithCode(self: *const Sheet, comptime Operation: type) Error!Operation {
        var known = false;
        for (std.enums.values(Operation)) |operation| {
            const wanted = Sheet.of(operation) catch unreachable;
            if (!std.mem.eql(u8, &wanted.operation, &self.operation)) continue;
            if (std.mem.eql(u8, &wanted.codes, &self.codes)) return operation;
            known = true;
        }
        return if (known) error.BadComplementaryCode else error.UnknownDirective;
    }

    pub fn number(self: *const Sheet) Error!Address {
        const digits = std.mem.trim(u8, &self.variable, " ");
        if (digits.len == 0) return 0;
        return std.fmt.parseInt(Address, digits, 10) catch error.BadVariable;
    }

    /// The first two columns of X, used apart by some units.
    pub fn pair(self: *const Sheet) Error!?u5 {
        const digits = std.mem.trim(u8, self.variable[0..2], " ");
        if (digits.len == 0) return null;
        return std.fmt.parseInt(u5, digits, 10) catch error.BadVariable;
    }

    pub fn hasFunction(self: *const Sheet) bool {
        return !std.mem.eql(u8, &self.function, "  ");
    }

    pub fn expectNoFunction(self: *const Sheet) Error!void {
        if (self.hasFunction()) return error.BadAddressFunction;
    }

    pub fn expectNoOperand(self: *const Sheet) Error!void {
        if (try self.number() != 0) return error.BadVariable;
        try self.expectNoFunction();
    }

    /// Line numbers become distances from the current line [cours p.48-49].
    pub fn operand(self: *const Sheet) Error!Operand {
        const value = try self.number();
        const substituted = switch (self.function[1]) {
            ' ' => false,
            'S' => true,
            else => return error.BadAddressFunction,
        };
        return switch (self.function[0]) {
            ' ' => .{ .address = value, .substituted = substituted },
            'R' => .{ .address = value -% self.line, .relative = true, .substituted = substituted },
            'M' => .{ .address = self.memory_base +% value -% self.line, .relative = true, .substituted = substituted },
            else => error.BadAddressFunction,
        };
    }
};

/// Code B of a unit whose directives are an operation and an operand. An operation
/// for which `takesOperand` is false has neither X nor F.A.
pub fn OperandForm(comptime Operation: type) type {
    return struct {
        pub fn assemble(sheet: *const Sheet) Error!u20 {
            const operation = try sheet.operationWithCode(Operation);
            if (takesOperand(operation)) return pack(operation, try sheet.operand());
            try sheet.expectNoOperand();
            return pack(operation, .{});
        }

        pub fn list(characteristic: u20, line: Address) NotExpressible!Sheet {
            const directive: OperandDirective = @bitCast(characteristic);
            const operation: Operation = @fromBackingInt(directive.code);
            const sheet: Sheet = try .of(operation);
            return if (takesOperand(operation)) sheet.withOperand(directive.operand, line) else sheet;
        }

        pub fn hasOperand(characteristic: u20) bool {
            const directive: OperandDirective = @bitCast(characteristic);
            return takesOperand(@fromBackingInt(directive.code));
        }

        fn takesOperand(operation: Operation) bool {
            return !@hasDecl(Operation, "takesOperand") or operation.takesOperand();
        }
    };
}

pub fn pack(operation: anytype, operand: Operand) u20 {
    return @bitCast(OperandDirective{ .operand = operand, .code = @backingInt(operation) });
}

pub fn digit(value: u2) u8 {
    return '0' + @as(u8, value);
}

pub fn pairOf(value: u5) [2]u8 {
    return .{ '0' + @as(u8, value / 10), '0' + @as(u8, value % 10) };
}

/// Letters for registers that keep their value.
const held_letters = "ZUDT";

/// 0 to 3, or Z U D T (zéro, un, deux, trois) to keep the register's value, or
/// the letter of the unit's own register [cours p.69, p.112].
pub fn selectorOf(letter: u8, internal: ?u8) Error!Selector {
    if (letter == internal) return .{ .internal = true };
    if (std.mem.findScalar(u8, held_letters, letter)) |register| return .{ .register = @intCast(register), .held = true };
    return .{ .register = registerNumber(letter) orelse return error.BadVariable };
}

pub fn selectorLetter(selector: Selector, internal: ?u8) u8 {
    if (selector.internal) return internal orelse ' ';
    return if (selector.held) held_letters[selector.register] else digit(selector.register);
}

pub fn registerNumber(letter: u8) ?u2 {
    return if (letter >= '0' and letter <= '3') @intCast(letter - '0') else null;
}

test "working memory 3 seen from line 20 of 39 [cours p.49]" {
    var sheet: Sheet = .init("   G0     3MS");
    sheet.line = 20;
    sheet.memory_base = 39;
    try std.testing.expectEqual(Operand{ .address = 22, .relative = true, .substituted = true }, try sheet.operand());
}

test "a stray code or operand is refused" {
    const Operation = enum(u3) {
        lir,
        lirn,
        com,
        _,

        pub fn takesOperand(self: @This()) bool {
            return self != .com;
        }
    };
    const form = OperandForm(Operation);
    try std.testing.expectEqual(pack(Operation.lirn, .{ .address = 5 }), try form.assemble(&.init(" LIRN     5")));
    try std.testing.expectError(error.BadComplementaryCode, form.assemble(&.init(" LIRB     5")));
    try std.testing.expectError(error.BadVariable, form.assemble(&.init(" COM      5")));
    try std.testing.expectError(error.BadAddressFunction, form.assemble(&.init(" COM       R")));
    try std.testing.expectError(error.UnknownDirective, form.assemble(&.init(" LIS")));
}
