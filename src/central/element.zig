//! Element numbers. What stands behind each number is not the central unit's concern.

const std = @import("std");

/// Number held in the 7-bit element number register [cours p.53].
pub const Number = u7;
pub const max_elements = std.math.maxInt(Number) + 1;
pub const Set = std.StaticBitSet(max_elements);
