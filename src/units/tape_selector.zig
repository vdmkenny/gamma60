//! Magnetic tape selector (unisélecteur): the control circuits that up to twelve
//! drives share [cours p.144-151, manual_1961 p.53-55].
//!
//! It is two elements to the Program Distributor. While one runs a block the other
//! can already hold the order for the next, so the tape need not stop between
//! blocks [cours p.148].

const std = @import("std");
const catena = @import("../word/catena.zig");
const Address = catena.Address;
const Catena = catena.Catena;
const OperandDirective = @import("../word/instruction.zig").OperandDirective;
const tape_module = @import("../media/tape.zig");
const Direction = tape_module.Direction;
const Tape = tape_module.Tape;
const word_time = tape_module.word_time;
const Time = @import("../central/timing.zig").Time;
const sheet_module = @import("../code_b/sheet.zig");
const Sheet = sheet_module.Sheet;
const port_module = @import("port.zig");
const Port = port_module.Port;
const tape_drive = @import("tape_drive.zig");
const Drive = tape_drive.Drive;

/// Named by code B letters [cours p.146]. The values are ours (`code-a-values`).
/// Seven directives name a drive; the four others share the eighth code, which
/// just fills the three bits available.
pub const Operation = enum(u3) {
    /// Prepare to record.
    ecr = 0,
    /// Prepare to read forwards.
    lav = 1,
    /// Prepare to read backwards.
    lar = 2,
    /// Rewind.
    reb = 3,
    /// Rewind and call the operator.
    rem = 4,
    /// Call the operator.
    man = 5,
    /// Call the operator after an incident.
    mai = 6,
    execute = 7,
};

/// Directives that run the tape, held in the address part.
pub const Execution = enum(u15) {
    /// Read or record a block.
    tra = 0,
    /// Read a block without sending it to core.
    sau = 1,
    /// Erase a stretch.
    eff = 2,
    /// Record a mark block.
    ecm = 3,
    _,
};

/// Combinations of the qualitative word [cours p.150-151]. 24 groups what needs a
/// person and 23 what a program can repair.
const mark = struct {
    const circuits: Catena = .marked(&.{24});
    const wrong_call: Catena = .marked(&.{ 24, 17 });
    const drive_fault: Catena = .marked(&.{ 24, 22 });
    /// (`protection-mark`)
    const write_protected: Catena = .marked(&.{ 23, 16 });
    const bad_block: Catena = .marked(&.{ 23, 18 });
    const mark_block: Catena = .marked(&.{ 23, 19 });
    const tape_end: Catena = .marked(&.{ 23, 20 });
    const busy: Catena = .marked(&.{ 23, 21 });
};

const Mode = enum {
    record,
    read_forward,
    read_backward,

    fn direction(self: Mode) Direction {
        return if (self == .read_backward) .backward else .forward;
    }
};

/// Drives 1 to 24 that each of the five selectors of a group reaches
/// [cours p.145].
const reach = [5][2]tape_drive.Number{ .{ 1, 12 }, .{ 1, 12 }, .{ 5, 16 }, .{ 13, 24 }, .{ 13, 24 } };
const drives_per_group = 24;

/// Directives in code B. Only those that name a drive have an operand
/// [cours p.146-147].
const directives = struct {
    pub fn assemble(sheet: *const Sheet) sheet_module.Error!u20 {
        if (sheet.operationNamed(Execution)) |execution| {
            try sheet.expectNoOperand();
            return sheet_module.pack(Operation.execute, .{ .address = @backingInt(execution) });
        } else |_| return sheet_module.pack(try sheet.operationNamed(Operation), try sheet.operand());
    }

    pub fn list(characteristic: u20, line: Address) sheet_module.NotExpressible!Sheet {
        const directive: OperandDirective = @bitCast(characteristic);
        const operation: Operation = @fromBackingInt(directive.code);
        if (operation != .execute) return (try Sheet.of(operation)).withOperand(directive.operand, line);
        return .of(@as(Execution, @fromBackingInt(directive.operand.address)));
    }

    pub fn hasOperand(characteristic: u20) bool {
        const directive: OperandDirective = @bitCast(characteristic);
        return directive.code != @backingInt(Operation.execute);
    }
};

pub const TapeSelector = struct {
    pub const code_b = directives;

    gpa: std.mem.Allocator,
    /// 1 to 10, in two groups of five.
    number: u4,
    drives: *tape_drive.Bank,
    /// Where a block to record is gathered.
    buffer: []Catena,
    /// Kept through cuts [cours p.146].
    connection: ?Connection = null,
    /// Orders given to each element and not begun.
    waiting: [2]?Order = @splat(null),
    /// Whose order came first when both wait.
    earliest: u1 = 0,
    running: ?Run = null,

    const Connection = struct { drive: tape_drive.Number, mode: Mode };

    const Order = union(enum) {
        execute: Execution,
        service: struct { operation: Operation, drive: tape_drive.Number },
    };

    /// One passage of the tape.
    const Run = struct {
        side: u1,
        drive: tape_drive.Number,
        mode: Mode,
        execution: Execution,
        /// What passes under the heads when reading, null past the last block.
        item: ?tape_module.Item = null,
        /// Words sent to core, or asked from it.
        count: usize = 0,
        /// Requests that core has yet to answer.
        unanswered: usize = 0,
        marks: Catena = .blank,
    };

    const Label = enum(u3) { begins, word, ends, drive_free };

    pub fn init(setup: port_module.Setup) port_module.Error!TapeSelector {
        // The two length words come with the block [cours p.142].
        return .{
            .gpa = setup.gpa,
            .number = @intCast(setup.index),
            .drives = setup.drives,
            .buffer = try setup.gpa.alloc(Catena, tape_module.max_block + 2),
        };
    }

    pub fn deinit(self: *TapeSelector) void {
        self.gpa.free(self.buffer);
        self.* = undefined;
    }

    pub fn handle(self: *TapeSelector, input: port_module.Input, port: *Port) port_module.Error!void {
        switch (input) {
            .directive => |bits| self.receive(@bitCast(bits), port),
            .woken => self.beginNext(port, .from_rest),
            .word => |delivery| {
                const run = &self.running.?;
                self.buffer[run.count - 1] = delivery.word;
                run.unanswered -= 1;
            },
            .stored => self.running.?.unanswered -= 1,
            .obeyed => unreachable,
            .elapsed => |label| switch (@as(Label, @fromBackingInt(label))) {
                .drive_free => self.beginNext(port, .from_rest),
                .begins => self.enterItem(port),
                .word => if (self.running.?.mode == .record) self.askWord(port) else self.sendWord(port),
                .ends => try self.end(port),
            },
        }
    }

    fn receive(self: *TapeSelector, directive: OperandDirective, port: *Port) void {
        const operation: Operation = @fromBackingInt(directive.code);
        if (operation == .execute) {
            return self.enqueue(.{ .execute = @fromBackingInt(directive.operand.address) }, port);
        }
        const drive = self.reached(directive.operand.address) orelse return port.finish(mark.wrong_call);
        switch (operation) {
            .ecr => self.connect(.{ .drive = drive, .mode = .record }, port),
            .lav => self.connect(.{ .drive = drive, .mode = .read_forward }, port),
            .lar => self.connect(.{ .drive = drive, .mode = .read_backward }, port),
            .reb, .rem, .man, .mai => self.enqueue(.{ .service = .{ .operation = operation, .drive = drive } }, port),
            .execute => unreachable,
        }
    }

    fn reached(self: *const TapeSelector, address: u15) ?tape_drive.Number {
        const place = (self.number - 1) % reach.len;
        const offset: u15 = if (self.number > reach.len) drives_per_group else 0;
        const first, const last = reach[place];
        if (address < first + offset or address > last + offset) return null;
        return @intCast(address);
    }

    /// Preparing while the other element runs the tape would "disturb its
    /// transfers" [cours p.149] (`selector-misuse`).
    fn connect(self: *TapeSelector, connection: Connection, port: *Port) void {
        if (self.running != null or self.waiting[0] != null or self.waiting[1] != null) return port.finish(mark.circuits);
        self.connection = connection;
        const drive = self.drives.at(connection.drive);
        port.finish(if (drive.isBusy(port.now))
            mark.busy
        else if (connection.mode == .record and drive.write_protected)
            mark.write_protected
        else
            .blank);
    }

    fn enqueue(self: *TapeSelector, order: Order, port: *Port) void {
        if (self.waiting[~port.side] == null) self.earliest = port.side;
        self.waiting[port.side] = order;
        self.beginNext(port, .from_rest);
    }

    const Start = enum { from_rest, at_speed };

    /// Begins the order that has waited longest, unless its drive is busy
    /// [cours p.147].
    fn beginNext(self: *TapeSelector, port: *Port, start: Start) void {
        if (self.running != null) return;
        const side = if (self.waiting[self.earliest] != null) self.earliest else ~self.earliest;
        const order = self.waiting[side] orelse return;
        port.side = side;
        const number = switch (order) {
            .service => |service| service.drive,
            .execute => (self.connection orelse return self.refuse(mark.wrong_call, port)).drive,
        };
        const drive = self.drives.at(number);
        if (drive.isBusy(port.now)) {
            // A drive waiting for the operator is woken by the closing of its door.
            if (drive.rewound_at > port.now) port.wait(drive.rewound_at - port.now, @backingInt(Label.drive_free));
            return;
        }
        if (drive.operated_by != null) return self.refuse(mark.wrong_call, port);
        switch (order) {
            .service => |service| {
                self.waiting[side] = null;
                serve(drive, service.operation, port);
                self.beginNext(port, .from_rest);
            },
            .execute => |execution| self.begin(side, execution, drive, port, start),
        }
    }

    /// Ends the order now being considered without running the tape.
    fn refuse(self: *TapeSelector, marks: Catena, port: *Port) void {
        self.waiting[port.side] = null;
        port.finish(marks);
        self.beginNext(port, .from_rest);
    }

    /// The selector is free again as soon as the drive has its order
    /// [cours p.147]. It learns that the drive is busy only by preparing it
    /// [cours p.150].
    fn serve(drive: *Drive, operation: Operation, port: *Port) void {
        switch (operation) {
            .reb => drive.rewind(port.now),
            .rem => {
                drive.rewind(port.now);
                drive.lamp = .green;
            },
            .man => drive.lamp = .green,
            .mai => drive.lamp = .red,
            .ecr, .lav, .lar, .execute => unreachable,
        }
        if (drive.rewound_at > port.now) port.wait(drive.rewound_at - port.now, @backingInt(Label.drive_free));
        port.finish(.blank);
    }

    fn begin(self: *TapeSelector, side: u1, execution: Execution, drive: *Drive, port: *Port, start: Start) void {
        const connection = self.connection.?;
        const records = execution == .eff or execution == .ecm or (execution == .tra and connection.mode == .record);
        // Recording needs ECR, and skipping needs a reading mode [cours p.147]
        // (`selector-misuse`).
        if (records != (connection.mode == .record)) return self.refuse(mark.circuits, port);
        switch (execution) {
            .tra, .sau, .eff, .ecm => {},
            _ => return self.refuse(mark.circuits, port),
        }
        const tape = if (drive.tape) |*mounted| mounted else return self.refuse(mark.drive_fault, port);
        if (records and drive.write_protected) return self.refuse(mark.write_protected, port);

        self.waiting[side] = null;
        drive.operated_by = self.number;
        var run: Run = .{ .side = side, .drive = connection.drive, .mode = connection.mode, .execution = execution };
        var delay = tape_module.gap_time;
        if (start == .from_rest) delay += drive.stopped_at -| port.now;
        if (execution == .eff) {
            delay = tape_module.erased_time;
        } else if (!records) {
            const direction = connection.mode.direction();
            while (tape.next(direction)) |item| : (tape.pass(direction)) {
                if (item != .erased) break;
                delay += item.duration();
            }
            run.item = tape.next(direction);
            // Nothing more is recorded: the tape runs on to its end (`tape-ends`).
            if (run.item == null) delay += tape.remaining(direction);
        }
        self.running = run;
        port.wait(delay, @backingInt(Label.begins));
    }

    /// The first pilot word reaches the heads.
    fn enterItem(self: *TapeSelector, port: *Port) void {
        const run = &self.running.?;
        const remaining: Time = switch (run.execution) {
            .eff => 0,
            .ecm => (tape_module.Item{ .mark = {} }).duration(),
            .tra, .sau => if (run.mode == .record)
                // The first length word is asked for while the pilot words pass.
                return port.wait(word_time, @backingInt(Label.word))
            else if (run.item) |item| switch (item) {
                .block => if (run.execution == .tra)
                    return port.wait((tape_module.lead_words + 1) * word_time, @backingInt(Label.word))
                else
                    item.duration(),
                .mark => item.duration(),
                .erased => unreachable,
            } else 0,
            _ => unreachable,
        };
        port.wait(remaining, @backingInt(Label.ends));
    }

    /// A whole word has been read. Reading backwards, the register steps back so
    /// that the image in core is the same [cours p.141].
    fn sendWord(self: *TapeSelector, port: *Port) void {
        const run = &self.running.?;
        self.checkAnswer();
        const words = run.item.?.block.words;
        const backward = run.mode == .read_backward;
        const index = if (backward) words.len - 1 - run.count else run.count;
        port.write(.{ .register = 0, .step = if (backward) -1 else 1 }, words[index]);
        run.unanswered += 1;
        run.count += 1;
        if (run.count < words.len)
            port.wait(word_time, @backingInt(Label.word))
        else
            port.wait(tape_module.lead_words * word_time, @backingInt(Label.ends));
    }

    /// Asks core for the next word to record. The block in core begins and ends
    /// with its length [cours p.142].
    fn askWord(self: *TapeSelector, port: *Port) void {
        const run = &self.running.?;
        self.checkAnswer();
        if (run.count == 1 and self.blockLength() == null) run.marks = mark.circuits;
        if (run.marks.has(port_module.incident_position)) return port.wait(0, @backingInt(Label.ends));

        port.read(.{ .register = 0 });
        run.unanswered += 1;
        run.count += 1;
        const all_asked = run.count > 1 and run.count == self.blockLength().? + 2;
        if (all_asked)
            port.wait((tape_module.lead_words + 1) * word_time, @backingInt(Label.ends))
        else
            port.wait(word_time, @backingInt(Label.word));
    }

    /// Length at the head of the block being recorded, null if no tape block can
    /// have it (`block-length`).
    fn blockLength(self: *const TapeSelector) ?usize {
        const length = self.buffer[0].toInt();
        return if (length >= tape_module.min_block and length <= tape_module.max_block) length else null;
    }

    /// Core had a whole word time to answer. If it did not, a word is lost
    /// (`late-words`).
    fn checkAnswer(self: *TapeSelector) void {
        const run = &self.running.?;
        if (run.unanswered > 0) run.marks = run.marks.merged(mark.circuits);
    }

    fn end(self: *TapeSelector, port: *Port) std.mem.Allocator.Error!void {
        self.checkAnswer();
        const run = self.running.?;
        if (run.unanswered > 0) return port.wait(word_time, @backingInt(Label.ends));
        const drive = self.drives.at(run.drive);
        const tape = &drive.tape.?;
        var marks = run.marks;
        if (run.mode == .record) {
            if (!marks.has(port_module.incident_position)) try self.recordItem(run, tape);
        } else if (run.item) |item| {
            tape.pass(run.mode.direction());
            marks = marks.merged(switch (item) {
                .block => |block| if (block.damaged) mark.bad_block else .blank,
                .mark => mark.mark_block,
                .erased => unreachable,
            });
        } else marks = marks.merged(mark.tape_end);
        if (run.mode.direction() == .forward and tape.remaining(.forward) == 0) marks = marks.merged(mark.tape_end);

        self.running = null;
        drive.operated_by = null;
        port.side = run.side;
        port.finish(marks);
        // A bad block cancels the order that was waiting [cours p.149].
        if (marks.has(18) and self.waiting[~run.side] != null) {
            port.side = ~run.side;
            self.waiting[port.side] = null;
            port.finish(marks);
        }
        self.beginNext(port, .at_speed);
        if (self.running == null) drive.stopped_at = port.now + tape_drive.stopping_time;
    }

    fn recordItem(self: *const TapeSelector, run: Run, tape: *Tape) std.mem.Allocator.Error!void {
        try tape.record(switch (run.execution) {
            .eff => .erased,
            .ecm => .mark,
            .tra => blk: {
                const length = self.blockLength().?;
                break :blk .{
                    .block = .{
                        .words = self.buffer[1..][0..length],
                        // Both length words are recorded, and must agree to be read
                        // either way.
                        .damaged = self.buffer[length + 1] != self.buffer[0],
                    },
                };
            },
            .sau, _ => unreachable,
        });
    }
};

test "the drives each selector reaches [cours p.145]" {
    const cases = [_]struct { u4, u15, u15 }{ .{ 1, 1, 12 }, .{ 2, 1, 12 }, .{ 3, 5, 16 }, .{ 5, 13, 24 }, .{ 6, 25, 36 }, .{ 8, 29, 40 }, .{ 10, 37, 48 } };
    for (cases) |case| {
        const number, const first, const last = case;
        const selector: TapeSelector = .{ .gpa = undefined, .number = number, .drives = undefined, .buffer = &.{} };
        try std.testing.expectEqual(null, selector.reached(first - 1));
        try std.testing.expectEqual(first, selector.reached(first).?);
        try std.testing.expectEqual(last, selector.reached(last).?);
        try std.testing.expectEqual(null, selector.reached(last + 1));
    }
}
