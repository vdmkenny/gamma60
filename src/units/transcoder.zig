//! Transcoder: turns cards, paper tape, printed lines and the two internal forms into
//! one another, character by character, following clichés that it fetches itself
//! [cours p.79-109, manual_1961 p.37-39].
//!
//! `translation.zig` has what it does to characters. This file has its traffic
//! with core. IBM cards are missing (`transcoder-missing`).

const std = @import("std");
const catena = @import("../word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const Instruction = @import("../word/instruction.zig").Instruction;
const card = @import("../media/card.zig");
const Group = card.Group;
const group_rows = card.group_rows;
const timing = @import("../central/timing.zig");
const Presence = @import("../central/program_distributor.zig").Presence;
const sheet_module = @import("../code_b/sheet.zig");
const Sheet = sheet_module.Sheet;
const port_module = @import("port.zig");
const Port = port_module.Port;
const code_matrix = @import("code_matrix.zig");
const translation_module = @import("translation.zig");
const Translation = translation_module.Translation;

/// Named by code B letters [cours p.96]. The values are ours (`code-a-values`).
pub const Operation = enum(u4) {
    /// Load half the code matrix.
    gmi = 1,
    /// Bull cards to processing.
    cat,
    /// Bull cards to storage.
    cam,
    /// Processing to Bull cards.
    tca,
    /// Processing to printer.
    tip,
    /// Processing to storage.
    tvm,
    /// Storage to processing.
    mvt,
    /// Storage to storage.
    mvm,
    /// Follow the clichés.
    rcl,
    /// End of translation.
    fin,
    /// Paper tape to processing.
    bpt,
    /// Processing to paper tape.
    tbp,
    _,

    fn forms(self: Operation) ?[2]translation_module.Form {
        return switch (self) {
            .cat => .{ .card, .processing },
            .cam => .{ .card, .storage },
            .tca => .{ .processing, .card },
            .tip => .{ .processing, .print },
            .tvm => .{ .processing, .storage },
            .mvt => .{ .storage, .processing },
            .mvm => .{ .storage, .storage },
            .bpt => .{ .tape, .processing },
            .tbp => .{ .processing, .tape },
            .gmi, .rcl, .fin, _ => null,
        };
    }

    pub fn isPhase(self: Operation) bool {
        return self.forms() != null;
    }

    /// The last zone of the code matrix that it can use, 0 if it needs none
    /// [cours p.93-94, p.96].
    pub fn lastZone(self: Operation) code_matrix.Zone {
        const pair = self.forms() orelse return 0;
        if (pair[0] == .tape or pair[1] == .tape) return 9;
        return if (self.usesCards()) 4 else 0;
    }

    pub fn usesCards(self: Operation) bool {
        const pair = self.forms() orelse return false;
        return pair[0] == .card or pair[1] == .card;
    }
};

pub const Directive = packed struct(u20) {
    operation: Operation,
    standard: translation_module.Standard = .none,
    plus_punched: bool = false,
    zone: code_matrix.Zone = 0,
    /// Right half of the matrix, for GMI.
    right_half: bool = false,
    restart: Restart = .none,
    _: u6 = 0,
};

/// How a directive uses the restart datum [cours p.96, p.105-108].
pub const Restart = enum(u2) {
    none = 0,
    /// RCL GE: start from the datum, which manages the input.
    input = 1,
    /// RCL GS: the same for the output.
    output = 2,
    /// FIN R: keep the state in the datum.
    keep = 3,
};

/// With the transfers this gives the 15 to 20 us a character that Bull prints
/// (`transcoder-speed`).
const character_time = timing.half_cycle;

const half_matrix = 64;

/// Directives in code B.
const directives = struct {
    /// C.C. is the standard form and S for punched plus signs, V the zone of the
    /// matrix [cours p.94-97, instructions_fr p.3].
    pub fn assemble(sheet: *const Sheet) sheet_module.Error!u20 {
        try sheet.expectNoFunction();
        const operation = try sheet.operationNamed(Operation);
        var translated: Directive = .{ .operation = operation };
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
            if (operation.lastZone() > 0) {
                const zone = try sheet.pair() orelse return error.BadVariable;
                if (zone < 1 or zone > operation.lastZone()) return error.BadVariable;
                translated.zone = @intCast(zone);
            }
        }
        // The restart datum [cours p.107-108].
        if (operation == .rcl and sheet.codes[0] == 'G') {
            translated.restart = switch (sheet.codes[1]) {
                'E' => .input,
                'S' => .output,
                else => return error.BadComplementaryCode,
            };
            return @bitCast(translated);
        }
        if (operation == .fin and std.mem.eql(u8, &sheet.codes, "R ")) {
            translated.restart = .keep;
            return @bitCast(translated);
        }
        const allowed: []const u8 = if (operation.usesCards()) " S" else " ";
        if (std.mem.findScalar(u8, allowed, sheet.codes[1]) == null) return error.BadComplementaryCode;
        if (!operation.isPhase() and operation != .gmi and sheet.codes[0] != ' ') return error.BadComplementaryCode;
        return @bitCast(translated);
    }

    pub fn list(characteristic: u20, _: Address) sheet_module.NotExpressible!Sheet {
        const directive: Directive = @bitCast(characteristic);
        var sheet: Sheet = try .of(directive.operation);
        if (directive.operation == .gmi) sheet.codes[0] = if (directive.right_half) 'D' else 'G';
        if (directive.operation.isPhase()) sheet.codes = .{ switch (directive.standard) {
            .none => ' ',
            .programmed => 'P',
            .normalised => 'N',
            _ => return error.NotExpressible,
        }, if (directive.plus_punched) 'S' else ' ' };
        switch (directive.restart) {
            .none => {},
            .input => sheet.codes = "GE".*,
            .output => sheet.codes = "GS".*,
            .keep => sheet.codes = "R ".*,
        }
        if (directive.operation.lastZone() > 0) sheet.setPair(directive.zone);
        return sheet;
    }
};

pub const Transcoder = struct {
    pub const presence: Presence = .takes_none;
    pub const code_b = directives;

    translation: Translation = .{},
    activity: Activity = .idle,
    /// Words on their way to core, sent one after the other.
    outbox: [group_rows]Catena = undefined,
    sent: usize = 0,
    to_send: usize = 0,
    /// The card group being read.
    group: Group = .{},
    received: u7 = 0,
    /// In use from an RCL with G until FIN.
    datum: ?Datum = null,
    zone_change: ZoneChange = .none,

    const Side = enum { input, output };

    /// Seven words that take the transcoder from one zone of core to the next in the
    /// middle of a word, and let it leave a translation and come back
    /// [cours p.105-109].
    const Datum = struct {
        side: Side,
        /// Words left in the zone.
        left: u8,
    };

    /// Words 5 to 7 of the datum: an instruction for the address of the next zone,
    /// the length of that zone, and an instruction that takes the register back to
    /// word 1.
    const ZoneChange = enum { none, address, length, return_to_start };

    const Activity = enum {
        idle,
        loading_matrix,
        /// Words 1 to 4 of the datum are on their way in, or out.
        restoring,
        keeping,
        translating,
        /// Waits for core to take the last output before going on.
        stalled,
        /// The directive is over once all output has gone.
        finishing,
    };

    const input_register = 0;
    const output_register = 1;
    /// For the clichés, and for the table that fills the matrix [cours p.88].
    const cliche_register = 2;
    const datum_register = 3;
    /// Of the datum, kept from FIN to RCL.
    const kept_words = 4;

    pub fn handle(self: *Transcoder, input: port_module.Input, port: *Port) port_module.Error!void {
        switch (input) {
            .woken => {},
            .directive => |bits| self.start(@bitCast(bits), port),
            .elapsed => self.proceed(port),
            .word => |delivery| self.receive(delivery.stream, delivery.word, port),
            .stored => {
                self.sent += 1;
                if (self.activity == .keeping) return self.keepNext(port);
                if (self.zoneIsOver(.output)) return self.changeZone(port);
                self.sendOn(port);
            },
            .obeyed => switch (self.zone_change) {
                .address => {
                    self.zone_change = .length;
                    port.read(.{ .register = datum_register, .stream = datum_register });
                },
                .return_to_start => {
                    self.zone_change = .none;
                    self.goOn(self.datum.?.side, port);
                },
                .none, .length => unreachable,
            },
        }
    }

    fn sendOn(self: *Transcoder, port: *Port) void {
        if (self.sent < self.to_send) return self.send(port);
        self.to_send = 0;
        switch (self.activity) {
            .stalled => {
                self.activity = .translating;
                self.proceed(port);
            },
            .finishing => self.drain(port),
            .idle, .loading_matrix, .restoring, .keeping, .translating => {},
        }
    }

    /// Counts a word of the zone that the datum manages. True if it was the last.
    fn zoneIsOver(self: *Transcoder, side: Side) bool {
        const datum = if (self.datum) |*datum| datum else return false;
        if (datum.side != side) return false;
        datum.left -= 1;
        return datum.left == 0;
    }

    fn changeZone(self: *Transcoder, port: *Port) void {
        const zone_over = 18;
        self.translation.marks = self.translation.marks.with(zone_over);
        self.zone_change = .address;
        port.read(.{ .register = datum_register, .stream = datum_register });
    }

    fn goOn(self: *Transcoder, side: Side, port: *Port) void {
        if (side == .output) self.sendOn(port) else self.proceed(port);
    }

    fn followDatum(self: *Transcoder, word: Catena, port: *Port) void {
        if (self.zone_change == .length) {
            self.zone_change = .return_to_start;
            self.datum.?.left = lengthIn(word) orelse return self.dropDatum(port);
            return port.read(.{ .register = datum_register, .stream = datum_register });
        }
        switch (Instruction.decode(word) catch return self.dropDatum(port)) {
            .register => |instruction| port.dictate(instruction, datum_register),
            else => self.dropDatum(port),
        }
    }

    /// The translation goes on past the zone if the datum is wrong
    /// (`restart-datum`).
    fn dropDatum(self: *Transcoder, port: *Port) void {
        const side = self.datum.?.side;
        self.datum = null;
        self.zone_change = .none;
        self.translation.marks = self.translation.marks.merged(port_module.incident);
        self.goOn(side, port);
    }

    /// At most 255 words [cours p.107].
    fn lengthIn(word: Catena) ?u8 {
        const length = std.math.cast(u8, word.toInt()) orelse return null;
        return if (length > 0) length else null;
    }

    fn restore(self: *Transcoder, port: *Port) void {
        self.activity = .idle;
        self.datum.?.left = lengthIn(self.outbox[0]) orelse return self.refuseDatum(port);
        self.translation.restore(self.outbox[1..kept_words].*) catch return self.refuseDatum(port);
        self.activity = .translating;
        self.proceed(port);
    }

    fn refuseDatum(self: *Transcoder, port: *Port) void {
        self.datum = null;
        port.finish(port_module.incident);
    }

    fn keepNext(self: *Transcoder, port: *Port) void {
        if (self.sent < kept_words) return port.write(.{ .register = datum_register }, self.outbox[self.sent]);
        self.to_send = 0;
        self.datum = null;
        self.activity = .idle;
        port.finish(self.translation.marks);
    }

    fn start(self: *Transcoder, directive: Directive, port: *Port) void {
        if (directive.operation.forms()) |forms| {
            self.translation.prepare(.{
                .input = forms[0],
                .output = forms[1],
                .standard = directive.standard,
                .plus_punched = directive.plus_punched,
                .zone = directive.zone,
            });
            return self.finish(port);
        }
        switch (directive.operation) {
            .gmi => {
                self.activity = .loading_matrix;
                self.received = if (directive.right_half) half_matrix else 0;
                port.read(.{ .register = cliche_register });
            },
            .rcl => {
                self.translation.marks = .blank;
                const phase = self.translation.phase orelse return port.finish(port_module.incident);
                // The datum has no room for the columns of a card (`restart-datum`).
                const on_cards = phase.input == .card or phase.output == .card;
                if (directive.restart != .none and on_cards) return port.finish(port_module.incident);
                self.received = 0;
                self.datum = switch (directive.restart) {
                    .input => .{ .side = .input, .left = 0 },
                    .output => .{ .side = .output, .left = 0 },
                    .none => {
                        self.activity = .translating;
                        return self.proceed(port);
                    },
                    .keep => return port.finish(port_module.incident),
                };
                self.activity = .restoring;
                port.read(.{ .register = datum_register, .stream = datum_register });
            },
            .fin => {
                if (directive.restart == .keep) {
                    const datum = self.datum orelse return port.finish(port_module.incident);
                    self.outbox[0] = .fromInt(datum.left);
                    self.outbox[1..kept_words].* = self.translation.keep();
                    self.activity = .keeping;
                    self.sent = 0;
                    return self.keepNext(port);
                }
                self.translation.close();
                self.datum = null;
                self.finish(port);
            },
            else => port.finish(port_module.incident),
        }
    }

    fn receive(self: *Transcoder, stream: u3, word: Catena, port: *Port) void {
        if (self.activity == .loading_matrix) {
            self.translation.matrix.load(self.received, word);
            if (self.received % half_matrix == half_matrix - 1) {
                self.activity = .idle;
                return port.finish(.blank);
            }
            self.received += 1;
            return port.read(.{ .register = cliche_register });
        }
        if (self.activity == .restoring) {
            self.outbox[self.received] = word;
            self.received += 1;
            if (self.received < kept_words) return port.read(.{ .register = datum_register, .stream = datum_register });
            return self.restore(port);
        }
        if (stream == datum_register) {
            return self.followDatum(word, port);
        }
        if (stream == cliche_register) {
            self.translation.feedCliche(word);
        } else if (self.translation.phase.?.input == .card) {
            self.group.setRow(self.received, word);
            self.received += 1;
            if (self.received < group_rows) return port.read(.{ .register = input_register, .stream = input_register });
            self.translation.feedCard(self.group);
        } else {
            self.translation.feedInput(word);
            if (self.zoneIsOver(.input)) return self.changeZone(port);
        }
        self.proceed(port);
    }

    fn proceed(self: *Transcoder, port: *Port) void {
        if (self.to_send == 0 and self.fillOutbox()) self.send(port);
        if (self.translation.hasOutput()) {
            self.activity = .stalled;
            return;
        }
        const outcome = self.translation.step() catch |err| switch (err) {
            error.WantsInput => {
                self.received = 0;
                return port.read(.{ .register = input_register, .stream = input_register });
            },
            error.WantsCliche => return port.read(.{ .register = cliche_register, .stream = cliche_register }),
        };
        switch (outcome) {
            .working => port.wait(character_time, 0),
            .returned => self.finish(port),
        }
    }

    fn fillOutbox(self: *Transcoder) bool {
        self.sent = 0;
        if (self.translation.takeWord()) |word| {
            self.outbox[0] = word;
            self.to_send = 1;
        } else if (self.translation.takeCard()) |group| {
            for (&self.outbox, 0..) |*row, index| row.* = group.row(index);
            self.to_send = group_rows;
        }
        return self.to_send > 0;
    }

    fn send(self: *Transcoder, port: *Port) void {
        port.write(.{ .register = output_register }, self.outbox[self.sent]);
    }

    fn finish(self: *Transcoder, port: *Port) void {
        self.activity = .finishing;
        if (self.to_send == 0) self.drain(port);
    }

    /// The next unit may need the results, so they go to core first [cours p.99].
    fn drain(self: *Transcoder, port: *Port) void {
        if (self.fillOutbox()) return self.send(port);
        self.activity = .idle;
        port.finish(self.translation.marks);
    }
};
