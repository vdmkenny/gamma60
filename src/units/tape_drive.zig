//! Magnetic tape drive (dérouleur): the equipment a tape selector connects to. It
//! rewinds, and waits for the operator, without the selector's help
//! [cours p.147-148].

const std = @import("std");
const Tape = @import("../media/tape.zig").Tape;

const Time = @import("../central/timing.zig").Time;
const port = @import("port.zig");

/// Time to stop, and to gather speed [davous p.23] (`tape-start-time`).
pub const stopping_time: Time = std.time.ns_per_ms;

pub const count = 48;
/// Drives are numbered 1 to 48 [cours p.145].
pub const Number = u6;

pub const Drive = struct {
    tape: ?Tape = null,
    /// The switch that forbids recording [cours p.144].
    write_protected: bool = false,
    /// The selector now running the tape.
    operated_by: ?u4 = null,
    stopped_at: Time = 0,
    rewound_at: Time = 0,
    lamp: port.Lamp = .off,

    pub fn deinit(self: *Drive) void {
        if (self.tape) |*tape| tape.deinit();
        self.* = undefined;
    }

    pub fn isBusy(self: *const Drive, now: Time) bool {
        return now < self.rewound_at or self.lamp != .off;
    }

    /// Rewinds at 3 m/s against 1.9 m/s for reading [cours p.139].
    pub fn rewind(self: *Drive, now: Time) void {
        const tape = if (self.tape) |*mounted| mounted else return;
        self.rewound_at = @max(now, self.stopped_at) + tape.travelled * 19 / 30;
        tape.rewind();
    }

    /// Back at rest, with its tape rewound.
    fn restart(self: *Drive) void {
        if (self.tape) |*tape| tape.rewind();
        self.* = .{ .tape = self.tape, .write_protected = self.write_protected };
    }

    /// The operator is done and shuts the door, which puts out the lamp
    /// [cours p.148]. Does nothing while the tape is still rewinding.
    pub fn closeDoor(self: *Drive, now: Time) void {
        if (now >= self.rewound_at) self.lamp = .off;
    }
};

pub const Bank = struct {
    drives: [count]Drive = @splat(.{}),

    pub fn deinit(self: *Bank) void {
        for (&self.drives) |*drive| drive.deinit();
    }

    pub fn restart(self: *Bank) void {
        for (&self.drives) |*drive| drive.restart();
    }

    pub fn at(self: *Bank, number: Number) *Drive {
        return &self.drives[number - 1];
    }
};
