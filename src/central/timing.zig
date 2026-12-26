//! Simulated time and the machine's basic rhythm.

const std = @import("std");

/// Instants and durations, in nanoseconds.
pub const Time = u64;

/// One core cycle [manual_1961 p.23, davous p.17] (`core-cycle`).
pub const cycle: Time = 10 * std.time.ns_per_us;

/// Shifts take half a cycle per position [cours p.121].
pub const half_cycle = cycle / 2;

pub fn cycles(count: u64) Time {
    return count * cycle;
}

/// The start of the first cycle that begins at or after `time`.
pub fn nextCycle(time: Time) Time {
    return std.mem.alignForwardAnyAlign(Time, time, cycle);
}
