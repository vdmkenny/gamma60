//! How a unit calls its operator: a lamp, and the order that is held back until the
//! operator has pressed the start button [cours p.127, p.135].

const Lamp = @import("port.zig").Lamp;

pub fn OperatorCall(comptime Order: type) type {
    return struct {
        lamp: Lamp = .off,
        held: ?Order = null,

        const Self = @This();

        /// The order, if it can begin at once.
        pub fn admit(self: *Self, order: Order) ?Order {
            if (self.lamp == .off) return order;
            self.held = order;
            return null;
        }

        /// The order that was held back, once the lamp is out.
        pub fn release(self: *Self) ?Order {
            if (self.lamp != .off) return null;
            defer self.held = null;
            return self.held;
        }
    };
}
