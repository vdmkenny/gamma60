//! Reading the files named on a command line, for programs that end with a
//! message when one is missing or wrong.

const std = @import("std");
const Io = std.Io;
const fatal = std.process.fatal;
const gamma60 = @import("gamma60");
const assembler = gamma60.assembler;
const Machine = gamma60.machine.Machine;
const tape_drive = gamma60.tape_drive;
const tape_file = gamma60.tape_file;
const PaperTape = gamma60.paper_tape.PaperTape;
const Deck = gamma60.card.Deck;
const CardUnit = gamma60.card_unit.CardUnit;
const Desk = gamma60.desk.Desk;
const Printer = gamma60.printer.Printer;
const Reader = gamma60.paper_tape_units.Reader;
const Punch = gamma60.paper_tape_units.Punch;

const max_file_size: Io.Limit = .limited(1 << 20);

/// Options for what the operator loads before a run and takes away after it.
/// `loadMedia` and `saveMedia` carry them out.
pub const media_options =
    \\-T, --tape <mounting>... Put a tape file on a drive, as in 5=stock.tap. Repeatable.
    \\-p, --protect <drive>... Forbid recording on this drive. Repeatable.
    \\    --cards <path>     Put these cards in the card reader, one a line.
    \\    --stacker <path>   Write the cards that have left the card reader-punch to this file.
    \\    --second-paper <column> Load the printer's second drive, with paper from this column on.
    \\    --leba <path>      Put this file in the paper tape reader, one byte a row.
    \\    --channels <n>     Set the paper tape reader to 5, 6, 7 or 8 channels. [default: 8]
    \\    --peba <path>      Write what the paper tape punch has punched to this file.
    \\
;

/// `arguments` are the parsed options.
pub fn loadMedia(gpa: std.mem.Allocator, io: Io, machine: *Machine, arguments: anytype) !void {
    try mountTapes(gpa, io, machine, arguments.tape, arguments.protect);
    if (arguments.reader) |path| try loadReader(gpa, io, machine, path);
    if (arguments.cards) |path| try loadCards(gpa, io, machine, path);
    if (arguments.@"second-paper") |column| loadSecondPaper(machine, column);
    if (arguments.leba) |path| try loadPunchedTape(gpa, io, machine, path, arguments.channels orelse 8);
}

pub fn saveMedia(arena: std.mem.Allocator, io: Io, machine: *Machine, arguments: anytype) !void {
    try saveTapes(io, machine, arguments.tape);
    if (arguments.stacker) |path| try saveCards(arena, io, machine, path);
    if (arguments.peba) |path| try savePunchedTape(io, machine, path);
}

/// The caller frees it.
fn readFile(gpa: std.mem.Allocator, io: Io, path: []const u8) []u8 {
    return Io.Dir.cwd().readFileAlloc(io, path, gpa, max_file_size) catch |err|
        fatal("cannot read {s}: {t}", .{ path, err });
}

fn writeFile(io: Io, path: []const u8, content: anytype, comptime write: anytype) !void {
    var file = try Io.Dir.cwd().createFile(io, path, .{});
    defer file.close(io);
    var buffer: [4096]u8 = undefined;
    var writer = file.writer(io, &buffer);
    try write(content, &writer.interface);
    try writer.interface.flush();
}

pub fn readProgram(arena: std.mem.Allocator, io: Io, path: []const u8) assembler.Program {
    const source = readFile(arena, io, path);
    var diagnostic: assembler.Diagnostic = .{};
    return assembler.assemble(arena, source, &diagnostic) catch |err|
        fatal("{s}:{d}: {t}", .{ path, diagnostic.line, err });
}

pub fn readConfig(arena: std.mem.Allocator, io: Io, path: []const u8) !gamma60.machine.Config {
    const source = Io.Dir.cwd().readFileAllocOptions(io, path, arena, max_file_size, .of(u8), 0) catch |err|
        fatal("cannot read {s}: {t}", .{ path, err });
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    return std.zon.parse.fromSlice(gamma60.machine.Config, .{
        .gpa = arena,
        .arena = arena,
        .source = source,
        .diagnostics = &diagnostics,
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.ParseZon => diagnostics.fatal(path),
    };
}

/// A tape file to put on a drive, given as "5=stock.tap".
pub const Mounting = struct {
    drive: tape_drive.Number,
    path: []const u8,

    pub fn parse(text: []const u8) error{InvalidMounting}!Mounting {
        const number, const path = std.mem.cutScalar(u8, text, '=') orelse return error.InvalidMounting;
        const drive = parseDrive(number) catch return error.InvalidMounting;
        if (path.len == 0) return error.InvalidMounting;
        return .{ .drive = drive, .path = path };
    }
};

pub fn parseDrive(text: []const u8) error{InvalidDrive}!tape_drive.Number {
    const number = std.fmt.parseInt(tape_drive.Number, text, 10) catch return error.InvalidDrive;
    return if (number >= 1 and number <= tape_drive.count) number else error.InvalidDrive;
}

/// A file that does not exist yet stands for a new tape.
fn mountTapes(gpa: std.mem.Allocator, io: Io, machine: *Machine, mountings: []const Mounting, protected: []const tape_drive.Number) !void {
    for (mountings) |mounting| {
        var tape = readTape(gpa, io, mounting.path);
        errdefer tape.deinit();
        machine.mount(mounting.drive, tape) catch fatal("drive {d} has a tape already", .{mounting.drive});
    }
    for (protected) |number| machine.drives.at(number).write_protected = true;
}

fn readTape(gpa: std.mem.Allocator, io: Io, path: []const u8) gamma60.tape.Tape {
    const max_tape_size: Io.Limit = .limited(1 << 26);
    const file = Io.Dir.cwd().readFileAlloc(io, path, gpa, max_tape_size) catch |err| switch (err) {
        error.FileNotFound => return .{ .gpa = gpa },
        else => fatal("cannot read {s}: {t}", .{ path, err }),
    };
    defer gpa.free(file);
    return tape_file.read(gpa, file) catch |err| fatal("{s}: {t}", .{ path, err });
}

/// Writes back the tapes that were recorded on.
fn saveTapes(io: Io, machine: *Machine, mountings: []const Mounting) !void {
    for (mountings) |mounting| {
        const tape = &machine.drives.at(mounting.drive).tape.?;
        if (!tape.changed) continue;
        try writeFile(io, mounting.path, tape, tape_file.write);
        tape.changed = false;
    }
}

/// Puts a text file in the desk's reader as a paper tape.
fn loadReader(gpa: std.mem.Allocator, io: Io, machine: *Machine, path: []const u8) !void {
    const desk = machine.first(Desk) orelse fatal("this machine has no desk to read {s}", .{path});
    const text = readFile(gpa, io, path);
    defer gpa.free(text);
    desk.reader = PaperTape.fromText(gpa, text) catch |err| fatal("{s}: {t}", .{ path, err });
}

/// Writes what the desk has punched to a file, if anything.
pub fn savePunched(io: Io, machine: *Machine, path: []const u8) !void {
    const desk = machine.first(Desk) orelse return;
    if (desk.punched.frames.items.len > 0) try writeFile(io, path, &desk.punched, PaperTape.writeText);
}

pub fn parseChannels(text: []const u8) error{InvalidChannels}!Reader.Channels {
    const channels = std.fmt.parseInt(Reader.Channels, text, 10) catch return error.InvalidChannels;
    return if (channels >= 5 and channels <= 8) channels else error.InvalidChannels;
}

/// Puts a file in the paper tape reader, one byte for each row of holes.
fn loadPunchedTape(gpa: std.mem.Allocator, io: Io, machine: *Machine, path: []const u8, channels: Reader.Channels) !void {
    const reader = machine.first(Reader) orelse fatal("this machine has no paper tape reader for {s}", .{path});
    const bytes = readFile(gpa, io, path);
    defer gpa.free(bytes);
    reader.load(try .fromBytes(gpa, bytes));
    reader.channels = channels;
}

/// Writes what the paper tape punch has punched to a file, if anything.
fn savePunchedTape(io: Io, machine: *Machine, path: []const u8) !void {
    const punch = machine.first(Punch) orelse return;
    if (punch.tape.rows.items.len == 0) return;
    try Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = punch.tape.rows.items });
}

/// Puts a text file in the card unit's magazine, one card a line.
fn loadCards(gpa: std.mem.Allocator, io: Io, machine: *Machine, path: []const u8) !void {
    const unit = machine.first(CardUnit) orelse fatal("this machine has no card reader for {s}", .{path});
    const text = readFile(gpa, io, path);
    defer gpa.free(text);
    var line: usize = 0;
    unit.load(Deck.fromText(gpa, text, &line) catch |err| fatal("{s}:{d}: {t}", .{ path, line, err }));
}

/// Writes the cards in the stacker to a file, and those in the two pockets to files
/// named after it, if there are any.
fn saveCards(arena: std.mem.Allocator, io: Io, machine: *Machine, path: []const u8) !void {
    const unit = machine.first(CardUnit) orelse return;
    for (&unit.stackers, 0..) |*stacker, pocket| {
        if (stacker.cards.items.len == 0) continue;
        const name = if (pocket == 0) path else try std.fmt.allocPrint(arena, "{s}.{d}", .{ path, pocket });
        try writeFile(io, name, stacker, Deck.writeText);
    }
}

pub fn parseColumn(text: []const u8) error{InvalidColumn}!usize {
    const column = std.fmt.parseInt(usize, text, 10) catch return error.InvalidColumn;
    return if (column >= 1 and column <= gamma60.paper.line_length) column else error.InvalidColumn;
}

/// Loads the first printer's second drive with paper that begins at this column.
fn loadSecondPaper(machine: *Machine, column: usize) void {
    const printer = machine.first(Printer) orelse fatal("this machine has no printer", .{});
    printer.second = .{ .first_column = column - 1 };
}
