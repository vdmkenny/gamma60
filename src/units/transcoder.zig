//! Transcoder: turns cards, printed lines and the two internal forms into one
//! another, character by character, following clichés that it fetches itself
//! [cours p.79-109, manual_1961 p.37-39].
//!
//! `translation.zig` has what it does to characters. This file has its traffic
//! with core. Paper tape and IBM cards are missing (`transcoder-missing`).

const std = @import("std");
const Catena = @import("../word/catena.zig").Catena;
const card = @import("../media/card.zig");
const Group = card.Group;
const group_rows = card.group_rows;
const timing = @import("../central/timing.zig");
const port_module = @import("port.zig");
const Port = port_module.Port;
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
            .gmi, .rcl, .fin, _ => null,
        };
    }

    pub fn isPhase(self: Operation) bool {
        return self.forms() != null;
    }

    /// Whether cards take part, for which the code matrix is needed.
    pub fn usesCards(self: Operation) bool {
        const pair = self.forms() orelse return false;
        return pair[0] == .card or pair[1] == .card;
    }
};

pub const Directive = packed struct(u20) {
    operation: Operation,
    standard: translation_module.Standard = .none,
    plus_punched: bool = false,
    /// Quarter of the matrix, counted from 0.
    quarter: u2 = 0,
    /// Right half of the matrix, for GMI.
    right_half: bool = false,
    _: u10 = 0,
};

/// With the transfers this gives the 15 to 20 us a character that Bull prints
/// (`transcoder-speed`).
const character_time = timing.half_cycle;

const half_matrix = 64;

pub const Transcoder = struct {
    translation: Translation = .{},
    activity: Activity = .idle,
    /// Words on their way to core, sent one after the other.
    outbox: [group_rows]Catena = undefined,
    sent: usize = 0,
    to_send: usize = 0,
    /// The card group being read.
    group: Group = .{},
    received: u7 = 0,

    const Activity = enum {
        idle,
        loading_matrix,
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

    pub fn handle(self: *Transcoder, input: port_module.Input, port: *Port) void {
        switch (input) {
            .woken => {},
            .directive => |bits| self.start(@bitCast(bits), port),
            .elapsed => self.proceed(port),
            .word => |delivery| self.receive(delivery.stream, delivery.word, port),
            .stored => {
                self.sent += 1;
                if (self.sent < self.to_send) return self.send(port);
                self.to_send = 0;
                switch (self.activity) {
                    .stalled => {
                        self.activity = .translating;
                        self.proceed(port);
                    },
                    .finishing => self.drain(port),
                    .idle, .loading_matrix, .translating => {},
                }
            },
        }
    }

    fn start(self: *Transcoder, directive: Directive, port: *Port) void {
        if (directive.operation.forms()) |forms| {
            self.translation.prepare(.{
                .input = forms[0],
                .output = forms[1],
                .standard = directive.standard,
                .plus_punched = directive.plus_punched,
                .quarter = directive.quarter,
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
                if (self.translation.phase == null) return port.finish(port_module.incident);
                self.activity = .translating;
                self.proceed(port);
            },
            .fin => {
                self.translation.close();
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
        if (stream == cliche_register) {
            self.translation.feedCliche(word);
        } else if (self.translation.phase.?.input == .card) {
            self.group.setRow(self.received, word);
            self.received += 1;
            if (self.received < group_rows) return port.read(.{ .register = input_register, .stream = input_register });
            self.translation.feedCard(self.group);
        } else {
            self.translation.feedInput(word);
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
