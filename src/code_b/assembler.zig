//! Code B, Bull's symbolic language: one line per word, in the columns of the
//! programming sheet that `sheet.zig` describes, and then observations, which are
//! ignored [cours p.47-52, instructions_fr p.1-5].
//!
//! Lines starting with "." are additions of ours: `.origin N` places the program,
//! `.memory N` reserves N working memories, `.word N` gives a word in octal,
//! `.number N P` gives a decimal number with P places, `.cliche MA TL 20 RP` gives
//! transcoder clichés, four to a word, and `.text WORDS` gives characters, four to a
//! word. `.mic 32 A B C` gives words of a table for the code matrix from memory 32 of
//! its half on, as `matrix_table.zig` explains. "*" starts a comment.
//!
//! A programme is one file: nothing joins subprogrammes written apart
//! (`codes-c-and-d`).

const std = @import("std");
const catena = @import("../word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const Number = @import("../word/decimal.zig").Number;
const instruction = @import("../word/instruction.zig");
const Instruction = instruction.Instruction;
const Kind = @import("../units/catalogue.zig").Kind;
const cliche = @import("../units/cliche.zig");
const character = @import("../word/character.zig");
const matrix_table = @import("matrix_table.zig");
const sheet_module = @import("sheet.zig");
const Sheet = sheet_module.Sheet;

pub const Program = struct {
    origin: Address,
    words: []const Catena,

    pub fn deinit(self: Program, gpa: std.mem.Allocator) void {
        gpa.free(self.words);
    }
};

/// Where translation stopped.
pub const Diagnostic = struct { line: usize = 0 };

pub const Error = sheet_module.Error || error{
    UnknownOperation,
    DirectiveWithoutElement,
    NoSuchElement,
    ProgramTooLong,
    Overflow,
    BadCliche,
    BadMatrixCode,
    UnknownCharacter,
    OutOfMemory,
};

/// Every line is a word, even an empty one, except the newline that ends the file.
pub fn assemble(gpa: std.mem.Allocator, text: []const u8, diagnostic: *Diagnostic) Error!Program {
    // Working memories follow the last line, so the lines are counted first
    // [cours p.49].
    const memory_base = blk: {
        var counting: Assembler = .{ .memory_base = 0 };
        defer counting.words.deinit(gpa);
        try counting.translateLines(gpa, text, diagnostic);
        break :blk try counting.nextLine();
    };
    var assembler: Assembler = .{ .memory_base = memory_base };
    errdefer assembler.words.deinit(gpa);
    try assembler.translateLines(gpa, text, diagnostic);
    try assembler.words.appendNTimes(gpa, .blank, assembler.memory_count);
    if (@as(usize, assembler.origin) + assembler.words.items.len > std.math.maxInt(Address) + 1) return error.ProgramTooLong;
    return .{ .origin = assembler.origin, .words = try assembler.words.toOwnedSlice(gpa) };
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

    const Name = enum { origin, memory, word, number, cliche, mic, text };

    fn name(self: *Pseudo) Error!Name {
        return std.meta.stringToEnum(Name, self.words.next() orelse "") orelse error.UnknownOperation;
    }

    fn argument(self: *Pseudo, comptime Integer: type, base: u8) Error!Integer {
        return std.fmt.parseInt(Integer, self.words.next() orelse "", base) catch error.BadVariable;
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

    fn translateLines(self: *Assembler, gpa: std.mem.Allocator, text: []const u8, diagnostic: *Diagnostic) Error!void {
        var lines = std.mem.splitScalar(u8, std.mem.cutSuffix(u8, text, "\n") orelse text, '\n');
        diagnostic.line = 0;
        while (lines.next()) |raw| {
            diagnostic.line += 1;
            switch (Line.parse(raw)) {
                .blank => {},
                .pseudo => |line| try self.pseudo(gpa, line),
                .sheet => |sheet| try self.words.append(gpa, try self.translate(sheet)),
            }
        }
    }

    fn nextLine(self: *const Assembler) Error!Address {
        return std.math.cast(Address, self.words.items.len) orelse error.ProgramTooLong;
    }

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
            .mic => {
                var address: usize = try arguments.argument(character.Code, 10);
                while (arguments.words.next()) |cell| : (address += 1) {
                    const memory = std.math.cast(character.Code, address) orelse return error.BadVariable;
                    try self.words.append(gpa, try matrix_table.translate(memory, cell));
                }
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
    pub fn translate(self: *Assembler, written: Sheet) Error!Catena {
        var sheet = written;
        sheet.line = try self.nextLine();
        sheet.memory_base = self.memory_base;
        const name = sheet.name();
        const translated: Instruction = switch (name.len) {
            0 => return self.blankWord(sheet),
            1 => .{ .register = .{
                .operation = std.meta.stringToEnum(instruction.AddressOperation, name) orelse return error.UnknownOperation,
                .register = sheet_module.registerNumber(sheet.codes[0]) orelse return error.BadComplementaryCode,
                .operand = try sheet.operand(),
            } },
            2 => if (std.fmt.parseInt(u5, name, 10)) |condition| .{ .branch = .{
                .condition = @fromBackingInt(@intCast(condition)),
                .operand = try sheet.operand(),
            } } else |_| .{ .central = .{
                .operation = std.meta.stringToEnum(instruction.CentralOperation, name) orelse return error.UnknownOperation,
                .operand = try sheet.operand(),
            } },
            3 => .{ .directive = try (self.element orelse return error.DirectiveWithoutElement).assemble(&sheet) },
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
        var before = Instruction.decode(previous.*);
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
            .operand = if (special == .stop) .{} else try sheet.operand(),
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
            .operand = if (sheet.hasFunction()) try sheet.operand() else .{
                .address = try kind.number(std.math.cast(u7, try sheet.number()) orelse return error.NoSuchElement),
            },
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

test "a table for the code matrix counts one word a cell" {
    var diagnostic: Diagnostic = .{};
    const program = try assemble(std.testing.allocator, ".mic 62 A TBN|101\n", &diagnostic);
    defer program.deinit(std.testing.allocator);
    try std.testing.expectEqual(2, program.words.len);
    try std.testing.expectEqual(try matrix_table.translate(63, "TBN|101"), program.words[1]);
    try std.testing.expectError(error.BadVariable, assemble(std.testing.allocator, ".mic 63 A B\n", &diagnostic));
}

test "a count on the blank line moves into the cut above" {
    var diagnostic: Diagnostic = .{};
    const program = try assemble(std.testing.allocator, "ARIT\n          2\n", &diagnostic);
    defer program.deinit(std.testing.allocator);
    try std.testing.expectEqual(2, Instruction.decode(program.words[0]).cut.awaited);
    try std.testing.expect(program.words[1].isBlank());
}
