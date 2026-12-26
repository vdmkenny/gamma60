//! What connects an element to the central unit. An element receives inputs and
//! answers with orders; it never reaches into the rest of the machine.

const std = @import("std");
const Catena = @import("../word/catena.zig").Catena;
const instruction_word = @import("../word/instruction.zig");
const RegisterInstruction = instruction_word.RegisterInstruction;
const Selector = instruction_word.Selector;
const Stream = @import("../central/data_distributor.zig").Stream;
const Time = @import("../central/timing.zig").Time;
const Bank = @import("tape_drive.zig").Bank;

pub const Error = std.mem.Allocator.Error;

/// What a unit is built with.
pub const Setup = struct {
    gpa: std.mem.Allocator,
    /// Its number within its family.
    index: u7,
    /// Shared by the tape selectors.
    drives: *Bank,
};

pub const Input = union(enum) {
    /// The 20 bits of a directive, with any operand already resolved.
    directive: u20,
    /// A word the element asked for.
    word: struct { stream: Stream, word: Catena },
    /// A word the element sent has been written.
    stored,
    /// The delay started under this label is over.
    elapsed: Stream,
    /// Something outside the machine has changed, such as an operator's action.
    woken,
    /// The dictated instruction has been carried out.
    obeyed,
};

/// Position of the mark that groups all of an element's incidents [cours p.78].
pub const incident_position = 24;
pub const incident: Catena = .marked(&.{incident_position});

/// Beside a machine that needs the operator: green after a normal end, red after an
/// incident [cours p.135, p.148].
pub const Lamp = enum { off, green, red };

pub const Port = struct {
    now: Time,
    /// Which of the unit's elements the next orders speak for. Only tape selectors
    /// have two.
    side: u1 = 0,
    buffer: [capacity]Sent = undefined,
    len: usize = 0,

    /// The card reader-punch asks for the most at once: a row to punch, one to check
    /// and a delay.
    const capacity = 9;

    pub const Sent = struct { side: u1, order: Order };

    pub const Access = struct { register: u2, step: i8 = 1, stream: Stream = 0 };

    pub const Order = union(enum) {
        read: Access,
        write: struct { access: Access, word: Catena },
        wait: struct { duration: Time, label: Stream },
        /// An instruction for the Program Distributor to carry out for the unit, found
        /// just before the address in this register [cours p.107].
        dictate: struct { instruction: RegisterInstruction, register: u2 },
        /// The directive is done. Raises a request with this qualitative word.
        finish: Catena,
    };

    pub fn orders(self: *const Port) []const Sent {
        return self.buffer[0..self.len];
    }

    pub fn read(self: *Port, access: Access) void {
        self.give(.{ .read = access });
    }

    pub fn write(self: *Port, access: Access, word: Catena) void {
        self.give(.{ .write = .{ .access = access, .word = word } });
    }

    /// Transfers `count` words on streams 0 up. A held register returns to its
    /// first value with the last word [cours p.66] (`held-registers`).
    pub fn readAll(self: *Port, selector: Selector, first_stream: Stream, count: u3) void {
        for (0..count) |index| self.read(accessAt(selector, first_stream, index, count));
    }

    pub fn writeAll(self: *Port, selector: Selector, words: []const Catena) void {
        for (words, 0..) |word, index| self.write(accessAt(selector, 0, index, words.len), word);
    }

    pub fn wait(self: *Port, duration: Time, label: Stream) void {
        self.give(.{ .wait = .{ .duration = duration, .label = label } });
    }

    pub fn dictate(self: *Port, instruction: RegisterInstruction, register: u2) void {
        self.give(.{ .dictate = .{ .instruction = instruction, .register = register } });
    }

    pub fn finish(self: *Port, qualitative: Catena) void {
        self.give(.{ .finish = qualitative });
    }

    fn accessAt(selector: Selector, first_stream: Stream, index: usize, count: usize) Access {
        const last = index + 1 == count;
        return .{
            .register = selector.register,
            .step = if (selector.held and last) 1 - @as(i8, @intCast(count)) else 1,
            .stream = first_stream + @as(Stream, @intCast(index)),
        };
    }

    fn give(self: *Port, order: Order) void {
        self.buffer[self.len] = .{ .side = self.side, .order = order };
        self.len += 1;
    }
};
