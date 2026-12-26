//! What the transcoder does to characters, apart from its traffic with core:
//! clichés and words go in, words come out [cours p.79-109].
//!
//! Each step takes one character or one cliché. A step that lacks a word fails
//! without effect and is tried again when the word has come.

const std = @import("std");
const Catena = @import("../word/catena.zig").Catena;
const character = @import("../word/character.zig");
const Code = character.Code;
const Column = character.Column;
const card = @import("../media/card.zig");
const Group = card.Group;
const group_columns = card.group_columns;
const cliche_module = @import("cliche.zig");
const Cliche = cliche_module.Cliche;
const incident = @import("port.zig").incident;

/// Shapes that data can have [cours p.80-84].
pub const Form = enum {
    card,
    /// Each word in whole catenae, ready for the other units.
    processing,
    /// Words packed without regard for catenae.
    storage,
    /// Four characters a word, as the printer takes them.
    print,
};

pub const Standard = enum(u2) {
    none = 0,
    /// The exponent is not written outside.
    programmed = 1,
    /// The exponent is written like the rest.
    normalised = 2,
    _,
};

/// The matrix for the interpretation of codes: 128 memories of two codes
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
    };

    const Memory = struct { codes: [2]Entry };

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

    /// Quarters 1 and 2 are memories 0 to 63, 3 and 4 the others [cours p.94].
    fn select(self: *const CodeMatrix, quarter: u2, code: Code) ?u7 {
        const entry = self.memories[@as(u7, quarter >> 1) << 6 | code].codes[quarter & 1];
        if (entry.special or entry.code_parity != parity(entry.code) or entry.address_parity != parity(code)) return null;
        return entry.code;
    }
};

/// What a phase directive sets up [cours p.96-97].
pub const Phase = struct {
    input: Form,
    output: Form,
    standard: Standard = .none,
    /// On cards, plus signs are punched too.
    plus_punched: bool = false,
    /// Counted from 0.
    quarter: u2 = 0,
};

/// Bits in the order in which they are read, up to two words and a remainder.
const Bits = struct {
    value: u72 = 0,
    count: u7 = 0,

    fn give(self: *Bits, width: u7, value: u24) void {
        self.value = self.value << width | value;
        self.count += width;
    }

    fn take(self: *Bits, width: u7) ?u24 {
        if (self.count < width) return null;
        self.count -= width;
        const taken: u24 = @truncate(self.value >> self.count);
        self.value &= (@as(u72, 1) << self.count) - 1;
        return taken;
    }
};

/// Card columns in order, up to a group and what is left of the one before.
const Columns = struct {
    items: [2 * group_columns]Column = @splat(.empty),
    count: usize = 0,

    fn give(self: *Columns, columns: []const Column) void {
        @memcpy(self.items[self.count..][0..columns.len], columns);
        self.count += columns.len;
    }

    fn drop(self: *Columns, count: usize) void {
        @memmove(self.items[0 .. self.count - count], self.items[count..self.count]);
        self.count -= count;
    }
};

/// The nature of a word, given by a main positioning cliché [cours p.101].
const Nature = enum {
    alphanumeric,
    numeric,
    number,
    signed_number,
    binary,

    fn width(self: Nature) u7 {
        return switch (self) {
            .alphanumeric => 6,
            .numeric, .number, .signed_number => 4,
            .binary => 1,
        };
    }

    fn isNumber(self: Nature) bool {
        return self == .number or self == .signed_number;
    }
};

const Word = struct {
    nature: Nature = .alphanumeric,
    bits_read: usize = 0,
    bits_written: usize = 0,
    translated: bool = false,
    /// Nothing but blanks so far.
    empty: bool = true,
    /// Its length was variable, and its end has been read.
    ended: bool = false,
    /// Spaces that count only if something follows.
    spaces: usize = 0,
    /// A character waiting behind those spaces.
    owed: ?Code = null,
    /// A digit other than zero has been printed.
    significant: bool = false,
    all_zeros: bool = false,
    certified: bool = false,
    /// Space printed for a zero, still in hand in case the next digit must be
    /// protected.
    held_space: bool = false,
};

pub const Translation = struct {
    /// Kept until the programme loads another table [cours p.96].
    matrix: CodeMatrix = .{},
    phase: ?Phase = null,
    input: Bits = .{},
    input_card: Columns = .{},
    output: Bits = .{},
    output_card: Columns = .{},
    cliches: Bits = .{},
    /// The cliché being applied, and how often it still is.
    current: struct { operation: cliche_module.Operation = .none, left: u6 = 0 } = .{},
    word: Word = .{},
    /// Laid over the next character at the output, by RU and RL.
    overlay: Column = .empty,
    overlay_bits: u6 = 0,
    marks: Catena = .blank,
    /// Something other than blanks since the phase directive.
    phase_empty: bool = true,

    pub const Wants = error{ WantsInput, WantsCliche };
    pub const Outcome = enum { working, returned };

    const mark = struct {
        // (`absent-marks`)
        const absent_zone = 13;
        const absent_word = 14;
    };

    pub fn feedInput(self: *Translation, word: Catena) void {
        self.input.give(24, word.toInt());
    }

    pub fn feedCard(self: *Translation, group: Group) void {
        self.input_card.give(&group.columns);
    }

    pub fn feedCliche(self: *Translation, word: Catena) void {
        self.cliches.give(24, word.toInt());
    }

    /// A whole word or group of columns waits to be taken.
    pub fn hasOutput(self: *const Translation) bool {
        return self.output.count >= 24 or self.output_card.count >= group_columns;
    }

    /// A finished word of output.
    pub fn takeWord(self: *Translation) ?Catena {
        const spare = std.math.sub(u7, self.output.count, 24) catch return null;
        const word: Catena = .fromInt(@truncate(self.output.value >> spare));
        self.output.value &= (@as(u72, 1) << spare) - 1;
        self.output.count = spare;
        return word;
    }

    /// 24 punched columns.
    pub fn takeCard(self: *Translation) ?Group {
        if (self.output_card.count < group_columns) return null;
        defer self.output_card.drop(group_columns);
        return .{ .columns = self.output_card.items[0..group_columns].* };
    }

    /// Sets up a phase. What the last one left is sent off if the new one writes
    /// whole words [cours p.97-98].
    pub fn prepare(self: *Translation, phase: Phase) void {
        self.closePhase();
        if (phase.output == .processing) self.flush();
        self.phase = phase;
        self.phase_empty = true;
    }

    /// FIN: sends off what is left and forgets everything but the matrix
    /// [cours p.98-99].
    pub fn close(self: *Translation) void {
        self.closePhase();
        self.flush();
        self.* = .{
            .matrix = self.matrix,
            .output = self.output,
            .output_card = self.output_card,
            .marks = self.marks,
        };
    }

    fn closePhase(self: *Translation) void {
        self.marks = .blank;
        if (self.phase != null and self.phase_empty) self.marks = self.marks.with(mark.absent_zone);
    }

    fn flush(self: *Translation) void {
        if (self.output.count % 24 != 0) self.output.give(24 - self.output.count % 24, 0);
        if (self.output_card.count != 0) self.output_card.give((Group{}).columns[self.output_card.count..]);
    }

    /// Does the next thing, or fails without effect.
    pub fn step(self: *Translation) Wants!Outcome {
        var attempt = self.*;
        const outcome = try attempt.advance();
        self.* = attempt;
        return outcome;
    }

    fn advance(self: *Translation) Wants!Outcome {
        if (self.word.owed) |code| {
            if (self.word.spaces > 0) {
                self.word.spaces -= 1;
                self.put(6, character.space);
            } else {
                self.word.owed = null;
                self.put(6, code);
            }
            return .working;
        }
        if (self.current.left == 0) return self.interpret();
        try self.apply(self.current.operation);
        self.current.left -= 1;
        if (self.current.left == 0) self.endRun();
        return .working;
    }

    fn interpret(self: *Translation) Wants!Outcome {
        const cliche: Cliche = @bitCast(try self.hexade());
        switch (cliche.operation) {
            .none => {},
            .ma => try self.beginWord(.alphanumeric),
            .mn => try self.beginWord(.numeric),
            .na => try self.beginWord(.number),
            .ns => try self.beginWord(.signed_number),
            .bn => try self.beginWord(.binary),
            .ce => self.word.certified = true,
            .tz => self.word.all_zeros = true,
            .t, .e, .s, .k, .r => self.current = .{
                .operation = cliche.operation,
                .left = if (cliche.counted) try self.hexade() else 1,
            },
            .rp => {
                try self.endWord();
                return .returned;
            },
            .cq => {
                try self.sendToMarks();
                try self.endWord();
                return .returned;
            },
            _ => {
                self.marks = self.marks.merged(incident);
                return .returned;
            },
        }
        return .working;
    }

    fn hexade(self: *Translation) error{WantsCliche}!u6 {
        return @intCast(self.cliches.take(6) orelse return error.WantsCliche);
    }

    fn digitConstant(self: *Translation) error{WantsCliche}!u4 {
        return @truncate(try self.hexade());
    }

    fn beginWord(self: *Translation, nature: Nature) Wants!void {
        try self.endWord();
        self.word.nature = nature;
        if (nature.isNumber()) try self.beginNumber();
    }

    /// Rounds off to whole catenae whichever side is in processing form, two for a
    /// number [cours p.101, p.103].
    fn endWord(self: *Translation) error{WantsInput}!void {
        const word = self.word;
        const phase = self.phase.?;
        const whole: usize = if (word.nature.isNumber()) 48 else 24;
        if (phase.input == .processing) {
            var rest = std.mem.alignForwardAnyAlign(usize, word.bits_read, whole) - word.bits_read;
            while (rest > 0) : (rest -= @min(rest, 24)) _ = try self.takeBits(@intCast(@min(rest, 24)));
        }
        if (phase.output == .processing) {
            var rest = std.mem.alignForwardAnyAlign(usize, word.bits_written, whole) - word.bits_written;
            while (rest > 0) : (rest -= @min(rest, 24)) self.put(@intCast(@min(rest, 24)), 0);
        }
        if (word.nature == .alphanumeric and word.translated) {
            if (phase.output == .storage) self.put(6, character.tabulation);
            // The word was as long as it can be, and its end is still to be read.
            if (phase.input == .storage and !word.ended) {
                if (try self.takeBits(6) != character.tabulation) self.marks = self.marks.merged(incident);
            }
        }
        if (word.translated and word.empty) self.marks = self.marks.with(mark.absent_word);
        self.word = .{ .nature = word.nature };
    }

    /// Reads and writes the sign and exponent of a number, by the table of p.105.
    fn beginNumber(self: *Translation) Wants!void {
        const phase = self.phase.?;
        const signed = self.word.nature == .signed_number;
        const normalised = phase.standard == .normalised;

        var negative = false;
        var exponent: ?[2]u4 = null;
        switch (phase.input) {
            .card => {
                // Punched over the first digit [cours p.83].
                const first = try self.peekColumn();
                negative = first.contains(.eleven);
                first.setPresent(.eleven, false);
                first.setPresent(.twelve, false);
                if (normalised) exponent = .{ try self.readDigit(), try self.readDigit() };
            },
            .processing => {
                negative = try self.takeBits(1) == 1;
                const digits: [2]u4 = .{ @intCast(try self.takeBits(3)), @intCast(try self.takeBits(4)) };
                if (normalised) exponent = digits;
            },
            .storage => {
                if (signed) negative = try self.takeBits(1) == 1;
                if (normalised) exponent = .{ @intCast(try self.takeBits(4)), @intCast(try self.takeBits(4)) };
            },
            .print => unreachable,
        }
        if (!signed) negative = false;

        switch (phase.output) {
            .processing => {
                const digits = exponent orelse [2]u4{ try self.digitConstant(), try self.digitConstant() };
                self.put(1, @intFromBool(negative));
                self.put(3, digits[0] & 0b111);
                self.put(4, digits[1]);
            },
            .storage => {
                if (signed) self.put(1, @intFromBool(negative));
                if (exponent) |digits| for (digits) |digit| self.put(4, digit);
            },
            .print => {
                if (signed) self.put(6, if (negative) character.minus else character.plus);
                if (exponent) |digits| {
                    if (signed) self.put(6, character.space);
                    for (digits) |digit| self.put(6, character.digit(digit));
                }
            },
            .card => {
                if (signed and negative) self.overlay.insert(.eleven);
                if (signed and !negative and phase.plus_punched) self.overlay.insert(.twelve);
                if (exponent) |digits| for (digits) |digit| self.punch(character.digit(digit));
            },
        }
    }

    fn apply(self: *Translation, operation: cliche_module.Operation) Wants!void {
        switch (operation) {
            .t => {
                self.word.translated = true;
                if (self.word.nature == .alphanumeric) return self.writeCharacter(try self.readCharacter());
                self.writeDigit(try self.readDigit());
            },
            .e => _ = if (self.word.nature == .alphanumeric) try self.readCharacter() else try self.readDigit(),
            .s => self.writeSpace(),
            .k => {
                const constant: Code = if (self.word.nature == .binary) 1 else try self.hexade();
                self.writeConstant(constant);
            },
            .r => {
                const constant = try self.hexade();
                self.overlay_bits |= constant;
                if (character.columnOf(constant)) |column| self.overlay.setUnion(column);
            },
            else => unreachable,
        }
    }

    fn endRun(self: *Translation) void {
        if (self.current.operation != .t) return;
        if (self.word.held_space) self.put(6, character.space);
        self.word.held_space = false;
        self.word.certified = false;
    }

    fn readCharacter(self: *Translation) Wants!Code {
        switch (self.phase.?.input) {
            .card => return self.interpretColumn(try self.nextColumn()),
            .storage => {
                if (self.word.ended) return character.space;
                const code: Code = @intCast(try self.takeBits(6));
                if (code != character.tabulation) return code;
                self.word.ended = true;
                return character.space;
            },
            .processing => while (true) {
                const code: Code = @intCast(try self.takeBits(6));
                // Changes of case mean nothing on cards and paper [cours p.95].
                const changes_case = code == 29 or code == 30;
                if (!changes_case or self.phase.?.output == .storage) return code;
            },
            .print => unreachable,
        }
    }

    fn readDigit(self: *Translation) Wants!u4 {
        if (self.phase.?.input == .card) return @truncate(self.interpretColumn(try self.nextColumn()));
        return @intCast(try self.takeBits(self.word.nature.width()));
    }

    fn takeBits(self: *Translation, width: u7) error{WantsInput}!u24 {
        const bits = self.input.take(width) orelse return error.WantsInput;
        self.word.bits_read += width;
        return bits;
    }

    fn peekColumn(self: *Translation) error{WantsInput}!*Column {
        if (self.input_card.count == 0) return error.WantsInput;
        return &self.input_card.items[0];
    }

    fn nextColumn(self: *Translation) error{WantsInput}!Column {
        const column = (try self.peekColumn()).*;
        self.input_card.drop(1);
        return column;
    }

    /// The wired pretranscoder gives the address in the matrix (`transcoder-wiring`).
    fn interpretColumn(self: *Translation, column: Column) Code {
        const address = character.codeOfColumn(column) orelse return self.refuse();
        return @truncate(self.matrix.select(self.phase.?.quarter, address) orelse return self.refuse());
    }

    fn refuse(self: *Translation) Code {
        self.marks = self.marks.merged(incident);
        return character.space;
    }

    fn writeCharacter(self: *Translation, code: Code) void {
        if (code != character.space) self.noteContent();
        switch (self.phase.?.output) {
            .card => self.punch(code),
            .processing, .print => self.put(6, code),
            .storage => if (code == character.space) {
                self.word.spaces += 1;
            } else if (self.word.spaces > 0) {
                self.word.owed = code;
            } else {
                self.put(6, code);
            },
        }
    }

    fn writeDigit(self: *Translation, value: u4) void {
        if (value != 0) self.noteContent();
        switch (self.phase.?.output) {
            .card => self.punch(character.digit(value)),
            .processing, .storage => self.put(self.word.nature.width(), value),
            .print => self.printDigit(value),
        }
    }

    /// Zeros to the left print as spaces unless TZ was given. After CE an asterisk
    /// stands before the first other digit [cours p.101] (`certification`).
    fn printDigit(self: *Translation, value: u4) void {
        const word = &self.word;
        const shown = value != 0 or word.significant or word.all_zeros or word.nature == .binary;
        if (word.held_space) self.put(6, if (shown and word.certified) character.certification else character.space);
        word.held_space = !shown;
        if (!shown) return;
        word.significant = true;
        self.put(6, character.digit(value));
    }

    fn writeSpace(self: *Translation) void {
        switch (self.phase.?.output) {
            .card => self.punch(character.space),
            .print => self.put(6, character.space),
            .processing, .storage => if (self.word.nature == .alphanumeric)
                self.writeCharacter(character.space)
            else
                self.put(self.word.nature.width(), 0),
        }
    }

    /// Constants are printed as they are, even among digits [cours p.101-102].
    fn writeConstant(self: *Translation, code: Code) void {
        switch (self.phase.?.output) {
            .card, .print => self.writeCharacter(code),
            .processing, .storage => if (self.word.nature == .alphanumeric) {
                self.word.translated = true;
                self.writeCharacter(code);
            } else self.put(self.word.nature.width(), code & (@as(u6, 1) << @intCast(self.word.nature.width())) - 1),
        }
    }

    fn noteContent(self: *Translation) void {
        self.word.empty = false;
        self.phase_empty = false;
    }

    fn put(self: *Translation, width: u7, value: u24) void {
        self.output.give(width, value | (self.overlay_bits & (@as(u24, 1) << @intCast(@min(width, 6))) - 1));
        self.word.bits_written += width;
        self.overlay_bits = 0;
        self.overlay = .empty;
    }

    fn punch(self: *Translation, code: Code) void {
        const selected = self.matrix.select(self.phase.?.quarter, code) orelse self.refuse();
        // The wired post-transcoder (`transcoder-wiring`).
        const column = character.columnOf(@truncate(selected)) orelse character.columnOf(self.refuse()).?;
        self.output_card.give(&.{column.unionWith(self.overlay)});
        self.overlay = .empty;
        self.overlay_bits = 0;
    }

    /// CQ. The first row read, the 9s, goes to position 1 (`card-marks`). Card columns stay under the head so that they can be read again
    /// [cours p.103].
    fn sendToMarks(self: *Translation) Wants!void {
        const bits: u24 = if (self.phase.?.input == .card)
            (try self.peekColumn()).bits.mask
        else
            try self.takeBits(self.word.nature.width());
        self.marks = self.marks.merged(.fromInt(bits));
    }
};

test "any clichés and any data are gone through without harm" {
    var generator: std.Random.DefaultPrng = .init(1960);
    const random = generator.random();
    const phases = [_][2]Form{
        .{ .card, .processing },    .{ .card, .storage },       .{ .processing, .card }, .{ .processing, .print },
        .{ .processing, .storage }, .{ .storage, .processing }, .{ .storage, .storage },
    };
    for (0..3000) |_| {
        var translation: Translation = .{};
        for (&translation.matrix.memories, 0..) |*memory, index| {
            const code: Code = @truncate(index);
            memory.codes = @splat(.of(code, code));
        }
        const forms = phases[random.uintLessThan(usize, phases.len)];
        const phase: Phase = .{
            .input = forms[0],
            .output = forms[1],
            .standard = @fromBackingInt(random.uintLessThan(u2, 3)),
            .plus_punched = random.boolean(),
            .quarter = random.int(u2),
        };
        translation.prepare(phase);
        for (0..400) |_| {
            while (translation.hasOutput()) if (translation.takeWord() == null) {
                _ = translation.takeCard();
            };
            const outcome = translation.step() catch |err| {
                switch (err) {
                    error.WantsCliche => translation.feedCliche(.fromInt(random.int(u24))),
                    error.WantsInput => if (forms[0] == .card) {
                        var group: Group = .{};
                        for (&group.columns) |*column| column.* = character.columnOf(random.int(Code)) orelse .full;
                        translation.feedCard(group);
                    } else translation.feedInput(.fromInt(random.int(u24))),
                }
                continue;
            };
            if (outcome == .returned and random.uintLessThan(u8, 8) == 0) {
                translation.close();
                translation.prepare(phase);
            }
        }
    }
}
