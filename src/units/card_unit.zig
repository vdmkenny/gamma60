//! Card reader-punch, and the card reader, which has its reading track only
//! [cours p.122-129, manual_1961 p.42-43]. Both pass 300 cards a minute.
//!
//! A directive moves the cards of a part of the track by one position. On the way
//! they pass the reading brushes b1, the checking brushes b2, the punch and the
//! brushes b5 that check it:
//!
//!     magazine 1 -> L1 -b1-> L2 -b2-> L3 -> P4 -punch-> P5 -b5-> P6 -> stackers
//!     magazine 2 -> S1 ----> S2 ----> S3 ->

const std = @import("std");
const catena = @import("../word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const card_module = @import("../media/card.zig");
const Card = card_module.Card;
const Deck = card_module.Deck;
const timing = @import("../central/timing.zig");
const Time = timing.Time;
const Presence = @import("../central/program_distributor.zig").Presence;
const sheet_module = @import("../code_b/sheet.zig");
const Sheet = sheet_module.Sheet;
const OperatorCall = @import("operator_call.zig").OperatorCall;
const port_module = @import("port.zig");
const Port = port_module.Port;

/// Named by code B letters [cours p.126-128]. The values are ours
/// (`code-a-values`).
pub const Operation = enum(u3) {
    /// Send the card that has passed b2 to a pocket.
    scl = 0,
    /// Send the card that has passed b5 to a pocket.
    scp = 1,
    /// Read.
    lec = 2,
    /// Punch.
    per = 3,
    /// Move the cards only.
    api = 4,
    /// Call the operator after an incident.
    dmi = 5,
    /// Call the operator at the end of a file.
    dmf = 6,
    _,

    pub fn selectsPocket(self: Operation) bool {
        return self == .scl or self == .scp;
    }

    /// The parts of the track that it can move [cours p.126].
    pub fn moves(self: Operation, part: Part) bool {
        return switch (self) {
            .lec => part == .m1 or part == .b1 or part == .b2,
            .per => part == .m1 or part == .m2 or part == .p,
            .api => part == .m1 or part == .m2 or part == .b1 or part == .b2 or part == .p,
            .scl, .scp, .dmi, .dmf => part == .none,
            _ => false,
        };
    }
};

/// The part of the track that moves, up to the stackers [cours p.125-126].
pub const Part = enum(u3) {
    none = 0,
    /// Everything from magazine 1.
    m1 = 1,
    /// Everything from magazine 2.
    m2 = 2,
    /// What has passed b1.
    b1 = 3,
    /// What has passed b2.
    b2 = 4,
    /// The punching track.
    p = 5,
    _,

    /// As they stand in the complementary code columns.
    pub fn codes(self: Part) []const u8 {
        return switch (self) {
            .none, _ => "  ",
            .m1 => "M1",
            .m2 => "M2",
            .b1 => "B1",
            .b2 => "B2",
            .p => "P ",
        };
    }
};

pub const Pocket = enum(u2) { stacker = 0, first = 1, second = 2, _ };

pub const Directive = packed struct(u20) {
    operation: Operation,
    part: Part = .none,
    pocket: Pocket = .stacker,
    _: u12 = 0,
};

/// 300 cards a minute [cours p.122].
const cycle: Time = 200 * std.time.ns_per_ms;
/// Between the marks and the next cycle, for the programme to look at them
/// [cours p.128].
const spare_time: Time = timing.cycles(1000);
/// (`card-cycle`)
const row_time: Time = (cycle - spare_time) / (card_module.group_rows + 1);

/// [cours p.128]
const mark = struct {
    const passed_b1 = 1;
    const passed_b2 = 2;
    const passed_to_punch = 3;
    const passed_punch = 4;
    const passed_b5 = 5;
    /// The last card has passed b1 and the operator has said that no more follow.
    const last_card = 6;
    /// From the text on checking [cours p.124-125] (`card-check`).
    const difference = 7;
};

const TrackCard = struct { card: Card = .{}, pocket: Pocket = .stacker };

/// Directives in code B.
const directives = struct {
    /// C.C. has the part of the track to move, or the pocket in its second column
    /// [cours p.128].
    pub fn assemble(sheet: *const Sheet) sheet_module.Error!u20 {
        try sheet.expectNoFunction();
        const operation = try sheet.operationNamed(Operation);
        if (operation.selectsPocket()) return @bitCast(Directive{
            .operation = operation,
            .pocket = if (std.mem.eql(u8, &sheet.codes, " 1")) .first else if (std.mem.eql(u8, &sheet.codes, " 2")) .second else return error.BadComplementaryCode,
        });
        const part: Part = for (std.enums.values(Part)) |part| {
            if (std.mem.eql(u8, &sheet.codes, part.codes())) break part;
        } else return error.BadComplementaryCode;
        if (!operation.moves(part)) return error.BadComplementaryCode;
        return @bitCast(Directive{ .operation = operation, .part = part });
    }

    pub fn list(characteristic: u20, _: Address) sheet_module.NotExpressible!Sheet {
        const directive: Directive = @bitCast(characteristic);
        var sheet: Sheet = try .of(directive.operation);
        if (directive.operation.selectsPocket()) {
            sheet.codes[1] = if (directive.pocket == .second) '2' else '1';
        } else sheet.codes = directive.part.codes()[0..2].*;
        return sheet;
    }
};

pub const CardUnit = struct {
    pub const presence: Presence = .takes_none;
    pub const code_b = directives;

    gpa: std.mem.Allocator,
    /// Has a punching track, and one for blank cards.
    punches: bool,
    /// Cards to read, or to punch.
    magazine: Deck = .{},
    /// The operator has said that the magazine holds the end of the file
    /// [cours p.127].
    end_of_file: bool = false,
    reading: [3]?TrackCard = @splat(null),
    inserting: [3]?TrackCard = @splat(null),
    punching: [3]?TrackCard = @splat(null),
    /// The stacker and the two pockets.
    stackers: [3]Deck = @splat(.{}),
    call: OperatorCall(Directive) = .{},
    /// When the track can move again.
    track_free: Time = 0,
    pass: Pass = .{},

    /// What happens while the cards move by one position.
    const Pass = struct {
        directive: Directive = .{ .operation = .api },
        marks: Catena = .blank,
        /// The card under b1, as it goes to core.
        read: ?[card_module.image_words]Catena = null,
        /// Whether register 0 finds the card to punch.
        punches: bool = false,
        /// The card under b2 or b5, to be compared with core.
        checked: ?Card = null,
        fetched: [2]Image = .{ .{}, .{} },
        /// Rows done, and transfers still on their way.
        rows: usize = 0,
        transfers: usize = 0,
    };

    /// 48 words in the order in which rows are fetched.
    const Image = struct {
        words: [card_module.image_words]Catena = undefined,
        len: [groups]usize = @splat(0),
    };

    const groups = card_module.image_words / card_module.group_rows;
    const image_register = 0;
    const check_register = 1;

    pub fn init(setup: port_module.Setup) port_module.Error!CardUnit {
        return .{ .gpa = setup.gpa, .punches = true };
    }

    pub fn initReader(setup: port_module.Setup) CardUnit {
        return .{ .gpa = setup.gpa, .punches = false };
    }

    pub fn deinit(self: *CardUnit) void {
        self.magazine.deinit(self.gpa);
        for (&self.stackers) |*stacker| stacker.deinit(self.gpa);
        self.* = undefined;
    }

    /// The operator fills the magazine with the last cards of a file, and says so.
    pub fn load(self: *CardUnit, deck: Deck) void {
        self.magazine.deinit(self.gpa);
        self.magazine = deck;
        self.end_of_file = true;
    }

    /// The cards to read, from the first.
    pub fn takeMedia(self: *CardUnit, previous: *CardUnit) void {
        std.mem.swap(Deck, &self.magazine, &previous.magazine);
        self.magazine.position = 0;
        self.end_of_file = previous.end_of_file;
    }

    pub fn takeStores(self: *CardUnit, previous: *CardUnit) void {
        std.mem.swap([3]Deck, &self.stackers, &previous.stackers);
    }

    pub fn cardsInTrack(self: *const CardUnit) usize {
        var count: usize = 0;
        for ([_][]const ?TrackCard{ &self.reading, &self.inserting, &self.punching }) |track| {
            for (track) |place| count += @intFromBool(place != null);
        }
        return count;
    }

    pub fn handle(self: *CardUnit, input: port_module.Input, port: *Port) port_module.Error!void {
        switch (input) {
            .directive => |bits| try self.start(@bitCast(bits), port),
            .woken => if (self.call.release()) |directive| try self.move(directive, port),
            .elapsed => {
                if (self.pass.rows < card_module.group_rows) {
                    self.passRow(port);
                    port.wait(row_time, 0);
                }
                self.pass.rows += 1;
                try self.conclude(port);
            },
            .word => |delivery| {
                const group = delivery.stream % groups;
                const image = &self.pass.fetched[delivery.stream / groups];
                image.words[@as(usize, group) * card_module.group_rows + image.len[group]] = delivery.word;
                image.len[group] += 1;
                self.pass.transfers -= 1;
                try self.conclude(port);
            },
            .stored => {
                self.pass.transfers -= 1;
                try self.conclude(port);
            },
            .obeyed => unreachable,
        }
    }

    fn start(self: *CardUnit, directive: Directive, port: *Port) std.mem.Allocator.Error!void {
        const needs_punch = directive.operation == .scp or directive.operation == .per or
            directive.part == .m2 or directive.part == .p;
        const known = directive.operation.moves(directive.part) and (self.punches or !needs_punch) and
            directive.operation.selectsPocket() == (directive.pocket == .first or directive.pocket == .second);
        // (`card-marks-ours`)
        if (!known) return port.finish(port_module.incident.with(17));
        switch (directive.operation) {
            .scl => if (self.reading[2]) |*passed| {
                passed.pocket = directive.pocket;
            },
            .scp => if (self.punching[2]) |*passed| {
                passed.pocket = directive.pocket;
            },
            .dmi => self.call.lamp = .red,
            .dmf => self.call.lamp = .green,
            .lec, .per, .api => {
                // The call holds back the next movement only [cours p.127].
                if (self.call.admit(directive)) |due| try self.move(due, port);
                return;
            },
            _ => unreachable,
        }
        port.finish(.blank);
    }

    /// With magazine 1 empty the track stands still, unless the file has ended, so
    /// that no gap comes between the cards [cours p.127] (`card-magazines`).
    fn move(self: *CardUnit, directive: Directive, port: *Port) std.mem.Allocator.Error!void {
        if (directive.part == .m1 and self.magazine.remaining() == 0 and !self.end_of_file) {
            return port.finish(port_module.incident);
        }
        self.pass = .{ .directive = directive };
        const pass = &self.pass;

        if (self.punches) {
            if (self.punching[2]) |leaving| try self.stack(leaving);
            if (self.punching[1]) |checked| {
                pass.marks = pass.marks.with(mark.passed_b5);
                if (directive.operation == .per) pass.checked = checked.card;
            }
            if (self.punching[0] != null) {
                pass.marks = pass.marks.with(mark.passed_punch);
                pass.punches = directive.operation == .per;
            }
            advance(&self.punching, null);
        }
        switch (directive.part) {
            .m1, .b1, .b2 => try self.moveReading(directive),
            .m2 => {
                self.punching[0] = self.inserting[2];
                // Magazine 2 is kept filled with blank cards.
                advance(&self.inserting, .{});
            },
            .p, .none, _ => {},
        }
        // A card left behind forgets the pocket it was meant for [cours p.125].
        if (directive.part == .m2 or directive.part == .p) if (self.reading[2]) |*left| {
            left.pocket = .stacker;
        };

        self.track_free = @max(port.now, self.track_free) + cycle;
        port.wait(self.track_free - cycle + row_time - port.now, 0);
    }

    fn advance(track: *[3]?TrackCard, entering: ?TrackCard) void {
        track[2] = track[1];
        track[1] = track[0];
        track[0] = entering;
    }

    fn moveReading(self: *CardUnit, directive: Directive) std.mem.Allocator.Error!void {
        const pass = &self.pass;
        if (self.reading[2]) |leaving| {
            if (self.punches) {
                pass.marks = pass.marks.with(mark.passed_to_punch);
                self.punching[0] = leaving;
            } else try self.stack(leaving);
        }
        self.reading[2] = null;
        if (directive.part == .b2) return;

        if (self.reading[1]) |checked| {
            pass.marks = pass.marks.with(mark.passed_b2);
            if (directive.operation == .lec) pass.checked = checked.card;
        }
        self.reading[2] = self.reading[1];
        self.reading[1] = null;
        if (directive.part == .b1) return;

        if (self.reading[0]) |read| {
            pass.marks = pass.marks.with(mark.passed_b1);
            if (directive.operation == .lec) pass.read = read.card.toImage();
        } else if (self.reading[2] != null and self.end_of_file) {
            pass.marks = pass.marks.with(mark.last_card);
        }
        self.reading[1] = self.reading[0];
        self.reading[0] = if (self.magazine.next()) |card| .{ .card = card } else null;
    }

    /// The cards pass sideways, so the brushes and the punch deal with all columns of
    /// a row at once: four words [cours p.124] (`card-transfers`).
    fn passRow(self: *CardUnit, port: *Port) void {
        const pass = &self.pass;
        const row = pass.rows;
        for (0..groups) |group| {
            const step: i8 = if (group + 1 < groups)
                card_module.group_rows
            else if (row + 1 < card_module.group_rows)
                1 - (groups - 1) * card_module.group_rows
            else
                1;
            if (pass.read) |*image| {
                port.write(.{ .register = image_register, .step = step }, image[group * card_module.group_rows + row]);
                pass.transfers += 1;
            }
            if (pass.punches) {
                port.read(.{ .register = image_register, .step = step, .stream = @intCast(group) });
                pass.transfers += 1;
            }
            if (pass.checked != null) {
                port.read(.{ .register = check_register, .step = step, .stream = @intCast(groups + group) });
                pass.transfers += 1;
            }
        }
    }

    fn conclude(self: *CardUnit, port: *Port) std.mem.Allocator.Error!void {
        const pass = &self.pass;
        if (pass.rows <= card_module.group_rows or pass.transfers > 0) return;
        if (pass.punches) {
            const punched = &self.punching[1].?.card;
            punched.* = punched.with(Card.fromImage(&pass.fetched[0].words));
        }
        if (pass.checked) |card| {
            if (!std.meta.eql(card, Card.fromImage(&pass.fetched[1].words))) pass.marks = pass.marks.with(mark.difference);
        }
        port.finish(pass.marks);
    }

    fn stack(self: *CardUnit, leaving: TrackCard) std.mem.Allocator.Error!void {
        try self.stackers[@backingInt(leaving.pocket)].cards.append(self.gpa, leaving.card);
    }
};
