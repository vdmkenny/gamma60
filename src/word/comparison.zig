//! The six comparison marks. The central directive CB, the arithmetic, logic and
//! comparison units all report an order in positions 1 to 6 with the same meaning
//! [cours p.56, p.72, p.77, p.119].

const std = @import("std");
const Catena = @import("catena.zig").Catena;

/// Marks for "left is `order` right": 1 >, 2 <, 3 =, 4 >=, 5 <=, 6 !=.
pub fn marks(order: std.math.Order) Catena {
    return .marked(switch (order) {
        .gt => &.{ 1, 4, 6 },
        .lt => &.{ 2, 5, 6 },
        .eq => &.{ 3, 4, 5 },
    });
}
