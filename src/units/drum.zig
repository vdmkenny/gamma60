//! Magnetic drum: 128 tracks of 200 words, turning whether used or not
//! [cours p.152-154, davous p.21].

const std = @import("std");
const catena = @import("../word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const timing = @import("../central/timing.zig");
const Time = timing.Time;
const Presence = @import("../central/program_distributor.zig").Presence;
const sheet_module = @import("../code_b/sheet.zig");
const Sheet = sheet_module.Sheet;
const OperandDirective = @import("../word/instruction.zig").OperandDirective;
const port_module = @import("port.zig");
const Port = port_module.Port;

pub const tracks = 128;
pub const words_per_track = 200;

/// (`drum-size`)
pub const capacity = tracks * words_per_track;

/// Word positions around the drum, counting the gap for switching tracks.
const positions = 204;
/// (`drum-speed`)
pub const revolution: Time = 20 * std.time.ns_per_ms;

/// Raised when a transfer would run past the last track [cours p.154].
const past_end: Catena = .marked(&.{23});

/// Named by code B letters: drum address, core to drum, drum to core
/// [cours p.153]. The values are ours (`code-a-values`).
pub const Operation = enum(u3) { dao = 0, trt = 1, ttr = 2, _ };

pub const Directive = packed struct(u20) {
    /// A drum address for DAO, a length for the transfers.
    operand: Address,
    _: u2 = 0,
    operation: Operation,
};

/// Drum address in code A. Code B numbers the words 0 to 25,599 instead
/// [cours p.154].
pub const Location = packed struct(u15) {
    position: u8 = 0,
    track: u7 = 0,

    pub fn fromIndex(index: Address) error{NoSuchLocation}!Location {
        if (index >= capacity) return error.NoSuchLocation;
        return .{ .position = @intCast(index % words_per_track), .track = @intCast(index / words_per_track) };
    }

    pub fn toIndex(self: Location) Address {
        return @as(Address, self.track) * words_per_track + self.position;
    }

    pub fn exists(self: Location) bool {
        return self.position < words_per_track;
    }

    fn isLast(self: Location) bool {
        return self.toIndex() == capacity - 1;
    }

    /// Steps by 1, or by 57 from the end of a track [cours p.154].
    fn next(self: Location) Location {
        const step: Address = if (self.position == words_per_track - 1) 57 else 1;
        return @bitCast(@as(Address, @bitCast(self)) +% step);
    }
};

/// Directives in code B, where drum addresses are plain numbers. An address function
/// refers to core, so what comes with one is left alone [cours p.154].
const directives = struct {
    pub fn assemble(sheet: *const Sheet) sheet_module.Error!u20 {
        const operation = try sheet.operationNamed(Operation);
        if (operation != .dao or sheet.hasFunction()) return sheet_module.pack(operation, try sheet.operand());
        const location: Location = try .fromIndex(try sheet.number());
        return sheet_module.pack(operation, .{ .address = @bitCast(location) });
    }

    pub fn list(characteristic: u20, line: Address) sheet_module.NotExpressible!Sheet {
        const directive: OperandDirective = @bitCast(characteristic);
        const operation: Operation = @fromBackingInt(directive.code);
        var operand = directive.operand;
        if (operation == .dao and !operand.relative and !operand.substituted) {
            const location: Location = @bitCast(operand.address);
            if (!location.exists()) return error.NotExpressible;
            operand.address = location.toIndex();
        }
        return (try Sheet.of(operation)).withOperand(operand, line);
    }
};

pub const Drum = struct {
    pub const presence: Presence = .takes_operand;
    pub const code_b = directives;

    gpa: std.mem.Allocator,
    surface: []Catena,
    /// RAE: the next drum address. Kept between directives [cours p.153].
    location: Location = .{},
    operation: Operation = undefined,
    /// RL: words still to transfer.
    remaining: Address = 0,
    /// The word between the drum and core: on its way out when writing the drum,
    /// waiting for core to take it when reading.
    link: ?Catena = null,
    /// The word passing under the head.
    shifting: Catena = .blank,
    /// The head is waiting for core to deliver a word.
    starved: bool = false,
    ended_early: bool = false,

    const Label = enum(u3) { position_begins, position_ends };

    pub fn init(setup: port_module.Setup) port_module.Error!Drum {
        const surface = try setup.gpa.alloc(Catena, capacity);
        @memset(surface, .blank);
        return .{ .gpa = setup.gpa, .surface = surface };
    }

    pub fn deinit(self: *Drum) void {
        self.gpa.free(self.surface);
        self.* = undefined;
    }

    pub fn takeStores(self: *Drum, previous: *Drum) void {
        std.mem.swap([]Catena, &self.surface, &previous.surface);
    }

    pub fn handle(self: *Drum, input: port_module.Input, port: *Port) port_module.Error!void {
        switch (input) {
            .woken, .obeyed => {},
            .directive => |bits| self.start(@bitCast(bits), port),
            .word => |delivery| {
                self.link = delivery.word;
                if (self.starved) self.seek(port);
            },
            .stored => {
                self.link = null;
                if (self.remaining == 0) self.finish(port);
            },
            .elapsed => |label| switch (@as(Label, @fromBackingInt(@intCast(label)))) {
                .position_begins => self.enterPosition(port),
                .position_ends => self.leavePosition(port),
            },
        }
    }

    fn start(self: *Drum, directive: Directive, port: *Port) void {
        self.operation = directive.operation;
        self.ended_early = false;
        switch (directive.operation) {
            .dao => {
                self.location = @bitCast(directive.operand);
                port.finish(if (self.location.exists()) .blank else port_module.incident);
            },
            .trt, .ttr => {
                self.remaining = directive.operand;
                if (self.remaining == 0) return self.finish(port);
                self.link = null;
                if (self.operation == .trt) port.read(.{ .register = 0 });
                self.seek(port);
            },
            _ => port.finish(port_module.incident),
        }
    }

    /// When writing, the link register is emptied as the head reaches the
    /// position, so core has a whole position to deliver the next word.
    fn enterPosition(self: *Drum, port: *Port) void {
        if (self.operation == .trt) {
            self.shifting = self.link.?;
            self.link = null;
            if (self.remaining > 1) port.read(.{ .register = 0 });
        }
        port.wait(self.untilEnd(port.now), @backingInt(Label.position_ends));
    }

    fn leavePosition(self: *Drum, port: *Port) void {
        const cell = &self.surface[self.location.toIndex()];
        if (self.operation == .trt) {
            cell.* = self.shifting;
        } else {
            // Core has not taken the previous word: read again a turn later.
            if (self.link != null) return self.seek(port);
            self.link = cell.*;
            port.write(.{ .register = 0 }, cell.*);
        }

        self.remaining -= 1;
        if (self.remaining > 0 and self.location.isLast()) {
            self.ended_early = true;
            self.remaining = 0;
        }
        self.location = self.location.next();
        if (self.remaining > 0) self.seek(port) else if (self.operation == .trt) self.finish(port);
    }

    /// The final drum address comes back in the qualitative word [cours p.153].
    fn finish(self: *Drum, port: *Port) void {
        const location: Catena = .{ .address = @bitCast(self.location) };
        port.finish(if (self.ended_early) location.merged(past_end) else location);
    }

    fn seek(self: *Drum, port: *Port) void {
        self.starved = self.operation == .trt and self.link == null;
        if (self.starved) return;
        port.wait(self.untilBeginning(port.now), @backingInt(Label.position_begins));
    }

    fn untilBeginning(self: *const Drum, now: Time) Time {
        const offset = edge(self.location.position);
        const angle = now % revolution;
        return if (offset >= angle) offset - angle else offset + revolution - angle;
    }

    fn untilEnd(self: *const Drum, now: Time) Time {
        return edge(self.location.position + 1) - now % revolution;
    }

    /// When the leading edge of a position passes the head, from the start of
    /// the turn. Computed from the turn so that rounding never accumulates.
    fn edge(position: Time) Time {
        return position * revolution / positions;
    }
};

test "code B and code A drum addresses [cours p.154]" {
    try std.testing.expectEqual(256, @as(Address, @bitCast(try Location.fromIndex(200))));
    const end_of_track: Location = try .fromIndex(199);
    try std.testing.expectEqual(try Location.fromIndex(200), end_of_track.next());
    try std.testing.expectError(error.NoSuchLocation, Location.fromIndex(25_600));
}
