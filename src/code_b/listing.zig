//! Code A shown as code B, in the columns of the programming sheet.

const std = @import("std");
const catena = @import("../word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const instruction = @import("../word/instruction.zig");
const Instruction = instruction.Instruction;
const Operand = instruction.Operand;
const OperandDirective = instruction.OperandDirective;
const Kind = @import("../central/element.zig").Kind;
const Selector = @import("../units/port.zig").Selector;
const arithmetic = @import("../units/arithmetic.zig");
const comparator = @import("../units/comparator.zig");
const drum = @import("../units/drum.zig");
const logic = @import("../units/logic.zig");
const tape_selector = @import("../units/tape_selector.zig");
const printer = @import("../units/printer.zig");
const desk = @import("../units/desk.zig");
const transcoder = @import("../units/transcoder.zig");
const assembler = @import("assembler.zig");

const NotExpressible = error{NotExpressible};

/// The family that a cut calls, which gives the directives after it their meaning.
pub fn elementAfter(word: Catena) ?Kind {
    const decoded = Instruction.decode(word) catch return null;
    if (decoded != .cut) return null;
    const called = calledElement(decoded.cut) orelse return null;
    return called.kind;
}

fn calledElement(cut: instruction.Cut) ?Kind.Identity {
    switch (cut.kind) {
        .normal, .keep_requester, .ignore_occupation => {},
        else => return null,
    }
    if (cut.operand.relative or cut.operand.substituted) return null;
    return .ofNumber(std.math.cast(u7, cut.operand.address) orelse return null);
}

/// A word shown as a line of the programming sheet, or in octal when code B
/// cannot express it.
pub const Listed = struct {
    word: Catena,
    /// Relative addresses are shown as line numbers counted from the same origin.
    line: Address,
    /// The element that a directive is for.
    element: ?Kind,

    /// The zones of a line, as `Sheet` reads them.
    const Columns = struct {
        operation: []const u8 = "",
        codes: [2]u8 = "  ".*,
        variable: [5]u8 = "     ".*,
        function: [2]u8 = "  ".*,
    };

    pub fn format(self: Listed, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        const columns = self.translate() catch return writer.print(".word {f}", .{self.word});
        var name: [4]u8 = undefined;
        var line: [13]u8 = undefined;
        var fixed: std.Io.Writer = .fixed(&line);
        fixed.print("{s:>4}{s}{s}{s}", .{
            std.ascii.upperString(&name, columns.operation), columns.codes, columns.variable, columns.function,
        }) catch unreachable;
        try writer.writeAll(std.mem.trimEnd(u8, &line, " "));
    }

    fn translate(self: Listed) NotExpressible!Columns {
        if (self.word.isBlank()) return .{};
        switch (Instruction.decode(self.word) catch return error.NotExpressible) {
            .branch => |branch| return self.withOperand(.{ .operation = conditionName(branch.condition) }, branch.operand),
            .central => |central| {
                const columns: Columns = .{ .operation = try tagOf(central.operation) };
                return switch (central.operation) {
                    .sq, .si => columns,
                    else => self.withOperand(columns, central.operand),
                };
            },
            .register => |register| return self.withOperand(.{
                .operation = @tagName(register.operation),
                .codes = .{ digit(register.register), ' ' },
            }, register.operand),
            .cut => |cut| return self.translateCut(cut),
            .directive => |directive| return self.translateDirective(directive.characteristic),
        }
    }

    fn translateCut(self: Listed, cut: instruction.Cut) NotExpressible!Columns {
        const awaited: u8 = if (cut.awaited == 0) ' ' else digit(cut.awaited);
        switch (cut.kind) {
            .protect => return self.withOperand(.{ .operation = "prot", .codes = .{ awaited, ' ' } }, cut.operand),
            .release => return self.withOperand(.{ .operation = "libe", .codes = .{ awaited, ' ' } }, cut.operand),
            .simu => return self.withOperand(.{ .operation = "simu", .codes = .{ awaited, ' ' } }, cut.operand),
            .stop => return .{ .operation = "stop" },
            .normal, .keep_requester, .ignore_occupation => {
                const called = calledElement(cut) orelse return error.NotExpressible;
                const code: u8 = switch (cut.kind) {
                    .keep_requester => 'A',
                    .ignore_occupation => 'B',
                    else => awaited,
                };
                return .{
                    .operation = @tagName(called.kind),
                    .codes = .{ code, ' ' },
                    .variable = if (called.index == 0) "     ".* else number(called.index),
                };
            },
            _ => return error.NotExpressible,
        }
    }

    fn translateDirective(self: Listed, characteristic: u20) NotExpressible!Columns {
        switch (self.element orelse return error.NotExpressible) {
            .arit => return arithmeticColumns(@bitCast(characteristic)),
            .logi => {
                const directive: logic.Directive = @bitCast(characteristic);
                const length = pairOf(directive.length);
                return .{
                    .operation = try tagOf(directive.operation),
                    .variable = length ++ "  ".* ++ .{selectorLetter(directive.selector, 'L')},
                };
            },
            .trad => {
                const directive: transcoder.Directive = @bitCast(characteristic);
                var columns: Columns = .{ .operation = try tagOf(directive.operation) };
                if (directive.operation == .gmi) columns.codes[0] = if (directive.right_half) 'D' else 'G';
                if (directive.operation.isPhase()) columns.codes = .{ switch (directive.standard) {
                    .none => ' ',
                    .programmed => 'P',
                    .normalised => 'N',
                    _ => return error.NotExpressible,
                }, if (directive.plus_punched) 'S' else ' ' };
                if (directive.operation.usesCards()) columns.variable[0..2].* = pairOf(@as(u5, directive.quarter) + 1);
                return columns;
            },
            .comp => {
                const parts: OperandDirective = @bitCast(characteristic);
                const operation: comparator.Operation = @fromBackingInt(@intCast(parts.code));
                const name = try tagOf(operation);
                const code: u8 = if (name.len > 3) name[3] else ' ';
                return self.withOperand(.{ .operation = name[0..3], .codes = .{ code, ' ' } }, parts.operand);
            },
            .tamb => {
                const parts: OperandDirective = @bitCast(characteristic);
                const operation: drum.Operation = @fromBackingInt(@intCast(parts.code));
                const columns: Columns = .{ .operation = try tagOf(operation) };
                if (operation != .dao or parts.operand.relative or parts.operand.substituted) {
                    return self.withOperand(columns, parts.operand);
                }
                const location: drum.Location = @bitCast(parts.operand.address);
                if (!location.exists()) return error.NotExpressible;
                return self.withOperand(columns, .{ .address = location.toIndex() });
            },
            .pupi => {
                const parts: OperandDirective = @bitCast(characteristic);
                const operation: desk.Operation = @fromBackingInt(parts.code);
                if (operation == .com) return .{ .operation = "com" };
                const name = try tagOf(operation);
                const code: u8 = if (name.len > 3) std.ascii.toUpper(name[3]) else ' ';
                return self.withOperand(.{ .operation = name[0..3], .codes = .{ code, ' ' } }, parts.operand);
            },
            .impr => {
                const parts: OperandDirective = @bitCast(characteristic);
                const operation: printer.Operation = @fromBackingInt(parts.code);
                const columns: Columns = .{ .operation = try tagOf(operation) };
                return if (operation.hasLength()) self.withOperand(columns, parts.operand) else columns;
            },
            .deru => {
                const parts: OperandDirective = @bitCast(characteristic);
                const operation: tape_selector.Operation = @fromBackingInt(parts.code);
                if (operation != .execute) return self.withOperand(.{ .operation = @tagName(operation) }, parts.operand);
                const execution: tape_selector.Execution = @fromBackingInt(parts.operand.address);
                return .{ .operation = try tagOf(execution) };
            },
            else => return error.NotExpressible,
        }
    }

    fn arithmeticColumns(directive: arithmetic.Directive) NotExpressible!Columns {
        const uses = directive.operation.zones();
        var columns: Columns = .{ .operation = try tagOf(directive.operation) };
        columns.codes[1] = if (directive.isDouble()) 'D' else ' ';
        switch (uses.form) {
            .none => {},
            .power => columns.variable[0..2].* = pairOf(@backingInt(directive.form)),
            .point => switch (directive.form) {
                .normalised => columns.codes[0] = 'N',
                .rounded => columns.codes[0] = 'A',
                _ => |places| {
                    if (@backingInt(places) > 10) return error.NotExpressible;
                    columns.codes[0] = 'P';
                    columns.variable[0..2].* = pairOf(@backingInt(places));
                },
            },
        }
        if (uses.first) columns.variable[2] = selectorLetter(directive.first, 'P');
        if (uses.second) columns.variable[3] = selectorLetter(.{
            .register = directive.second.register,
            .held = directive.second.held,
        }, null);
        if (uses.result) columns.variable[4] = selectorLetter(directive.result, 'P');
        return columns;
    }

    fn withOperand(self: Listed, columns: Columns, operand: Operand) Columns {
        var result = columns;
        result.variable = number(operand.located(self.line));
        if (operand.relative) result.function[0] = 'R';
        if (operand.substituted) result.function[1] = 'S';
        return result;
    }

    fn number(value: Address) [5]u8 {
        var digits: [5]u8 = undefined;
        _ = std.fmt.bufPrint(&digits, "{d:>5}", .{value}) catch unreachable;
        return digits;
    }

    fn pairOf(value: u5) [2]u8 {
        return .{ '0' + @as(u8, value / 10), '0' + @as(u8, value % 10) };
    }

    fn digit(value: u2) u8 {
        return '0' + @as(u8, value);
    }

    fn selectorLetter(chosen: Selector, internal: ?u8) u8 {
        if (chosen.internal) return internal orelse ' ';
        return if (chosen.held) assembler.held_letters[chosen.register] else digit(chosen.register);
    }

    fn tagOf(value: anytype) NotExpressible![]const u8 {
        return std.enums.tagName(@TypeOf(value), value) orelse error.NotExpressible;
    }
};

/// The 32 branch names, "00" to "31".
fn conditionName(condition: instruction.Condition) []const u8 {
    const names = comptime blk: {
        var table: [32][2]u8 = undefined;
        for (&table, 0..) |*name, value| name.* = Listed.pairOf(value);
        break :blk table;
    };
    return &names[@backingInt(condition)];
}

test "translating to code A and back" {
    const Case = struct { ?Kind, []const []const u8 };
    const cases = [_]Case{
        .{ null, &.{ "", "ARIT", "TAMB      2", "TAMBB     2", "LOGI2", "PROT   1000", "LIBE   1000 S", "SIMU3   200R", "STOP" } },
        .{ null, &.{ "   G0  2545", "   R3    22RS", "  00      5", "  31     10R", "  24    100 S" } },
        .{ null, &.{ "  TB   1025", "  SQ", "  SI", "  AB    100 S" } },
        .{ .arit, &.{ " ADDP 020ZP", " SOUND  1ZU", " DIVN   01P", " TERN   P 2", " MPD  15P P", " ISI    0 0", " CAL    01", " ARR      D" } },
        .{ .logi, &.{ " TCK  10  U", " CBL  24  L" } },
        .{ .comp, &.{ " CMP2   255", " CDB      6", " TRR1     5 S" } },
        .{ .trad, &.{ " GMID", " CATPS01", " CAM  04", " TIPN", " MVM", " RCL", " FIN" } },
        .{ .tamb, &.{ " DAO  14832", " DAO    100 S", " TTR      5" } },
        .{ .pupi, &.{ " LIR      5", " LIRN     2", " LIRB   100 S", " TAP     18", " TAPN     2", " TAPB     1", " VOY     23", " COM" } },
        .{ .impr, &.{ " SDF     12", " IMP    100 S", " DMI", " DMF" } },
        .{ .deru, &.{ " ECR      5", " LAV    100 S", " MAI     48", " TRA", " SAU", " ECM" } },
    };
    const line = 7;
    for (cases) |case| {
        const element, const sheets = case;
        for (sheets) |sheet| {
            var translator: assembler.Assembler = .{ .memory_base = 0, .element = element };
            var preceding: [line]Catena = @splat(.blank);
            translator.words = .fromOwnedSlice(&preceding);
            const word = try translator.translate(.init(sheet));
            try std.testing.expectFmt(sheet, "{f}", .{Listed{ .word = word, .line = line, .element = element }});
        }
    }
}
