//! Code B, Bull's symbolic language: one line per word, in the fixed columns of
//! the programming sheet [cours p.47-52, plate 6, instructions_fr p.1-5].
//!
//!     columns  1-4  T.O.  type of operation, set to the right
//!              5-6  C.C.  complementary codes
//!              7-11 X     free variable, set to the right
//!             12-13 F.A.  R relative or M working memory, then S substitution
//!               14-       observations, ignored
//!
//! Lines starting with "." are additions of ours: `.origin N` places the program,
//! `.memory N` reserves N working memories, `.word N` gives a word in octal,
//! `.number N P` gives a decimal number with P places, `.cliche MA TL 20 RP` gives
//! transcoder clichés, four to a word, and `.text WORDS` gives characters, four to a
//! word. "*" starts a comment.

const std = @import("std");
const catena = @import("../word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const Number = @import("../word/decimal.zig").Number;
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
const transcoder = @import("../units/transcoder.zig");
const printer = @import("../units/printer.zig");
const desk = @import("../units/desk.zig");
const cliche = @import("../units/cliche.zig");
const character = @import("../word/character.zig");
const tape_selector = @import("../units/tape_selector.zig");

pub const Program = struct {
    origin: Address,
    words: []const Catena,

    pub fn deinit(self: Program, gpa: std.mem.Allocator) void {
        gpa.free(self.words);
    }
};

/// Where translation stopped.
pub const Diagnostic = struct { line: usize = 0 };

pub const Error = error{
    UnknownOperation,
    UnknownDirective,
    DirectiveWithoutElement,
    BadComplementaryCode,
    BadVariable,
    BadAddressFunction,
    NoSuchElement,
    NoSuchLocation,
    ProgramTooLong,
    Overflow,
    BadCliche,
    UnknownCharacter,
    OutOfMemory,
};

/// Every line is a word, even an empty one, except the newline that ends the file.
pub fn assemble(gpa: std.mem.Allocator, text: []const u8, diagnostic: *Diagnostic) Error!Program {
    const source = std.mem.cutSuffix(u8, text, "\n") orelse text;
    var assembler: Assembler = .{ .memory_base = try countWords(source, diagnostic) };
    errdefer assembler.words.deinit(gpa);
    var lines = std.mem.splitScalar(u8, source, '\n');
    diagnostic.line = 0;
    while (lines.next()) |raw| {
        diagnostic.line += 1;
        switch (Line.parse(raw)) {
            .blank => {},
            .pseudo => |pseudo| try assembler.pseudo(gpa, pseudo),
            .sheet => |sheet| try assembler.words.append(gpa, try assembler.translate(sheet)),
        }
    }
    try assembler.words.appendNTimes(gpa, .blank, assembler.memory_count);
    if (@as(usize, assembler.origin) + assembler.words.items.len > std.math.maxInt(Address) + 1) return error.ProgramTooLong;
    return .{ .origin = assembler.origin, .words = try assembler.words.toOwnedSlice(gpa) };
}

/// Working memories follow the last line, so its number must be known first
/// [cours p.49].
fn countWords(source: []const u8, diagnostic: *Diagnostic) Error!Address {
    var count: usize = 0;
    var lines = std.mem.splitScalar(u8, source, '\n');
    diagnostic.line = 0;
    while (lines.next()) |raw| {
        diagnostic.line += 1;
        count += switch (Line.parse(raw)) {
            .blank => 0,
            .pseudo => |pseudo| try pseudo.size(),
            .sheet => 1,
        };
    }
    return std.math.cast(Address, count) orelse error.ProgramTooLong;
}

const Line = union(enum) {
    blank,
    pseudo: Pseudo,
    sheet: Sheet,

    fn parse(raw: []const u8) Line {
        const text = std.mem.trimEnd(u8, raw, " \t\r");
        if (std.mem.startsWith(u8, text, "*")) return .blank;
        if (std.mem.startsWith(u8, text, ".")) return .{ .pseudo = .{ .words = std.mem.tokenizeScalar(u8, text[1..], ' ') } };
        // An empty line of the sheet is a blank word, needed after every cut.
        return .{ .sheet = .init(text) };
    }
};

const Pseudo = struct {
    words: std.mem.TokenIterator(u8, .scalar),

    const Name = enum { origin, memory, word, number, cliche, text };

    fn name(self: *Pseudo) Error!Name {
        return std.meta.stringToEnum(Name, self.words.next() orelse "") orelse error.UnknownOperation;
    }

    fn size(self: Pseudo) Error!usize {
        var copy = self;
        return switch (try copy.name()) {
            .origin, .memory => 0,
            .word => 1,
            .number => 2,
            .cliche => blk: {
                var cells: usize = 0;
                while (copy.words.next()) |_| cells += 1;
                break :blk std.math.divCeil(usize, cells, character.per_word) catch unreachable;
            },
            .text => std.math.divCeil(
                usize,
                std.unicode.utf8CountCodepoints(copy.words.rest()) catch return error.UnknownCharacter,
                character.per_word,
            ) catch unreachable,
        };
    }

    fn argument(self: *Pseudo, comptime Integer: type, base: u8) Error!Integer {
        return std.fmt.parseInt(Integer, self.words.next() orelse "", base) catch error.BadVariable;
    }
};

/// The zones of one line, blanks removed.
pub const Sheet = struct {
    operation: []const u8,
    /// Always two characters.
    codes: [2]u8,
    /// Always five characters.
    variable: [5]u8,
    function: [2]u8,

    pub fn init(text: []const u8) Sheet {
        var columns: [13]u8 = @splat(' ');
        const used = @min(text.len, columns.len);
        @memcpy(columns[0..used], text[0..used]);
        return .{
            .operation = std.mem.trim(u8, text[0..@min(text.len, 4)], " "),
            .codes = columns[4..6].*,
            .variable = columns[6..11].*,
            .function = columns[11..13].*,
        };
    }

    fn number(self: *const Sheet) Error!Address {
        const digits = std.mem.trim(u8, &self.variable, " ");
        if (digits.len == 0) return 0;
        return std.fmt.parseInt(Address, digits, 10) catch error.BadVariable;
    }

    /// The first two columns of X, used apart by some units.
    fn pair(self: *const Sheet) Error!?u5 {
        const digits = std.mem.trim(u8, self.variable[0..2], " ");
        if (digits.len == 0) return null;
        return std.fmt.parseInt(u5, digits, 10) catch error.BadVariable;
    }

    fn hasFunction(self: Sheet) bool {
        return !std.mem.eql(u8, &self.function, "  ");
    }
};

pub const Assembler = struct {
    origin: Address = 0,
    words: std.ArrayList(Catena) = .empty,
    /// Line number of working memory 0.
    memory_base: Address,
    memory_count: Address = 0,
    /// Family named by the last cut above, which gives directives their meaning.
    element: ?Kind = null,

    fn pseudo(self: *Assembler, gpa: std.mem.Allocator, line: Pseudo) Error!void {
        var arguments = line;
        switch (try arguments.name()) {
            .origin => self.origin = try arguments.argument(Address, 10),
            .memory => self.memory_count = try arguments.argument(Address, 10),
            .word => try self.words.append(gpa, .fromInt(try arguments.argument(u24, 8))),
            .number => {
                const value = try arguments.argument(i64, 10);
                const places = try arguments.argument(u4, 10);
                if (places > 10) return error.BadVariable;
                try self.words.appendSlice(gpa, &(try Number.fixed(value, places)).encode());
            },
            .cliche => {
                var codes: [character.per_word]character.Code = @splat(0);
                var filled: usize = 0;
                while (arguments.words.next()) |cell| {
                    codes[filled % codes.len] = try cliche.translate(cell);
                    filled += 1;
                    if (filled % codes.len == 0) try self.flushCodes(gpa, &codes);
                }
                if (filled % codes.len != 0) try self.flushCodes(gpa, &codes);
            },
            .text => {
                var codes: [character.per_word]character.Code = @splat(character.space);
                var filled: usize = 0;
                var graphics = (std.unicode.Utf8View.init(arguments.words.rest()) catch return error.UnknownCharacter).iterator();
                while (graphics.nextCodepoint()) |graphic| {
                    codes[filled % codes.len] = character.codeOf(graphic) orelse return error.UnknownCharacter;
                    filled += 1;
                    if (filled % codes.len == 0) try self.flushCodes(gpa, &codes);
                }
                if (filled % codes.len != 0) try self.flushCodes(gpa, &codes);
            },
        }
    }

    /// Appends four characters or clichés as a word and starts the next blank.
    fn flushCodes(self: *Assembler, gpa: std.mem.Allocator, codes: *[character.per_word]character.Code) Error!void {
        try self.words.append(gpa, character.pack(codes.*));
        codes.* = @splat(0);
    }

    /// The length of the operation zone tells the family apart [cours p.47].
    pub fn translate(self: *Assembler, sheet: Sheet) Error!Catena {
        var buffer: [4]u8 = undefined;
        const name = std.ascii.lowerString(&buffer, sheet.operation);
        const translated: Instruction = switch (name.len) {
            0 => return self.blankWord(sheet),
            1 => .{ .register = .{
                .operation = std.meta.stringToEnum(instruction.AddressOperation, name) orelse return error.UnknownOperation,
                .register = try registerNumber(sheet.codes[0]),
                .operand = try self.operand(sheet),
            } },
            2 => if (std.fmt.parseInt(u5, name, 10)) |condition| .{ .branch = .{
                .condition = @fromBackingInt(@intCast(condition)),
                .operand = try self.operand(sheet),
            } } else |_| .{ .central = .{
                .operation = std.meta.stringToEnum(instruction.CentralOperation, name) orelse return error.UnknownOperation,
                .operand = try self.operand(sheet),
            } },
            3 => .{ .directive = .{ .characteristic = try self.directive(name, sheet) } },
            else => .{ .cut = try self.cut(name, sheet) },
        };
        return translated.encode();
    }

    /// The course writes the number of extra calls in X of the blank word after a
    /// cut; the later tables put it in the cut itself (`join-count`). A number
    /// here is therefore moved up into the cut.
    fn blankWord(self: *Assembler, sheet: Sheet) Error!Catena {
        const awaited = std.math.cast(u2, try sheet.number()) orelse return error.BadVariable;
        if (awaited == 0) return .blank;
        if (self.words.items.len == 0) return error.BadVariable;
        const previous = &self.words.items[self.words.items.len - 1];
        var before = Instruction.decode(previous.*) catch return error.BadVariable;
        if (before != .cut) return error.BadVariable;
        before.cut.awaited = awaited;
        previous.* = before.encode();
        return .blank;
    }

    fn cut(self: *Assembler, name: []const u8, sheet: Sheet) Error!instruction.Cut {
        const Special = enum { prot, libe, lide, simu, stop };
        if (std.meta.stringToEnum(Special, name)) |special| return .{
            .kind = switch (special) {
                .prot => .protect,
                // The course prints LIDE, the later tables LIBE (`release-name`).
                .libe, .lide => .release,
                .simu => .simu,
                .stop => .stop,
            },
            .awaited = try awaitedCalls(sheet.codes[0]),
            .operand = if (special == .stop) .{} else try self.operand(sheet),
        };

        const kind = std.meta.stringToEnum(Kind, name) orelse return error.UnknownOperation;
        self.element = kind;
        return .{
            .kind = switch (sheet.codes[0]) {
                'A' => .keep_requester,
                'B' => .ignore_occupation,
                else => .normal,
            },
            .awaited = switch (sheet.codes[0]) {
                'A', 'B' => 0,
                else => |code| try awaitedCalls(code),
            },
            .operand = if (sheet.hasFunction()) try self.operand(sheet) else .{
                .address = try kind.number(std.math.cast(u7, try sheet.number()) orelse return error.NoSuchElement),
            },
        };
    }

    fn directive(self: *const Assembler, name: []const u8, sheet: Sheet) Error!u20 {
        const element = self.element orelse return error.DirectiveWithoutElement;
        // These have no free variable, so no address function [cours p.68, p.96, p.111].
        if ((element == .arit or element == .logi or element == .trad) and sheet.hasFunction()) return error.BadAddressFunction;
        return switch (element) {
            .arit => @bitCast(try arithmeticDirective(name, sheet)),
            .logi => @bitCast(try logicDirective(name, sheet)),
            .trad => @bitCast(try transcoderDirective(name, sheet)),
            .comp => self.operandDirective(try comparatorOperation(name, sheet), sheet),
            .tamb => self.drumDirective(name, sheet),
            .deru => self.tapeDirective(name, sheet),
            .impr => self.printerDirective(name, sheet),
            .pupi => self.deskDirective(name, sheet),
            else => error.UnknownDirective,
        };
    }

    fn deskDirective(self: *const Assembler, name: []const u8, sheet: Sheet) Error!u20 {
        const operation = try deskOperation(name, sheet);
        if (operation == .com) {
            if (try sheet.number() != 0) return error.BadVariable;
            if (sheet.hasFunction()) return error.BadAddressFunction;
        }
        return self.operandDirective(operation, sheet);
    }

    fn operandDirective(self: *const Assembler, operation: anytype, sheet: Sheet) Error!u20 {
        return @bitCast(OperandDirective{ .operand = try self.operand(sheet), .code = @backingInt(operation) });
    }

    /// The translator converts drum addresses from code B to code A. An address
    /// function refers to core, so it is left alone [cours p.154].
    fn drumDirective(self: *const Assembler, name: []const u8, sheet: Sheet) Error!u20 {
        const operation = std.meta.stringToEnum(drum.Operation, name) orelse return error.UnknownDirective;
        if (operation != .dao or sheet.hasFunction()) return self.operandDirective(operation, sheet);
        const location: drum.Location = try .fromIndex(try sheet.number());
        return @bitCast(OperandDirective{ .operand = .{ .address = @bitCast(location) }, .code = @backingInt(operation) });
    }

    /// Only directives that name a drive have a free variable [cours p.146-147].
    fn tapeDirective(self: *const Assembler, name: []const u8, sheet: Sheet) Error!u20 {
        if (std.meta.stringToEnum(tape_selector.Execution, name)) |execution| {
            if (try sheet.number() != 0) return error.BadVariable;
            if (sheet.hasFunction()) return error.BadAddressFunction;
            return @bitCast(OperandDirective{
                .operand = .{ .address = @backingInt(execution) },
                .code = @backingInt(tape_selector.Operation.execute),
            });
        }
        return self.operandDirective(std.meta.stringToEnum(tape_selector.Operation, name) orelse return error.UnknownDirective, sheet);
    }

    /// [cours p.134]
    fn printerDirective(self: *const Assembler, name: []const u8, sheet: Sheet) Error!u20 {
        const operation = std.meta.stringToEnum(printer.Operation, name) orelse return error.UnknownDirective;
        if (!operation.hasLength() and try sheet.number() != 0) return error.BadVariable;
        return self.operandDirective(operation, sheet);
    }

    /// Line numbers become distances from the current line [cours p.48-49].
    fn operand(self: *const Assembler, sheet: Sheet) Error!Operand {
        const value = try sheet.number();
        const line: Address = std.math.cast(Address, self.words.items.len) orelse return error.ProgramTooLong;
        const substituted = switch (sheet.function[1]) {
            ' ' => false,
            'S' => true,
            else => return error.BadAddressFunction,
        };
        return switch (sheet.function[0]) {
            ' ' => .{ .address = value, .substituted = substituted },
            'R' => .{ .address = value -% line, .relative = true, .substituted = substituted },
            'M' => .{ .address = self.memory_base +% value -% line, .relative = true, .substituted = substituted },
            else => error.BadAddressFunction,
        };
    }
};

fn awaitedCalls(code: u8) Error!u2 {
    return switch (code) {
        ' ' => 0,
        '1'...'3' => @intCast(code - '0'),
        else => error.BadComplementaryCode,
    };
}

fn registerNumber(code: u8) Error!u2 {
    return switch (code) {
        '0'...'3' => @intCast(code - '0'),
        else => error.BadComplementaryCode,
    };
}

/// Letters for registers that keep their value.
pub const held_letters = "ZUDT";

/// 0 to 3, or Z U D T (zéro, un, deux, trois) to keep the register's value, or
/// the letter of the unit's own register [cours p.69, p.112].
fn selector(code: u8, internal: ?u8) Error!Selector {
    if (code == internal) return .{ .internal = true };
    if (std.mem.findScalar(u8, held_letters, code)) |register| return .{ .register = @intCast(register), .held = true };
    return .{ .register = registerNumber(code) catch return error.BadVariable };
}

/// X is V (two columns), O1, O2, R [cours p.67-69, instructions_fr p.2].
fn arithmeticDirective(name: []const u8, sheet: Sheet) Error!arithmetic.Directive {
    const operation = std.meta.stringToEnum(arithmetic.Operation, name) orelse return error.UnknownDirective;
    const uses = operation.zones();
    const own_register = 'P';
    const first, const second, const result = sheet.variable[2..5].*;
    var translated: arithmetic.Directive = .{ .operation = operation };
    switch (uses.form) {
        .none => {},
        .power => translated.form = .point(std.math.cast(u4, try sheet.pair() orelse 0) orelse return error.BadVariable),
        .point => translated.form = switch (sheet.codes[0]) {
            'P' => blk: {
                const places = try sheet.pair() orelse 0;
                if (places > 10) return error.BadVariable;
                break :blk .point(@intCast(places));
            },
            'N' => .normalised,
            'A' => .rounded,
            else => return error.BadComplementaryCode,
        },
    }
    if (uses.first) translated.first = try selector(first, own_register);
    if (uses.second) translated.second = try selector(second, null);
    if (uses.result) translated.result = try selector(result, own_register);
    switch (sheet.codes[1]) {
        ' ' => {},
        'D' => {
            // Double capacity needs a register that keeps its value [cours p.69].
            if (!translated.result.held) return error.BadVariable;
            translated.second.internal = true;
        },
        else => return error.BadComplementaryCode,
    }
    return translated;
}

/// X is l (two columns), two unused, R [cours p.111, instructions_fr p.4].
fn logicDirective(name: []const u8, sheet: Sheet) Error!logic.Directive {
    const result = sheet.variable[4];
    return .{
        .operation = std.meta.stringToEnum(logic.Operation, name) orelse return error.UnknownDirective,
        .length = try sheet.pair() orelse 0,
        .selector = try selector(if (result == ' ') 'L' else result, 'L'),
    };
}

/// C.C. is the standard form and S for punched plus signs, V the quarter of the
/// matrix [cours p.96-97, instructions_fr p.3].
fn transcoderDirective(name: []const u8, sheet: Sheet) Error!transcoder.Directive {
    const operation = std.meta.stringToEnum(transcoder.Operation, name) orelse return error.UnknownDirective;
    var translated: transcoder.Directive = .{ .operation = operation };
    if (operation == .gmi) {
        translated.right_half = switch (sheet.codes[0]) {
            'G' => false,
            'D' => true,
            else => return error.BadComplementaryCode,
        };
    } else if (operation.isPhase()) {
        translated.standard = switch (sheet.codes[0]) {
            ' ' => .none,
            'P' => .programmed,
            'N' => .normalised,
            else => return error.BadComplementaryCode,
        };
        translated.plus_punched = sheet.codes[1] == 'S';
        if (operation.usesCards()) {
            const quarter = try sheet.pair() orelse return error.BadVariable;
            if (quarter < 1 or quarter > 4) return error.BadVariable;
            translated.quarter = @intCast(quarter - 1);
        }
    }
    const allowed: []const u8 = if (operation.usesCards()) " S" else " ";
    if (std.mem.findScalar(u8, allowed, sheet.codes[1]) == null) return error.BadComplementaryCode;
    if (!operation.isPhase() and operation != .gmi and sheet.codes[0] != ' ') return error.BadComplementaryCode;
    return translated;
}

/// The second operand's register number is in C.C. [cours p.76].
fn comparatorOperation(name: []const u8, sheet: Sheet) Error!comparator.Operation {
    const Name = enum { cmp, cdb, efl, trr };
    return switch (std.meta.stringToEnum(Name, name) orelse return error.UnknownDirective) {
        .cdb => .cdb,
        .efl => .efl,
        .cmp => switch (sheet.codes[0]) {
            '1' => .cmp1,
            '2' => .cmp2,
            else => error.BadComplementaryCode,
        },
        .trr => switch (sheet.codes[0]) {
            '1' => .trr1,
            '2' => .trr2,
            else => error.BadComplementaryCode,
        },
    };
}

/// The code of the conversation is in C.C. (`desk-directives`).
fn deskOperation(name: []const u8, sheet: Sheet) Error!desk.Operation {
    const Name = enum { lir, tap, voy, com };
    const code = std.mem.findScalar(u8, " NB", sheet.codes[0]) orelse return error.BadComplementaryCode;
    return switch (std.meta.stringToEnum(Name, name) orelse return error.UnknownDirective) {
        .lir => ([_]desk.Operation{ .lir, .lirn, .lirb })[code],
        .tap => ([_]desk.Operation{ .tap, .tapn, .tapb })[code],
        .voy => if (code == 0) .voy else error.BadComplementaryCode,
        .com => if (code == 0) .com else error.BadComplementaryCode,
    };
}

fn expectTranslation(expected: Instruction, line: []const u8, element: ?Kind) !void {
    var assembler: Assembler = .{ .memory_base = 39, .element = element };
    try std.testing.expectEqual(expected.encode(), try assembler.translate(.init(line)));
}

test "sheet lines" {
    try expectTranslation(.{ .register = .{ .operation = .g, .register = 0, .operand = .{ .address = 2545 } } }, "   G0  2545", null);
    try expectTranslation(.{ .branch = .{ .condition = .always, .operand = .{ .address = 20, .relative = true } } }, "  31     20R", null);
    try expectTranslation(.{ .cut = .{ .kind = .normal, .operand = .{ .address = 102 } } }, "TAMB      2", null);
    try expectTranslation(.{ .cut = .{ .kind = .simu, .awaited = 2, .operand = .{ .address = 200 } } }, "SIMU2   200", null);
}

test "a directive means nothing before a cut" {
    var assembler: Assembler = .{ .memory_base = 0 };
    try std.testing.expectError(error.DirectiveWithoutElement, assembler.translate(.init(" TRT      5")));
}

test "a line one column too wide is refused" {
    var assembler: Assembler = .{ .memory_base = 0, .element = .arit };
    try std.testing.expectError(error.BadAddressFunction, assembler.translate(.init(" ADDP  020ZP")));
}

test "working memory 3 seen from line 20 of 39 [cours p.49]" {
    var assembler: Assembler = .{ .memory_base = 39 };
    var lines: [20]Catena = @splat(.blank);
    assembler.words = .fromOwnedSlice(&lines);
    try std.testing.expectEqual(
        Operand{ .address = 22, .relative = true, .substituted = true },
        try assembler.operand(.init("   G0     3MS")),
    );
}

test "a count on the blank line moves into the cut above" {
    var diagnostic: Diagnostic = .{};
    const program = try assemble(std.testing.allocator, "ARIT\n          2\n", &diagnostic);
    defer program.deinit(std.testing.allocator);
    try std.testing.expectEqual(2, (try Instruction.decode(program.words[0])).cut.awaited);
    try std.testing.expect(program.words[1].isBlank());
}
