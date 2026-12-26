//! The operator's desk in a window.

const std = @import("std");
const clap = @import("clap");
const command_line = @import("command_line");
const gamma60 = @import("gamma60");
const zgui = @import("zgui");
const zglfw = @import("zglfw");
const zopengl = @import("zopengl");
const Control = gamma60.control.Control;
const Program = gamma60.assembler.Program;
const Desk = @import("view.zig").Desk;
const Strokes = @import("view.zig").Strokes;
const Language = @import("language.zig").Language;
const panel = @import("panel.zig");

const parameters = clap.parseParamsComptime(
    \\-h, --help             Print this text.
    \\-m, --machine <path>   ZON file describing the machine to build.
    \\-l, --language <lang>  en or fr. [default: en]
    \\-T, --tape <mounting>... Put a tape file on a drive, as in 5=stock.tap. Repeatable.
    \\-p, --protect <drive>... Forbid recording on this drive. Repeatable.
    \\-r, --reader <path>    Put this text in the desk's reader as a paper tape.
    \\-P, --punch <path>     Write what the desk has punched to this file at the end.
    \\<path>
    \\
);
const parsers = .{ .path = clap.parsers.string, .lang = clap.parsers.enumeration(Language), .mounting = command_line.Mounting.parse, .drive = command_line.parseDrive };

const gl_major = 3;
const gl_minor = 3;

/// A frame longer than this does not make the machine jump ahead.
const longest_frame: f64 = 0.1;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    var diagnostic: clap.Diagnostic = .{};
    const parsed = clap.parse(clap.Help, &parameters, parsers, init.minimal.args, .{
        .diagnostic = &diagnostic,
        .allocator = arena,
    }) catch |err| {
        try diagnostic.reportToFile(init.io, .stderr(), err);
        std.process.exit(2);
    };
    if (parsed.args.help != 0) return clap.helpToFile(init.io, .stdout(), clap.Help, &parameters, .{});
    const program: Program = if (parsed.positionals[0]) |path|
        command_line.readProgram(arena, init.io, path)
    else
        .{ .origin = 0, .words = &.{} };
    const config = if (parsed.args.machine) |file| try command_line.readConfig(arena, init.io, file) else gamma60.machine.Config{};

    var control: Control = try .init(init.gpa, config, program);
    defer control.deinit();
    try command_line.mountTapes(init.gpa, init.io, &control.machine, parsed.args.tape, parsed.args.protect);
    if (parsed.args.reader) |path| try command_line.loadReader(init.gpa, init.io, &control.machine, path);
    // Without a programme the operator starts from a machine switched off.
    if (parsed.positionals[0] == null) try control.switchOff() else try control.reset();
    var desk: Desk = .{ .control = &control, .spoken = parsed.args.language orelse .en };

    try zglfw.init();
    defer zglfw.terminate();
    const window = try openWindow();
    defer window.destroy();
    zgui.init(init.gpa);
    defer zgui.deinit();
    zgui.io.setIniFilename(null);
    const fonts: panel.Fonts = .{
        .engraving = zgui.io.addFontFromMemory(@embedFile("fonts/BarlowCondensed-Medium.ttf"), 16),
        .typewriter = zgui.io.addFontFromMemory(@embedFile("fonts/CourierPrime-Regular.ttf"), 16),
    };
    // Before the backend's own callbacks, which pass events on to these.
    _ = window.setCharCallback(keepCharacter);
    _ = window.setKeyCallback(keepKey);
    zgui.backend.init(window);
    defer zgui.backend.deinit();

    var last_time = zglfw.getTime();
    while (!window.shouldClose()) {
        zglfw.pollEvents();
        const time = zglfw.getTime();
        const elapsed = @min(time - last_time, longest_frame);
        last_time = time;

        try control.play(desk.speed.scaled(@intFromFloat(elapsed * std.time.ns_per_s)));

        const size = window.getFramebufferSize();
        if (size[0] > 0 and size[1] > 0) try showFrame(&desk, window, fonts, size);
        window.swapBuffers();
    }
    try command_line.saveTapes(init.io, &control.machine, parsed.args.tape);
    if (parsed.args.punch) |path| try command_line.savePunched(init.io, &control.machine, path);
}

/// Keys struck since the last frame, in order. GLFW reports them to functions
/// without a context.
var struck: Strokes = .{};

fn keepCharacter(_: *zglfw.Window, codepoint: u32) callconv(.c) void {
    if (gamma60.character.codeTyped(std.math.cast(u21, codepoint) orelse return)) |code| struck.add(.{ .character = code });
}

fn keepKey(_: *zglfw.Window, key: zglfw.Key, _: c_int, action: zglfw.Action, _: zglfw.Mods) callconv(.c) void {
    if (action == .release) return;
    struck.add(switch (key) {
        .enter, .kp_enter => .end_of_line,
        .backspace => .backspace,
        else => return,
    });
}

fn openWindow() !*zglfw.Window {
    zglfw.windowHint(.context_version_major, gl_major);
    zglfw.windowHint(.context_version_minor, gl_minor);
    zglfw.windowHint(.opengl_profile, .opengl_core_profile);
    zglfw.windowHint(.opengl_forward_compat, true);
    zglfw.windowHint(.samples, 4);
    const width, const height = try windowSize();
    const window = try zglfw.createWindow(width, height, "Gamma 60", null, null);
    errdefer window.destroy();
    zglfw.makeContextCurrent(window);
    zglfw.swapInterval(1);
    try zopengl.loadCoreProfile(zglfw.getProcAddress, gl_major, gl_minor);
    return window;
}

/// The desk at full size, or as large as the screen allows with room for its bars.
fn windowSize() ![2]c_int {
    const bars = 120;
    const monitor = zglfw.getPrimaryMonitor() orelse return .{ panel.width, panel.height };
    const mode = try zglfw.getVideoMode(monitor);
    const across = @as(f32, @floatFromInt(mode.width)) / panel.width;
    const down = @as(f32, @floatFromInt(mode.height - bars)) / panel.height;
    const scale = @max(0.4, @min(1, across, down));
    return .{ @intFromFloat(panel.width * scale), @intFromFloat(panel.height * scale) };
}

fn showFrame(desk: *Desk, window: *zglfw.Window, fonts: panel.Fonts, size: [2]c_int) !void {
    const gl = zopengl.bindings;
    gl.viewport(0, 0, size[0], size[1]);
    gl.clearColor(0.208, 0.188, 0.184, 1);
    gl.clear(gl.COLOR_BUFFER_BIT);
    zgui.backend.newFrame(@intCast(size[0]), @intCast(size[1]));
    const sheet: panel.Panel = .begin(fonts, .{ @floatFromInt(size[0]), @floatFromInt(size[1]) }, pointerIn(window, size));
    try desk.show(&sheet, struck.items());
    struck = .{};
    zgui.backend.draw();
}

/// GLFW gives the pointer in window units, which differ from pixels on
/// high-density screens.
fn pointerIn(window: *zglfw.Window, size: [2]c_int) panel.Point {
    const position = window.getCursorPos();
    const extent = window.getSize();
    return .{
        @floatCast(position[0] * @as(f64, @floatFromInt(size[0])) / @as(f64, @floatFromInt(@max(1, extent[0])))),
        @floatCast(position[1] * @as(f64, @floatFromInt(size[1])) / @as(f64, @floatFromInt(@max(1, extent[1])))),
    };
}
