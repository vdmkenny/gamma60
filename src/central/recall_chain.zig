//! The recall chain (chaîne de reprise): a queue of sequences waiting for an
//! element, linked through the blank word that follows each cut.
//!
//! Real elements, virtual elements and the Program Distributor each have one, and
//! "practically the same circuits" handle all three [davous p.8]. Registers B and
//! C are kept in the central unit here (`recall-registers`).

const catena = @import("../word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const journal = @import("journal.zig");

pub const RecallChain = struct {
    /// Register B: the next sequence to resume, 0 when none waits [cours p.26].
    first: Address = 0,
    /// Register C: the last sequence waiting [cours p.26].
    last: Address = 0,

    pub fn append(self: *RecallChain, core: *journal.Journal, sequence: Address) journal.Error!void {
        if (self.last == 0) {
            self.first = sequence;
        } else {
            try core.write(self.last, .{ .address = sequence });
        }
        self.last = sequence;
    }

    /// Removes the sequence at the head and blanks its link word.
    pub fn take(self: *RecallChain, core: *journal.Journal) journal.Error!?Address {
        if (self.first == 0) return null;
        const sequence = self.first;
        self.first = (try core.read(sequence)).address;
        try core.write(sequence, .blank);
        if (self.first == 0) self.last = 0;
        return sequence;
    }
};

const std = @import("std");
const CoreStore = @import("core_store.zig").CoreStore;

/// Runs a chain operation to completion against a store with no other user.
fn settle(chain: *RecallChain, core: *CoreStore, operation: union(enum) { append: Address, take }) !?Address {
    var accesses: journal.Journal = .{};
    while (true) {
        var attempt = chain.*;
        const result: journal.Error!?Address = switch (operation) {
            .append => |sequence| if (attempt.append(&accesses, sequence)) |_| null else |err| err,
            .take => attempt.take(&accesses),
        };
        if (result) |sequence| {
            chain.* = attempt;
            return sequence;
        } else |err| if (err != error.Suspended) return err;
        const access = accesses.pending.?;
        accesses.answer(switch (access.operation) {
            .read => try core.read(access.address),
            .write => |word| blk: {
                try core.write(access.address, word);
                break :blk word;
            },
        });
    }
}

test "plate 3: the arithmetic unit's chain is built and used [cours p.25-26]" {
    const gpa = std.testing.allocator;
    var core: CoreStore = try .init(gpa, 2);
    defer core.deinit(gpa);
    var chain: RecallChain = .{};

    _ = try settle(&chain, &core, .{ .append = 541 });
    try std.testing.expectEqual(RecallChain{ .first = 541, .last = 541 }, chain);
    _ = try settle(&chain, &core, .{ .append = 113 });
    try std.testing.expectEqual(113, (try core.read(541)).address);
    _ = try settle(&chain, &core, .{ .append = 5648 });
    try std.testing.expectEqual(5648, (try core.read(113)).address);
    try std.testing.expectEqual(RecallChain{ .first = 541, .last = 5648 }, chain);

    try std.testing.expectEqual(541, try settle(&chain, &core, .take));
    try std.testing.expectEqual(RecallChain{ .first = 113, .last = 5648 }, chain);
    try std.testing.expect((try core.read(541)).isBlank());
    try std.testing.expectEqual(113, try settle(&chain, &core, .take));
    try std.testing.expectEqual(5648, try settle(&chain, &core, .take));
    try std.testing.expectEqual(RecallChain{}, chain);
    try std.testing.expectEqual(null, try settle(&chain, &core, .take));
}
