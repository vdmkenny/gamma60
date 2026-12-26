//! Core access for the Program Distributor.
//!
//! One instruction may need several core transfers, and other elements use the
//! store between them. An instruction is therefore a transaction: a function of
//! the control state and of the words it has read so far. When it needs a word it
//! has not been given, it returns `error.Suspended` and its changes are dropped.
//! Once the word arrives it is run again from the start, with earlier accesses
//! answered from this journal. Each access reaches the store exactly once.

const std = @import("std");
const catena = @import("../word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const Request = @import("data_distributor.zig").Request;

pub const Error = error{ Suspended, TooManyTransfers };

pub const Journal = struct {
    /// No instruction needs more than a cut's seven accesses.
    answered: [16]Catena = undefined,
    len: usize = 0,
    cursor: usize = 0,
    pending: ?Access = null,

    pub const Access = struct { address: Address, operation: Request.Operation };

    pub fn read(self: *Journal, address: Address) Error!Catena {
        return self.access(.{ .address = address, .operation = .read });
    }

    pub fn write(self: *Journal, address: Address, word: Catena) Error!void {
        _ = try self.access(.{ .address = address, .operation = .{ .write = word } });
    }

    /// Records the answer to the pending access and rewinds for the next run.
    pub fn answer(self: *Journal, word: Catena) void {
        std.debug.assert(self.pending != null);
        self.answered[self.len] = word;
        self.len += 1;
        self.cursor = 0;
        self.pending = null;
    }

    fn access(self: *Journal, wanted: Access) Error!Catena {
        if (self.cursor < self.len) {
            defer self.cursor += 1;
            return self.answered[self.cursor];
        }
        if (self.len == self.answered.len) return error.TooManyTransfers;
        self.pending = wanted;
        return error.Suspended;
    }
};
