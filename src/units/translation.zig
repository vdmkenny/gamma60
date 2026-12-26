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
const punched_tape = @import("../media/punched_tape.zig");
const Row = punched_tape.Row;
const Group = card.Group;
const group_columns = card.group_columns;
const code_matrix = @import("code_matrix.zig");
const CodeMatrix = code_matrix.CodeMatrix;
const Zone = code_matrix.Zone;
const hasShifts = code_matrix.hasShifts;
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
    /// Words in their true length: characters with a tabulation after them, figures
    /// with a decimal tabulation before them that tells how many they are
    /// [cours p.82, p.84, p.92].
    tape,
};

pub const Standard = enum(u2) {
    none = 0,
    /// The exponent is not written outside.
    programmed = 1,
    /// The exponent is written like the rest.
    normalised = 2,
    _,
};

/// Changes of case in the internal code [cours p.95] (`case-codes`).
const upper_case: Code = 29;
const lower_case: Code = 30;

/// What a phase directive sets up [cours p.96-97].
pub const Phase = struct {
    input: Form,
    output: Form,
    standard: Standard = .none,
    /// On cards, plus signs are punched too.
    plus_punched: bool = false,
    zone: Zone = 0,
};

/// Bits in the order in which they are read, up to what a number on tape takes with
/// its tabulation, sign and exponent.
const Bits = struct {
    value: u128 = 0,
    count: u7 = 0,

    fn of(count: u5, value: u24) Bits {
        return .{ .value = value & (@as(u128, 1) << count) - 1, .count = count };
    }

    fn give(self: *Bits, width: u7, value: u24) void {
        self.value = self.value << width | value;
        self.count += width;
    }

    fn take(self: *Bits, width: u7) ?u24 {
        if (self.count < width) return null;
        self.count -= width;
        const taken: u24 = @truncate(self.value >> self.count);
        self.value &= (@as(u128, 1) << self.count) - 1;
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
    /// Case of its last character in the internal code. Each word starts with
    /// capitals [cours p.96].
    case: u1 = 0,
    /// What stands on tape between a decimal tabulation and the figures of a number.
    heading: Heading = .{},
    /// The decimal tabulation of these figures has been punched.
    tabulated: bool = false,
};

const Heading = struct {
    next: enum { nothing, tabulation, sign, tens, units, sending } = .nothing,
    negative: bool = false,
    exponent: [2]u4 = .{ 0, 0 },
    /// On the way to tape, signs wait until the count of figures is known.
    owed_sign: ?Code = null,
    owed_exponent: ?[2]u4 = null,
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
    /// The last change that was read from tape, and the last punched.
    shift_read: u1 = 0,
    shift_punched: u1 = 0,
    /// Figures announced by a decimal tabulation and still to be read.
    figures_due: ?u4 = null,
    /// A cliché code came from the tape where none was foreseen.
    interrupted: bool = false,

    pub const Wants = error{ WantsInput, WantsCliche };
    pub const Outcome = enum { working, returned };

    const mark = struct {
        // (`absent-marks`)
        const absent_zone = 13;
        const absent_word = 14;
        // [cours p.92-93, p.109]
        const tabulation = 15;
        const carriage_return = 16;
        const stray_cliche = 17;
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
        self.output.value &= (@as(u128, 1) << spare) - 1;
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

    /// The state between two words, in words 2 to 4 of the restart datum: the input
    /// register, the output register and what tells where they stand
    /// (`restart-datum`).
    const Position = packed struct(u24) {
        output: u5,
        input: u5,
        figures: u4,
        figures_due: bool,
        shift_read: u1,
        shift_punched: u1,
        _: u7 = 0,
    };

    /// FIN with R: gives up its state for another translation. Whole words have
    /// left already [cours p.108].
    pub fn keep(self: *Translation) [3]Catena {
        self.closePhase();
        const words = [3]Catena{
            .fromInt(@truncate(self.input.value)),
            .fromInt(@truncate(self.output.value)),
            @bitCast(Position{
                .output = @truncate(self.output.count),
                .input = @truncate(self.input.count),
                .figures = self.figures_due orelse 0,
                .figures_due = self.figures_due != null,
                .shift_read = self.shift_read,
                .shift_punched = self.shift_punched,
            }),
        };
        self.* = .{ .matrix = self.matrix, .marks = self.marks };
        return words;
    }

    pub fn restore(self: *Translation, words: [3]Catena) error{BadPosition}!void {
        const position: Position = @bitCast(words[2]);
        if (position.input > 24 or position.output > 24) return error.BadPosition;
        self.input = .of(position.input, words[0].toInt());
        self.output = .of(position.output, words[1].toInt());
        self.figures_due = if (position.figures_due) position.figures else null;
        self.shift_read = position.shift_read;
        self.shift_punched = position.shift_punched;
    }

    fn closePhase(self: *Translation) void {
        self.marks = .blank;
        if (self.phase != null and self.phase_empty) self.marks = self.marks.with(mark.absent_zone);
    }

    fn flush(self: *Translation) void {
        const on_tape = if (self.phase) |phase| phase.output == .tape and self.output.count % 8 == 0 else false;
        if (on_tape) {
            while (self.output.count % 24 != 0) self.output.give(8, self.rowOf(0));
        } else if (self.output.count % 24 != 0) self.output.give(24 - self.output.count % 24, 0);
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
                self.pack(character.space);
            } else {
                self.word.owed = null;
                self.pack(code);
            }
            return .working;
        }
        if (self.word.heading.next != .nothing) {
            try self.readHeading();
        } else if (self.current.left == 0) {
            const outcome = try self.interpret();
            if (outcome == .returned) return outcome;
        } else if (try self.apply(self.current.operation)) {
            self.current.left -= 1;
            if (self.current.left == 0) self.endRun();
        }
        return if (self.interrupted) try self.abandonWord() else .working;
    }

    /// The programme has to find out where the tape is [cours p.93]
    /// (`stray-cliche`).
    fn abandonWord(self: *Translation) Wants!Outcome {
        self.interrupted = false;
        self.current = .{};
        self.word.heading = .{};
        self.word.ended = true;
        try self.endWord();
        return .returned;
    }

    fn interpret(self: *Translation) Wants!Outcome {
        const before = self.cliches;
        const cliche: Cliche = @bitCast(try self.hexade());
        if (cliche.operation.endsWord() and self.awaitsTabulation()) {
            self.cliches = before;
            try self.readTabulation();
            return .working;
        }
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
        if (nature == .alphanumeric and self.figures_due != null) {
            self.figures_due = null;
            self.marks = self.marks.merged(incident);
        }
        if (!nature.isNumber()) return;
        if (self.phase.?.input == .tape) self.word.heading.next = .tabulation else try self.beginNumber();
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
            if (phase.output == .storage or phase.output == .tape) self.pack(character.tabulation);
            // The word was as long as it can be, and its end is still to be read.
            if (phase.input == .storage and !word.ended) {
                if (try self.takeBits(6) != character.tabulation) self.marks = self.marks.merged(incident);
            }
        }
        if (word.translated and word.empty) self.marks = self.marks.with(mark.absent_word);
        if (word.nature != .alphanumeric) self.figures_due = null;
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
                if (normalised) exponent = .{ try self.readCardDigit(), try self.readCardDigit() };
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
            .print, .tape => unreachable,
        }
        try self.writeHeading(negative, exponent);
    }

    fn writeHeading(self: *Translation, read_negative: bool, exponent: ?[2]u4) Wants!void {
        const phase = self.phase.?;
        const signed = self.word.nature == .signed_number;
        const negative = signed and read_negative;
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
            .tape => {
                if (signed) self.word.heading.owed_sign = if (negative) character.minus else character.plus;
                self.word.heading.owed_exponent = exponent;
            },
        }
    }

    /// Reads one row of what precedes the figures of a number on tape: the decimal
    /// tabulation, the sign and, if it is written, the exponent [cours p.84].
    fn readHeading(self: *Translation) Wants!void {
        const heading = &self.word.heading;
        const normalised = self.phase.?.standard == .normalised;
        switch (heading.next) {
            .nothing => unreachable,
            .tabulation => if (self.figures_due != null) {
                heading.next = .sign;
            } else switch (try self.readRow()) {
                .served => {},
                .character => _ = self.refuse(),
                .tabulation => |figures| {
                    self.figures_due = figures orelse 0;
                    // The number was left out.
                    heading.next = if (figures == null) .sending else .sign;
                },
            },
            .sign => {
                const code = try self.readWithin() orelse return;
                if (code != character.plus and code != character.minus) _ = self.refuse();
                heading.negative = code == character.minus;
                heading.next = if (normalised) .tens else .sending;
            },
            .tens => {
                heading.exponent[0] = @truncate(try self.readWithin() orelse return);
                heading.next = .units;
            },
            .units => {
                heading.exponent[1] = @truncate(try self.readWithin() orelse return);
                heading.next = .sending;
            },
            .sending => {
                try self.writeHeading(heading.negative, if (normalised) heading.exponent else null);
                heading.next = .nothing;
            },
        }
    }

    const TapeSign = union(enum) {
        character: CodeMatrix.Entry,
        /// With the count of figures after a decimal tabulation.
        tabulation: ?u4,
        /// It was for the transcoder alone.
        served,
    };

    fn readRow(self: *Translation) error{WantsInput}!TapeSign {
        const zone = self.phase.?.zone;
        const row: Row = @intCast(try self.takeBits(8));
        const blank: TapeSign = .{ .character = .{ .code = character.space } };
        const entry = self.matrix.select(.ofRow(zone, row, self.shift_read)) orelse {
            _ = self.refuse();
            return blank;
        };
        if (!entry.special) return .{ .character = entry };
        const special: CodeMatrix.Special = @bitCast(entry.code);
        switch (special.function) {
            .tabulation => {
                self.marks = self.marks.with(mark.tabulation);
                return .{ .tabulation = null };
            },
            .carriage_return => {
                self.marks = self.marks.with(mark.carriage_return);
                return .{ .tabulation = null };
            },
            .decimal_tabulation => return .{ .tabulation = special.argument },
            .cancellation => {},
            .stray_cliche => {
                self.marks = self.marks.merged(.fromInt(row)).merged(incident).with(mark.stray_cliche);
                self.interrupted = true;
            },
            .shift_half, .shift_zone => {
                const half = special.function == .shift_half;
                if (half != (zone <= 4) or !hasShifts(zone)) _ = self.refuse();
                self.shift_read = @truncate(special.argument);
            },
            _ => _ = self.refuse(),
        }
        return .served;
    }

    /// A character inside a number. A tabulation there is an incident, and is left
    /// for the word it belongs to.
    fn readWithin(self: *Translation) error{WantsInput}!?Code {
        const before = self.input;
        const marks = self.marks;
        switch (try self.readRow()) {
            .served => return null,
            .character => |entry| return @truncate(entry.code),
            .tabulation => {
                self.input = before;
                self.marks = marks.merged(incident);
                self.figures_due = 0;
                return character.digit(0);
            },
        }
    }

    /// The word was as long as it can be, and its end is still to be read
    /// (`tape-word-end`).
    fn awaitsTabulation(self: *const Translation) bool {
        const word = &self.word;
        return self.phase.?.input == .tape and word.nature == .alphanumeric and word.translated and !word.ended;
    }

    fn readTabulation(self: *Translation) error{WantsInput}!void {
        switch (try self.readRow()) {
            .served => {},
            .character => _ = self.refuse(),
            .tabulation => |figures| {
                self.word.ended = true;
                self.figures_due = figures;
            },
        }
    }

    /// Figures stand at the right of their word, behind as many blanks as the
    /// tabulation leaves over [cours p.92].
    fn readFigure(self: *Translation) error{WantsInput}!?u4 {
        const due = self.figures_due orelse {
            switch (try self.readRow()) {
                .served => {},
                .character => _ = self.refuse(),
                .tabulation => |figures| self.figures_due = figures orelse 0,
            }
            return null;
        };
        const left = self.current.left;
        if (left > due) return 0;
        const code = try self.readWithin() orelse return null;
        if (self.figures_due == 0) return null;
        self.figures_due = due - 1;
        if (due > left) {
            _ = self.refuse();
            return null;
        }
        return @truncate(code);
    }

    /// False if it has only taken something from the tape that is no character.
    fn apply(self: *Translation, operation: cliche_module.Operation) Wants!bool {
        switch (operation) {
            .t => {
                self.word.translated = true;
                if (self.word.nature == .alphanumeric) {
                    self.writeCharacter(try self.readCharacter(.keep_case) orelse return false);
                } else self.writeDigit(try self.readDigit() orelse return false);
            },
            .e => if (self.word.nature == .alphanumeric) {
                _ = try self.readCharacter(.drop_case) orelse return false;
            } else {
                _ = try self.readDigit() orelse return false;
            },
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
        return true;
    }

    fn endRun(self: *Translation) void {
        const reads = self.current.operation == .t or self.current.operation == .e;
        if (reads and self.word.nature != .alphanumeric) self.figures_due = null;
        if (self.current.operation != .t) return;
        if (self.phase.?.output == .tape and self.word.nature != .alphanumeric) {
            if (!self.word.tabulated) self.beginFigures(0);
            self.word.tabulated = false;
        }
        if (self.word.held_space) self.put(6, character.space);
        self.word.held_space = false;
        self.word.certified = false;
    }

    fn readCharacter(self: *Translation, case: enum { keep_case, drop_case }) Wants!?Code {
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
                const changes_case = code == upper_case or code == lower_case;
                if (!changes_case or self.phase.?.output == .storage) return code;
                self.word.case = @intFromBool(code == lower_case);
            },
            .tape => {
                if (self.word.ended) return character.space;
                const entry = switch (try self.readRow()) {
                    .served => return null,
                    .character => |entry| entry,
                    .tabulation => |figures| {
                        self.word.ended = true;
                        self.figures_due = figures;
                        return character.space;
                    },
                };
                if (case == .keep_case and entry.category() != self.word.case) {
                    self.word.case = entry.category();
                    self.put(6, if (self.word.case == 1) lower_case else upper_case);
                }
                return @truncate(entry.code);
            },
            .print => unreachable,
        }
    }

    fn readDigit(self: *Translation) Wants!?u4 {
        return switch (self.phase.?.input) {
            .card => try self.readCardDigit(),
            .tape => try self.readFigure(),
            else => @intCast(try self.takeBits(self.word.nature.width())),
        };
    }

    fn readCardDigit(self: *Translation) error{WantsInput}!u4 {
        return @truncate(self.interpretColumn(try self.nextColumn()));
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
        const entry = self.matrix.selectCharacter(.inQuarter(self.phase.?.zone, address)) orelse return self.refuse();
        return @truncate(entry.code);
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
            .storage, .tape => if (code == character.space) {
                self.word.spaces += 1;
            } else if (self.word.spaces > 0) {
                self.word.owed = code;
            } else self.pack(code),
        }
    }

    /// A character of a word in its true length.
    fn pack(self: *Translation, code: Code) void {
        if (self.phase.?.output == .tape) self.punchRow(code, 0) else self.put(6, code);
    }

    /// Punches a character, after a change of category if it needs one: the codes for
    /// that stand at 29 and 30 [cours p.95].
    fn punchRow(self: *Translation, code: Code, figures: u4) void {
        const zone = self.phase.?.zone;
        const case = self.word.case;
        const entry = self.matrix.selectCharacter(.forTape(zone, code, case)) orelse {
            _ = self.refuse();
            return;
        };
        var holes: u7 = entry.code;
        if (hasShifts(zone)) {
            holes = @as(Code, @truncate(entry.code));
            if (entry.category() != self.shift_punched) {
                self.shift_punched = entry.category();
                const shift = if (self.shift_punched == 1) lower_case else upper_case;
                if (self.matrix.selectCharacter(.forTape(zone, shift, case))) |found| {
                    self.output.give(8, self.rowOf(@as(Code, @truncate(found.code))));
                } else _ = self.refuse();
            }
        }
        self.output.give(8, self.rowOf(holes | figures | self.overlay_bits));
        self.overlay_bits = 0;
        self.overlay = .empty;
    }

    /// Zones 7 to 9 are for tape of 8 channels, one of them parity [cours p.94].
    fn rowOf(self: *const Translation, holes: u7) Row {
        return if (self.phase.?.zone >= 7) punched_tape.withParity(holes) else holes;
    }

    /// The decimal tabulation stands at 28, and its four lowest channels count the
    /// figures (`decimal-tabulation`).
    fn beginFigures(self: *Translation, count: u6) void {
        const decimal_tabulation = 28;
        self.word.tabulated = true;
        self.punchRow(decimal_tabulation, std.math.cast(u4, count) orelse blk: {
            _ = self.refuse();
            break :blk 0;
        });
        const heading = &self.word.heading;
        if (heading.owed_sign) |sign| self.punchRow(sign, 0);
        if (heading.owed_exponent) |digits| for (digits) |digit| self.punchRow(character.digit(digit), 0);
        heading.owed_sign = null;
        heading.owed_exponent = null;
    }

    fn writeDigit(self: *Translation, value: u4) void {
        if (value != 0) self.noteContent();
        switch (self.phase.?.output) {
            .card => self.punch(character.digit(value)),
            .processing, .storage => self.put(self.word.nature.width(), value),
            .print => self.printDigit(value),
            .tape => {
                if (!self.word.tabulated) {
                    if (value == 0 and !self.word.all_zeros) return;
                    self.beginFigures(self.current.left);
                }
                self.punchRow(character.digit(value), 0);
            },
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
            .tape => if (self.word.nature == .alphanumeric)
                self.writeCharacter(character.space)
            else
                self.punchRow(character.space, 0),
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
            .tape => if (self.word.nature == .alphanumeric) {
                self.word.translated = true;
                self.writeCharacter(code);
            } else self.punchRow(code, 0),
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
        const selected: Code = if (self.matrix.selectCharacter(.inQuarter(self.phase.?.zone, code))) |entry| @truncate(entry.code) else self.refuse();
        // The wired post-transcoder (`transcoder-wiring`).
        const column = character.columnOf(selected) orelse character.columnOf(self.refuse()).?;
        self.output_card.give(&.{column.unionWith(self.overlay)});
        self.overlay = .empty;
        self.overlay_bits = 0;
    }

    /// CQ. The first row read, the 9s, goes to position 1 (`card-marks`). Card columns
    /// stay under the head so that they can be read again [cours p.103]. A row of tape
    /// goes as it is, not through the matrix [cours p.92-93].
    fn sendToMarks(self: *Translation) Wants!void {
        const bits: u24 = switch (self.phase.?.input) {
            .card => (try self.peekColumn()).bits.mask,
            .tape => try self.takeBits(8),
            else => try self.takeBits(self.word.nature.width()),
        };
        self.marks = self.marks.merged(.fromInt(bits));
    }
};

test "any clichés and any data are gone through without harm" {
    var generator: std.Random.DefaultPrng = .init(1960);
    const random = generator.random();
    const phases = [_][2]Form{
        .{ .card, .processing },    .{ .card, .storage },       .{ .processing, .card }, .{ .processing, .print },
        .{ .processing, .storage }, .{ .storage, .processing }, .{ .storage, .storage }, .{ .tape, .processing },
        .{ .processing, .tape },
    };
    for (0..3000) |_| {
        var translation: Translation = .{};
        for (&translation.matrix.memories, 0..) |*memory, index| {
            const code: Code = @truncate(index);
            memory.codes = .{ .of(code, random.int(u7)), .ofFunction(code, @fromBackingInt(random.int(u3)), random.int(u4)) };
            if (random.boolean()) memory.codes = @splat(.of(code, code));
        }
        const forms = phases[random.uintLessThan(usize, phases.len)];
        const phase: Phase = .{
            .input = forms[0],
            .output = forms[1],
            .standard = @fromBackingInt(random.uintLessThan(u2, 3)),
            .plus_punched = random.boolean(),
            .zone = random.int(Zone),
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
