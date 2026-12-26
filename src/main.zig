//! Command line of the emulator.

const std = @import("std");
const Io = std.Io;
const fatal = std.process.fatal;
const clap = @import("clap");
const command_line = @import("command_line");
const gamma60 = @import("gamma60");
const assembler = gamma60.assembler;
const listing = gamma60.listing;
const Machine = gamma60.machine.Machine;

const Command = enum { run, list, punch, bibliography, register, help };

const usage =
    \\Usage: gamma60 <command> [options]
    \\
    \\  run <program>    translate a code B program and run it
    \\  list <program>   show the code A words of a code B program
    \\  punch <program>  print a code B program as a paper tape for examples/loader.g60
    \\  bibliography     print the sources the emulator is built from
    \\  register         print the contradictions, inferences and unknowns
    \\  help             print this text
    \\
    \\Options of run:
    \\
;

const command_parameters = clap.parseParamsComptime("<command>");

const run_parameters = clap.parseParamsComptime(
    \\-m, --machine <path>   ZON file describing the machine to build.
    \\-l, --limit <ms>       Stop after this much machine time. [default: 60000]
    \\-t, --trace            Print each instruction and each finished directive.
    \\-o, --paper <path>     Write what is printed to this file instead of the terminal.
    \\-r, --reader <path>    Answer for the operator with this text, one order a line.
    \\-T, --tape <mounting>... Put a tape file on a drive, as in 5=stock.tap. Repeatable.
    \\-p, --protect <drive>... Forbid recording on this drive. Repeatable.
    \\-d, --dump <address>... Print the word at this address at the end. Repeatable.
    \\<path>
    \\
);

const parsers = .{
    .command = clap.parsers.enumeration(Command),
    .path = clap.parsers.string,
    .ms = clap.parsers.int(u32, 10),
    .mounting = command_line.Mounting.parse,
    .drive = command_line.parseDrive,
    .address = clap.parsers.int(gamma60.catena.Address, 10),
};

pub fn main(init: std.process.Init) !void {
    var buffer: [4096]u8 = undefined;
    var stdout: Io.File.Writer = .initStreaming(.stdout(), init.io, &buffer);
    const writer = &stdout.interface;

    var arguments = try init.minimal.args.iterateAllocator(init.arena.allocator());
    defer arguments.deinit();
    _ = arguments.next();

    var diagnostic: clap.Diagnostic = .{};
    const parsed = clap.parseEx(clap.Help, &command_parameters, parsers, &arguments, .{
        .diagnostic = &diagnostic,
        .allocator = init.arena.allocator(),
        .terminating_positional = 0,
    }) catch |err| {
        try diagnostic.reportToFile(init.io, .stderr(), err);
        std.process.exit(2);
    };

    switch (parsed.positionals[0] orelse .help) {
        .run => try runProgram(init, writer, &arguments),
        .list => try listProgram(init, writer, arguments.next() orelse fatal("list needs a program", .{})),
        .punch => try punchProgram(init, writer, arguments.next() orelse fatal("punch needs a program", .{})),
        .bibliography => try gamma60.evidence.writeBibliography(writer),
        .register => try gamma60.evidence.writeRegister(writer),
        .help => {
            try writer.writeAll(usage);
            try clap.help(writer, clap.Help, &run_parameters, .{});
        },
    }
    try writer.flush();
}

fn runProgram(init: std.process.Init, writer: *Io.Writer, arguments: *std.process.Args.Iterator) !void {
    var diagnostic: clap.Diagnostic = .{};
    const parsed = clap.parseEx(clap.Help, &run_parameters, parsers, arguments, .{
        .diagnostic = &diagnostic,
        .allocator = init.arena.allocator(),
    }) catch |err| {
        try diagnostic.reportToFile(init.io, .stderr(), err);
        std.process.exit(2);
    };
    const program = command_line.readProgram(init.arena.allocator(), init.io, parsed.positionals[0] orelse fatal("run needs a program", .{}));
    const config = if (parsed.args.machine) |path| try command_line.readConfig(init.arena.allocator(), init.io, path) else gamma60.machine.Config{};

    var machine: Machine = try .init(init.gpa, config);
    defer machine.deinit();
    try command_line.mountTapes(init.gpa, init.io, &machine, parsed.args.tape, parsed.args.protect);
    if (parsed.args.reader) |path| {
        try command_line.loadReader(init.gpa, init.io, &machine, path);
        machine.desk().?.reader_on = true;
    }
    var tracer: Tracer = .{ .writer = writer };
    if (parsed.args.trace != 0) machine.observer = tracer.observer();

    try machine.load(program.origin, program.words);
    try machine.start(program.origin);
    const limit = @as(gamma60.timing.Time, parsed.args.limit orelse 60_000) * std.time.ns_per_ms;
    const result = machine.run(limit);
    try command_line.saveTapes(init.io, &machine, parsed.args.tape);
    const stop = result catch |err| {
        try writer.flush();
        fatal("the machine stopped at {d} us, near address {d}: {t}", .{
            machine.now / std.time.ns_per_us, machine.program_distributor.current, err,
        });
    };
    try writer.print("{s} at {d} us\n", .{
        switch (stop) {
            .at_rest => "At rest",
            .time_limit => "Time limit reached",
        },
        machine.now / std.time.ns_per_us,
    });
    if (machine.desk()) |desk| {
        try desk.log.writeText(writer);
        if (desk.awaitsOperator()) try writer.writeAll("The desk waits for an order\n");
    }
    try showPaper(init.io, writer, &machine, parsed.args.paper);
    for (&machine.drives.drives, 1..) |*drive, number| {
        if (drive.lamp != .off) try writer.print("Drive {d} calls the operator ({t} lamp)\n", .{ number, drive.lamp });
    }
    for (parsed.args.dump) |address| {
        const word = try machine.core.read(address);
        try writer.print("{d:>5}  {f}  |{f}|\n", .{ address, word, gamma60.character.Shown{ .word = word } });
    }
}

/// What the printers printed, and which of them call the operator.
fn showPaper(io: Io, terminal: *Io.Writer, machine: *Machine, path: ?[]const u8) !void {
    var buffer: [4096]u8 = undefined;
    var file: ?Io.File = if (path) |name| try Io.Dir.cwd().createFile(io, name, .{}) else null;
    defer if (file) |*open| open.close(io);
    var file_writer: ?Io.File.Writer = if (file) |open| open.writer(io, &buffer) else null;
    for (machine.installed.items) |number| {
        const printer = switch (machine.unitOf(number).?.*) {
            .impr => |*printer| printer,
            else => continue,
        };
        try printer.paper.writeText(if (file_writer) |*writer| &writer.interface else terminal);
        if (printer.lamp != .off) try terminal.print("The printer calls the operator ({t} lamp)\n", .{printer.lamp});
    }
    if (file_writer) |*writer| try writer.interface.flush();
}

fn listProgram(init: std.process.Init, writer: *Io.Writer, path: []const u8) !void {
    const program = command_line.readProgram(init.arena.allocator(), init.io, path);
    var context: ?gamma60.element.Kind = null;
    for (program.words, 0..) |word, line| {
        const listed: listing.Listed = .{ .word = word, .line = @intCast(line), .element = context };
        try writer.print("{d:>5}  {f}  {f}\n", .{ program.origin + line, word, listed });
        context = listing.elementAfter(word) orelse context;
    }
}

fn punchProgram(init: std.process.Init, writer: *Io.Writer, path: []const u8) !void {
    const program = command_line.readProgram(init.arena.allocator(), init.io, path);
    for (program.words) |word| try writer.print("{f}\n", .{word});
    try writer.writeByte('\n');
}

const Tracer = struct {
    writer: *Io.Writer,

    fn observer(self: *Tracer) Machine.Observer {
        return .{ .context = self, .notify = notify };
    }

    fn notify(context: *anyopaque, machine: *const Machine, note: Machine.Observer.Note) void {
        const self: *Tracer = @ptrCast(@alignCast(context));
        self.print(machine, note) catch |err| fatal("cannot write the trace: {t}", .{err});
    }

    fn print(self: *Tracer, machine: *const Machine, note: Machine.Observer.Note) Io.Writer.Error!void {
        const time = machine.now / std.time.ns_per_us;
        switch (note) {
            .instruction => |done| {
                const serving = machine.program_distributor.serving;
                try self.writer.print("{d:>9} us  element {d:>3}  {d:>5}  {f}\n", .{ time, serving, done.address, listing.Listed{
                    .word = done.word,
                    .line = done.address,
                    .element = .ofNumber(serving),
                } });
            },
            .finished => |done| try self.writer.print("{d:>9} us  element {d:>3}  done   marks {f}\n", .{
                time, done.number, done.qualitative,
            }),
            .started, .transfer => {},
        }
    }
};
