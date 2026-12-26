//! Code A shown as code B, in the columns of the programming sheet.

const std = @import("std");
const catena = @import("../word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const instruction = @import("../word/instruction.zig");
const Instruction = instruction.Instruction;
const Kind = @import("../units/catalogue.zig").Kind;
const sheet_module = @import("sheet.zig");
const NotExpressible = sheet_module.NotExpressible;
const Sheet = sheet_module.Sheet;
const digit = sheet_module.digit;

/// The family that a cut calls, which gives the directives after it their meaning.
pub fn elementAfter(word: Catena) ?Kind {
    const decoded = Instruction.decode(word);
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
    return Kind.identityOf(std.math.cast(u7, cut.operand.address) orelse return null);
}

/// A word shown as a line of the programming sheet, or in octal when code B
/// cannot express it.
pub const Listed = struct {
    word: Catena,
    /// Relative addresses are shown as line numbers counted from the same origin.
    line: Address,
    /// The element that a directive is for.
    element: ?Kind,

    pub fn format(self: Listed, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        const sheet = self.translate() catch return writer.print(".word {f}", .{self.word});
        try sheet.format(writer);
    }

    fn translate(self: Listed) NotExpressible!Sheet {
        if (self.word.isBlank()) return .{};
        switch (Instruction.decode(self.word)) {
            .branch => |branch| return Sheet.named(conditionName(branch.condition)).withOperand(branch.operand, self.line),
            .central => |central| {
                const sheet: Sheet = try .of(central.operation);
                return switch (central.operation) {
                    .sq, .si => sheet,
                    else => sheet.withOperand(central.operand, self.line),
                };
            },
            .register => |register| {
                var sheet: Sheet = .named(@tagName(register.operation));
                sheet.codes[0] = digit(register.register);
                return sheet.withOperand(register.operand, self.line);
            },
            .cut => |cut| return self.translateCut(cut),
            .directive => |directive| return (self.element orelse return error.NotExpressible).list(directive, self.line),
        }
    }

    fn translateCut(self: Listed, cut: instruction.Cut) NotExpressible!Sheet {
        const awaited: u8 = if (cut.awaited == 0) ' ' else digit(cut.awaited);
        const name = switch (cut.kind) {
            .protect => "prot",
            .release => "libe",
            .simu => "simu",
            .stop => return .named("stop"),
            .normal, .keep_requester, .ignore_occupation => {
                const called = calledElement(cut) orelse return error.NotExpressible;
                var sheet: Sheet = .named(@tagName(called.kind));
                sheet.codes[0] = switch (cut.kind) {
                    .keep_requester => 'A',
                    .ignore_occupation => 'B',
                    else => awaited,
                };
                if (called.index > 0) sheet.setNumber(called.index);
                return sheet;
            },
            _ => return error.NotExpressible,
        };
        var sheet: Sheet = .named(name);
        sheet.codes[0] = awaited;
        return sheet.withOperand(cut.operand, self.line);
    }
};

/// The 32 branch names, "00" to "31".
fn conditionName(condition: instruction.Condition) []const u8 {
    const names = comptime blk: {
        var table: [32][2]u8 = undefined;
        for (&table, 0..) |*name, value| name.* = sheet_module.pairOf(value);
        break :blk table;
    };
    return &names[@backingInt(condition)];
}

test "translating to code A and back" {
    const assembler = @import("assembler.zig");
    const Case = struct { ?Kind, []const []const u8 };
    const cases = [_]Case{
        .{ null, &.{ "", "ARIT", "TAMB      2", "TAMBB     2", "LOGI2", "PROT   1000", "LIBE   1000 S", "SIMU3   200R", "STOP" } },
        .{ null, &.{ "   G0  2545", "   R3    22RS", "  00      5", "  31     10R", "  24    100 S" } },
        .{ null, &.{ "  TB   1025", "  SQ", "  SI", "  AB    100 S" } },
        .{ .arit, &.{ " ADDP 020ZP", " SOUND  1ZU", " DIVN   01P", " TERN   P 2", " MPD  15P P", " ISI    0 0", " CAL    01", " ARR      D" } },
        .{ .logi, &.{ " TCK  10  U", " CBL  24  L" } },
        .{ .comp, &.{ " CMP2   255", " CDB      6", " TRR1     5 S" } },
        .{ .trad, &.{ " GMID", " CATPS01", " CAM  04", " BPTN 09", " TBPP 01", " TIPN", " MVM", " RCL", " RCLGE", " RCLGS", " FIN", " FINR" } },
        .{ .lect, &.{ " SCL 1", " LECM1", " LECB1", " APIB2", " DMI", " DMF" } },
        .{ .pect, &.{ " SCP 2", " PERM1", " PERM2", " PERP", " APIM2", " APIP" } },
        .{ .tamb, &.{ " DAO  14832", " DAO    100 S", " TTR      5" } },
        .{ .pupi, &.{ " LIR      5", " LIRN     2", " LIRB   100 S", " TAP     18", " TAPN     2", " TAPB     1", " VOY     23", " COM" } },
        .{ .impr, &.{ " SDF     12", " IMP    100 S", " DMI", " DMF" } },
        .{ .leba, &.{ " LIR     30", " LIR    100 S", " DMN", " DMI" } },
        .{ .peba, &.{ " PBA     30", " DMN", " DMI" } },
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

test "one unit has directives with an operand and without [cours p.146-147]" {
    const Case = struct { Kind, []const u8, bool };
    const cases = [_]Case{
        .{ .deru, " LAV      5", true },  .{ .deru, " TRA", false },
        .{ .impr, " IMP      1", true },  .{ .impr, " DMI", false },
        .{ .arit, " ADDN 0 012", false }, .{ .tamb, " TTR      5", true },
    };
    for (cases) |case| {
        const kind, const text, const has_operand = case;
        var directive = try kind.assemble(&.init(text));
        try std.testing.expectEqual(has_operand, directive.has_operand);
        directive.has_operand = !has_operand;
        try std.testing.expectError(error.NotExpressible, kind.list(directive, 0));
    }
}
