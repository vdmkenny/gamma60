//! Checks the comments of the source tree against the bibliography and the
//! register: every source cited must be known, and register entries must be both
//! cited and present.
//!
//! Usage: check_citations <source directory>

const std = @import("std");
const evidence = @import("gamma60").evidence;

const max_file_size: std.Io.Limit = .limited(1 << 20);

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len != 2) return error.ExpectedSourceDirectory;

    var root = try std.Io.Dir.cwd().openDir(init.io, arguments[1], .{ .iterate = true });
    defer root.close(init.io);
    var walker = try root.walk(arena);
    defer walker.deinit();

    var checker: Checker = .{};
    while (try walker.next(init.io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.path, ".zig")) continue;
        checker.check(entry.path, try root.readFileAlloc(init.io, entry.path, arena, max_file_size));
    }
    for (evidence.register, checker.cited) |entry, cited| {
        if (!cited) checker.report("register", "nothing refers to this entry", entry.id);
    }
    if (checker.faults > 0) return error.BadCitations;
}

const Checker = struct {
    cited: [evidence.register.len]bool = @splat(false),
    faults: usize = 0,

    fn check(self: *Checker, path: []const u8, text: []const u8) void {
        self.checkSources(path, text);
        self.checkEntries(path, text);
    }

    /// Citations look like "[cours p.26, davous p.8]".
    fn checkSources(self: *Checker, path: []const u8, text: []const u8) void {
        var rest = text;
        while (std.mem.cutScalar(u8, rest, '[')) |opened| {
            const inside, rest = std.mem.cutScalar(u8, opened[1], ']') orelse return;
            if (std.mem.find(u8, inside, " p.") == null and std.mem.find(u8, inside, " plate ") == null) continue;
            var parts = std.mem.tokenizeAny(u8, inside, ",;");
            while (parts.next()) |part| {
                const words = std.mem.trim(u8, part, " \n/!");
                const key = words[0 .. std.mem.findScalar(u8, words, ' ') orelse words.len];
                const continues = std.mem.startsWith(u8, key, "p.") or std.mem.eql(u8, key, "plate");
                if (!continues and std.meta.stringToEnum(evidence.Source, key) == null) {
                    self.report(path, "unknown source", part);
                }
            }
        }
    }

    /// References to the register look like "(`core-cycle`)".
    fn checkEntries(self: *Checker, path: []const u8, text: []const u8) void {
        var rest = text;
        while (std.mem.cut(u8, rest, "(`")) |opened| {
            const id, rest = std.mem.cut(u8, opened[1], "`)") orelse return;
            for (evidence.register, &self.cited) |entry, *cited| {
                if (!std.mem.eql(u8, entry.id, id)) continue;
                cited.* = true;
                break;
            } else self.report(path, "not in the register", id);
        }
    }

    fn report(self: *Checker, path: []const u8, problem: []const u8, subject: []const u8) void {
        self.faults += 1;
        std.log.err("{s}: {s}: {s}", .{ path, problem, subject });
    }
};
