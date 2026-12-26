//! The desk, laid out for use: what runs the machine on top, the programme, its
//! output and the units side by side, and core and the tapes below. Its parts are
//! those that Bull describes [davous p.35, manual_1961 p.49], in the style of the
//! photographs (`desk-appearance`). Everything drawn shows or controls something,
//! and the line at the bottom explains what the pointer is on.

const std = @import("std");
const gamma60 = @import("gamma60");
const zgui = @import("zgui");
const control_module = gamma60.control;
const Control = control_module.Control;
const element = gamma60.element;
const listing = gamma60.listing;
const paper_module = gamma60.paper;
const Address = gamma60.catena.Address;
const Catena = gamma60.catena.Catena;
const Time = gamma60.timing.Time;
const character = gamma60.character;
const panel_module = @import("panel.zig");
const BitRow = panel_module.BitRow;
const Panel = panel_module.Panel;
const Rect = panel_module.Rect;
const color = panel_module.color;
const language = @import("language.zig");
const Fault = language.Fault;
const Hint = language.Hint;
const Language = language.Language;

/// Machine time per second of real time. Not a control of the real desk.
pub const Speed = enum {
    full,
    tenth,
    hundredth,
    thousandth,
    ten_thousandth,

    pub fn scaled(self: Speed, duration: Time) Time {
        return duration / switch (self) {
            .full => @as(Time, 1),
            .tenth => 10,
            .hundredth => 100,
            .thousandth => 1000,
            .ten_thousandth => 10_000,
        };
    }

    fn name(self: Speed) []const u8 {
        return switch (self) {
            .full => "1",
            .tenth => "1/10",
            .hundredth => "1/100",
            .thousandth => "1/1000",
            .ten_thousandth => "1/10000",
        };
    }
};

pub const Desk = struct {
    control: *Control,
    speed: Speed = .full,
    spoken: Language = .en,
    /// First line of the programme shown, null to follow the machine.
    listing_top: ?Address = null,
    /// First line of the paper shown, null to follow the printing.
    paper_top: ?usize = null,
    hint: Hint = .none,
    /// A key that could not be obeyed, until the next one.
    refusal: ?Refusal = null,

    const Refusal = struct { reading: bool, fault: Fault };

    pub fn text(self: *const Desk) *const language.Text {
        return self.spoken.text();
    }

    pub fn show(self: *Desk, panel: *const Panel) !void {
        self.hint = .none;
        self.obeyKeyboard();
        panel.fill(.{ .x = 0, .y = 0, .w = panel_module.width, .h = panel_module.height }, color.body, 0);
        try self.showControls(panel, .{ .x = 16, .y = 16, .w = 1568, .h = 88 });
        self.showProgram(panel, .{ .x = 16, .y = 120, .w = 400, .h = 560 });
        try self.showPrinter(panel, .{ .x = 432, .y = 120, .w = 720, .h = 560 });
        self.showUnits(panel, .{ .x = 1168, .y = 120, .w = 416, .h = 560 });
        self.showCore(panel, .{ .x = 16, .y = 696, .w = 656, .h = 188 });
        self.showDistributor(panel, .{ .x = 688, .y = 696, .w = 464, .h = 188 });
        try self.showDrives(panel, .{ .x = 1168, .y = 696, .w = 416, .h = 188 });
        self.showFoot(panel);
    }

    fn obeyKeyboard(self: *Desk) void {
        if (zgui.isKeyPressed(.space, false)) {
            if (self.control.state == .running) self.control.halt() else self.control.run();
        }
        if (zgui.isKeyPressed(.s, false)) self.control.step();
    }

    /// Explains an area. What is drawn on it later may explain itself instead.
    fn explain(self: *Desk, panel: *const Panel, area: Rect, hint: Hint) void {
        if (panel.over(area)) self.hint = hint;
    }

    const Button = struct { tint: u32 = color.button_face, lit: bool = false, hint: Hint };

    fn button(self: *Desk, panel: *const Panel, area: Rect, name: []const u8, look: Button) bool {
        self.explain(panel, area, look.hint);
        return panel.pushButton(area, name, look.tint, look.lit);
    }

    fn plate(self: *Desk, panel: *const Panel, area: Rect, name: []const u8, hint: Hint) void {
        self.explain(panel, area, hint);
        panel.plate(area);
        panel.engrave(.{ area.x + 12, area.y + 8 }, 18, color.ink, .left, name);
        panel.line(.{ area.x + 12, area.y + 31 }, .{ area.x + area.w - 12, area.y + 31 }, color.plate_edge, 1);
    }

    fn showControls(self: *Desk, panel: *const Panel, area: Rect) !void {
        panel.plate(area);
        const control = self.control;
        const y = area.y + 16;
        const names = self.text();
        if (self.button(panel, .{ .x = area.x + 16, .y = y, .w = 116, .h = 54 }, names.start, .{ .tint = color.button, .hint = .start })) control.run();
        if (self.button(panel, .{ .x = area.x + 144, .y = y, .w = 116, .h = 54 }, names.halt, .{ .tint = color.red, .hint = .halt })) control.halt();
        if (self.button(panel, .{ .x = area.x + 272, .y = y, .w = 116, .h = 54 }, names.step, .{ .tint = color.button, .hint = .step })) control.step();
        if (self.button(panel, .{ .x = area.x + 400, .y = y, .w = 116, .h = 54 }, names.clear, .{ .tint = color.button, .hint = .clear })) {
            try control.reset();
            self.refusal = null;
        }
        self.showStatus(panel, .{ area.x + 548, area.y + 14 });

        // Davous lists the ways of halting the machine [davous p.35]. STEP is the
        // elementary instruction.
        const modes = [_]struct { control_module.Mode, []const u8, Hint }{
            .{ .each_cycle, names.each_cycle, .each_cycle },
            .{ .each_complete_instruction, names.each_complete_instruction, .each_complete_instruction },
            .{ .at_address, names.at_address, .at_address },
            .{ .at_instruction, names.at_instruction, .at_instruction },
        };
        const left = area.x + area.w - 16 - 4 * 126 + 8;
        panel.engrave(.{ left, area.y + 12 }, 15, color.faint_ink, .left, names.stop_after);
        for (modes, 0..) |entry, index| {
            const mode, const name, const hint = entry;
            const chosen = control.mode == mode;
            const x = left + @as(f32, @floatFromInt(index)) * 126;
            if (self.button(panel, .{ .x = x, .y = area.y + 36, .w = 118, .h = 34 }, name, .{ .lit = chosen, .hint = hint })) {
                control.mode = if (chosen) .continuous else mode;
            }
        }
    }

    /// In two lines: what the machine is doing, and what that is about.
    fn showStatus(self: *const Desk, panel: *const Panel, at: panel_module.Point) void {
        const control = self.control;
        const names = self.text();
        const fresh = control.last_instruction == null;
        const name = switch (control.state) {
            .running => names.running,
            .halted => if (fresh) names.ready else names.halted,
            .at_rest => names.at_rest,
            .faulted => names.incident,
        };
        panel.lamp(.{ at[0] + 10, at[1] + 15 }, 9, control.state != .halted or fresh, switch (control.state) {
            .running => .on_plate,
            .halted, .at_rest => .call,
            .faulted => .alarm,
        });
        var buffer: [128]u8 = undefined;
        panel.engrave(.{ at[0] + 32, at[1] }, 28, color.ink, .left, print(&buffer, "{s}   {d}.{d:0>3} ms", .{
            name, control.clock / std.time.ns_per_ms, control.clock % std.time.ns_per_ms / std.time.ns_per_us,
        }));
        panel.engrave(.{ at[0] + 32, at[1] + 34 }, 17, color.ink, .left, self.statusDetail(&buffer));
    }

    fn statusDetail(self: *const Desk, buffer: []u8) []const u8 {
        const control = self.control;
        const names = self.text();
        if (self.refusal) |refusal| return print(buffer, "{s}: {s}.", .{
            if (refusal.reading) names.refused_read else names.refused_write, language.of(names.faults, refusal.fault),
        });
        if (control.fault) |err| return print(buffer, "{s} {d}: {s}.", .{
            names.at, control.machine.program_distributor.current, language.of(names.faults, Fault.of(err)),
        });
        if (control.state == .at_rest) {
            if (self.printerNumber()) |number| if (self.printer(number).lamp != .off) return names.waits_printer;
            for (&control.machine.drives.drives) |*drive| if (drive.lamp != .off) return names.waits_drive;
            return names.nothing_left;
        }
        const last = control.last_instruction orelse return print(buffer, "{s} {d}", .{ names.at, control.program.origin });
        return print(buffer, "{s} {d}   {f}", .{ names.at, last.address, self.listed(last.address, last.word) });
    }

    /// Core around the last instruction, read as code B. Pressing a line sets its
    /// address.
    fn showProgram(self: *Desk, panel: *const Panel, area: Rect) void {
        self.plate(panel, area, self.text().program, .program);
        const line_height = 17;
        const visible = 27;
        const paper: Rect = .{ .x = area.x + 12, .y = area.y + 42, .w = area.w - 24, .h = 12 + visible * line_height };
        panel.fill(paper, color.paper, 1);

        const control = self.control;
        const last: ?Address = if (control.last_instruction) |done| done.address else null;
        const top = self.listing_top orelse if (last) |address| address -| visible / 2 else control.program.origin;
        for (0..visible) |index| {
            const address = std.math.cast(Address, @as(usize, top) + index) orelse break;
            const word = control.machine.core.read(address) catch break;
            const row: Rect = .{ .x = paper.x, .y = paper.y + 6 + @as(f32, @floatFromInt(index)) * line_height, .w = paper.w, .h = line_height };
            if (address == last) panel.fill(row, color.highlight, 0);
            if (address == control.keyed_address) panel.fill(.{ .x = row.x, .y = row.y, .w = 4, .h = row.h }, color.red, 0);
            var buffer: [64]u8 = undefined;
            panel.typewrite(.{ row.x + 12, row.y }, 15, color.ink, print(&buffer, "{d:>5}  {f}  {f}", .{ address, word, self.listed(address, word) }));
            panel.typewrite(.{ row.x + row.w - 48, row.y }, 15, color.faint_ink, print(&buffer, "{f}", .{character.Shown{ .word = word }}));
            if (panel.clicked(row)) control.keyed_address = address;
        }
        switch (self.leaf(panel, .{ area.x + 12, area.y + area.h - 34 }, self.listing_top == null)) {
            .none => {},
            .back => self.listing_top = top -| (visible - 2),
            .on => self.listing_top = top +| (visible - 2),
            .follow => self.listing_top = null,
        }
    }

    const Leafing = enum { none, back, on, follow };

    /// The three buttons below anything that is longer than its plate.
    fn leaf(self: *Desk, panel: *const Panel, at: panel_module.Point, following: bool) Leafing {
        const names = self.text();
        if (self.button(panel, .{ .x = at[0], .y = at[1], .w = 112, .h = 24 }, names.page_back, .{ .hint = .page })) return .back;
        if (self.button(panel, .{ .x = at[0] + 122, .y = at[1], .w = 112, .h = 24 }, names.page_on, .{ .hint = .page })) return .on;
        if (self.button(panel, .{ .x = at[0] + 244, .y = at[1], .w = 112, .h = 24 }, names.follow, .{ .lit = following, .hint = .follow })) return .follow;
        return .none;
    }

    fn listed(self: *const Desk, address: Address, word: Catena) listing.Listed {
        return .{ .word = word, .line = address, .element = self.elementAt(address) };
    }

    /// The element of the nearest cut above, for which directives are written.
    fn elementAt(self: *const Desk, address: Address) ?element.Kind {
        var above = address;
        while (above > self.control.program.origin) {
            above -= 1;
            const word = self.control.machine.core.read(above) catch return null;
            if (listing.elementAfter(word)) |kind| return kind;
        }
        return null;
    }

    fn printerNumber(self: *const Desk) ?element.Number {
        for (self.control.machine.installed.items) |number| {
            if (element.Kind.ofNumber(number) == .impr) return number;
        }
        return null;
    }

    fn printer(self: *const Desk, number: element.Number) *gamma60.printer.Printer {
        return &self.control.machine.unitOf(number).?.impr;
    }

    /// The paper, as large as what is on it allows, with the end of each sheet
    /// marked.
    fn showPrinter(self: *Desk, panel: *const Panel, area: Rect) !void {
        const names = self.text();
        self.plate(panel, area, names.printer, .printer);
        const sheet: Rect = .{ .x = area.x + 12, .y = area.y + 42, .w = area.w - 24, .h = area.h - 84 };
        panel.fill(sheet, color.paper, 1);
        const margin = 14;
        const number = self.printerNumber() orelse
            return panel.engrave(.{ sheet.x + margin, sheet.y + margin }, 17, color.faint_ink, .left, names.no_printer);
        const machine = self.printer(number);
        const impressions = machine.paper.impressions.items;
        if (impressions.len == 0) panel.engrave(.{ sheet.x + margin, sheet.y + margin }, 17, color.faint_ink, .left, names.nothing_printed);

        var columns: usize = 60;
        for (impressions) |*impression| columns = @max(columns, impression.width());
        const size = @min(18, (sheet.w - 2 * margin) / (panel_module.typewriter_pitch * @as(f32, @floatFromInt(columns))));
        const line_height = size * 1.15;
        const visible: usize = @intFromFloat((sheet.h - margin) / line_height);
        const top = self.paper_top orelse (machine.paper.line + 1) -| visible;
        for (1..visible) |index| {
            if ((top + index) % paper_module.sheet_lines != 0) continue;
            const y = sheet.y + margin / 2 + @as(f32, @floatFromInt(index)) * line_height;
            panel.line(.{ sheet.x, y }, .{ sheet.x + sheet.w, y }, color.plate_edge, 1);
        }
        for (impressions) |*impression| {
            if (impression.line < top or impression.line >= top + visible) continue;
            const y = sheet.y + margin / 2 + @as(f32, @floatFromInt(impression.line - top)) * line_height;
            var buffer: [4 * paper_module.line_length]u8 = undefined;
            panel.typewrite(.{ sheet.x + margin, y }, size, color.ink, print(&buffer, "{f}", .{impression}));
        }

        const y = area.y + area.h - 34;
        switch (self.leaf(panel, .{ area.x + 12, y }, self.paper_top == null)) {
            .none => {},
            .back => self.paper_top = top -| (visible - 2),
            .on => self.paper_top = top + visible - 2,
            .follow => self.paper_top = null,
        }
        // The call for the operator, and the button that answers it [cours p.135].
        if (machine.lamp != .off) {
            const right = area.x + area.w - 12;
            panel.lamp(.{ right - 130, y + 12 }, 7, true, callStyle(machine.lamp));
            panel.engrave(.{ right - 146, y + 3 }, 16, color.ink, .right, names.printer_calls);
            if (self.button(panel, .{ .x = right - 112, .y = y, .w = 112, .h = 24 }, names.printer_start, .{ .tint = color.button, .hint = .printer_start })) {
                try self.control.pressStart(number);
            }
        }
    }

    /// Each unit's state, its last marks, and a record of when it worked.
    fn showUnits(self: *Desk, panel: *const Panel, area: Rect) void {
        const names = self.text();
        self.plate(panel, area, names.units, .units);
        const machine = &self.control.machine;
        const units = machine.installed.items;
        const chart: Rect = .{ .x = area.x + 172, .y = area.y + 42, .w = area.w - 184, .h = area.h - 76 };
        panel.fill(chart, color.paper, 1);
        const divisions = 4;
        for (1..divisions) |index| {
            const x = chart.x + chart.w * @as(f32, @floatFromInt(index)) / divisions;
            panel.line(.{ x, chart.y }, .{ x, chart.y + chart.h }, color.plate_edge, 1);
        }

        const span = recordSpan(self.control.clock);
        const origin = self.control.clock -| span;
        const pitch = @min(56, chart.h / @as(f32, @floatFromInt(@max(1, units.len))));
        for (units, 0..) |number, index| {
            const y = chart.y + pitch * @as(f32, @floatFromInt(index));
            const present = machine.elements[number].?;
            const next = machine.program_distributor.sequences[number].next;
            panel.lamp(.{ area.x + 22, y + 16 }, 6, present.working, .on_plate);
            var buffer: [96]u8 = undefined;
            panel.engrave(.{ area.x + 38, y + 3 }, 18, color.ink, .left, self.unitName(&buffer, number));
            panel.engrave(.{ area.x + 38, y + 23 }, 14, color.faint_ink, .left, self.unitState(&buffer, present, next));
            for (self.control.works.items) |work| {
                if (work.number != number) continue;
                const left = xAt(chart, origin, span, work.begin);
                const right = xAt(chart, origin, span, work.end orelse self.control.clock);
                if (right < chart.x) continue;
                const begin = @max(left, chart.x);
                panel.fill(.{ .x = begin, .y = y + pitch * 0.25, .w = @max(right - begin, 1), .h = pitch * 0.45 }, color.strip, 0);
            }
        }
        var buffer: [48]u8 = undefined;
        const below = chart.y + chart.h + 6;
        panel.engrave(.{ chart.x, below }, 14, color.faint_ink, .left, print(&buffer, "{d} ms", .{origin / std.time.ns_per_ms}));
        panel.engrave(.{ chart.x + chart.w, below }, 14, color.faint_ink, .right, print(&buffer, "{d} ms", .{(origin + span) / std.time.ns_per_ms}));
    }

    /// With its number where there can be several.
    fn unitName(self: *const Desk, buffer: []u8, number: element.Number) []const u8 {
        const identity = element.Kind.Identity.ofNumber(number) orelse return "";
        const name = language.of(self.text().elements, identity.kind);
        return if (identity.index == 0) name else print(buffer, "{s} {d}", .{ name, identity.index });
    }

    fn unitState(self: *const Desk, buffer: []u8, present: gamma60.machine.Element, next: ?Address) []const u8 {
        const names = self.text();
        var writer: std.Io.Writer = .fixed(buffer);
        if (present.working) {
            writer.writeAll(names.works) catch {};
        } else if (next) |address| {
            writer.print("{s} {d}", .{ names.waits, address }) catch {};
        } else {
            writer.writeAll(names.free) catch {};
        }
        if (!present.qualitative.isBlank()) {
            writer.print(", {s}", .{names.marks}) catch {};
            var position: u5 = 24;
            while (position > 0) : (position -= 1) if (present.qualitative.has(position)) writer.print(" {d}", .{position}) catch {};
        }
        return writer.buffered();
    }

    /// An address and a word on keys, to read or change core and to stop on.
    fn showCore(self: *Desk, panel: *const Panel, area: Rect) void {
        const names = self.text();
        self.plate(panel, area, names.memory, .memory);
        const control = self.control;
        const right = area.x + area.w - 14;
        const word_row: BitRow = .{ .right = right, .y = area.y + 160, .count = 24, .pitch = 22, .gap = 14 };
        const address_row: BitRow = .{ .right = word_row.left() + 15 * 22 + 4 * 14, .y = area.y + 88, .count = 15, .pitch = 22, .gap = 14 };

        var buffer: [64]u8 = undefined;
        panel.engrave(.{ address_row.left(), address_row.y - 40 }, 17, color.ink, .left, print(&buffer, "{s}  {d}", .{ names.address, control.keyed_address }));
        panel.engrave(.{ word_row.left(), word_row.y - 38 }, 17, color.ink, .left, print(&buffer, "{s}  {f}   {f}   {f}", .{
            names.word, control.keyed_word, character.Shown{ .word = control.keyed_word }, self.listed(control.keyed_address, control.keyed_word),
        }));
        self.explain(panel, address_row.area(), .address_keys);
        self.explain(panel, word_row.area(), .word_keys);
        control.keyed_address = @intCast(panel.keyRow(address_row, control.keyed_address));
        control.keyed_word = .fromInt(panel.keyRow(word_row, control.keyed_word.toInt()));

        const y = area.y + 68;
        if (self.button(panel, .{ .x = right - 216, .y = y, .w = 102, .h = 38 }, names.read, .{ .tint = color.button, .hint = .read })) {
            self.refusal = if (control.display()) |_| null else |err| .{ .reading = true, .fault = .of(err) };
        }
        if (self.button(panel, .{ .x = right - 102, .y = y, .w = 102, .h = 38 }, names.write, .{ .tint = color.red, .hint = .write })) {
            self.refusal = if (control.force()) |_| null else |err| .{ .reading = false, .fault = .of(err) };
        }
    }

    fn showDistributor(self: *Desk, panel: *const Panel, area: Rect) void {
        const names = self.text();
        self.plate(panel, area, names.distributor, .distributor);
        const distributor = &self.control.machine.program_distributor;
        for ([_]struct { []const u8, Catena }{ .{ "A", distributor.analysis }, .{ "B", distributor.operator } }, 0..) |entry, index| {
            const name, const word = entry;
            const strip: Rect = .{ .x = area.x + 12, .y = area.y + 42 + @as(f32, @floatFromInt(index)) * 38, .w = area.w - 24, .h = 32 };
            panel.fill(strip, color.strip, 2);
            panel.engrave(.{ strip.x + 10, strip.y + 5 }, 20, color.strip_ink, .left, name);
            const row: BitRow = .{ .right = strip.x + strip.w - 10, .y = strip.y + 20, .count = 24, .pitch = 14, .gap = 5 };
            panel.lampRow(row, word.toInt(), 4.5, .on_strip);
            var digits: [4]u8 = undefined;
            for (0..row.count) |position| if (position % 3 == 0 or position == row.count - 1) {
                panel.engrave(.{ row.center(position), strip.y }, 11, color.strip_ink, .center, print(&digits, "{d}", .{position + 1}));
            };
        }
        var line: [160]u8 = undefined;
        var name: [32]u8 = undefined;
        panel.engrave(.{ area.x + 12, area.y + 126 }, 16, color.ink, .left, print(&line, "{s} {d}   {s} {s}   {s} {d}", .{
            names.current_address, distributor.current,        names.serving, self.unitName(&name, distributor.serving),
            names.return_address,  distributor.output.address,
        }));
        const chain = distributor.chain;
        panel.engrave(.{ area.x + 12, area.y + 152 }, 16, color.ink, .left, if (chain.first == 0)
            print(&line, "{s}: {s}", .{ names.recall, names.nobody })
        else
            print(&line, "{s}: {d}, {d}", .{ names.recall, chain.first, chain.last }));
    }

    /// Each drive with a tape: its call lamp, a button that stands for shutting its
    /// door [cours p.148], lit while the tape runs, and how far the tape has run.
    fn showDrives(self: *Desk, panel: *const Panel, area: Rect) !void {
        self.plate(panel, area, self.text().tape_drives, .drives);
        const per_row = 7;
        const drives = &self.control.machine.drives.drives;
        var mounted_count: usize = 0;
        for (drives) |*drive| mounted_count += @intFromBool(drive.tape != null);
        if (mounted_count == 0) {
            return panel.engrave(.{ area.x + 12, area.y + 44 }, 16, color.faint_ink, .left, self.text().no_tapes);
        }
        const rows: f32 = @floatFromInt(std.math.divCeil(usize, mounted_count, per_row) catch unreachable);
        const pitch: [2]f32 = .{ 57, @min(36, 142 / rows) };
        const height = pitch[1] - 6;
        var shown: usize = 0;
        for (drives, 1..) |*drive, number| {
            const tape = if (drive.tape) |*mounted| mounted else continue;
            const x = area.x + 20 + pitch[0] * @as(f32, @floatFromInt(shown % per_row));
            const y = area.y + 42 + pitch[1] * @as(f32, @floatFromInt(shown / per_row));
            shown += 1;
            panel.lamp(.{ x, y + height / 2 }, 5, drive.lamp != .off, callStyle(drive.lamp));
            var buffer: [4]u8 = undefined;
            const door: Rect = .{ .x = x + 11, .y = y, .w = 36, .h = height };
            if (self.button(panel, door, print(&buffer, "{d}", .{number}), .{ .tint = color.button, .lit = drive.operated_by != null, .hint = .drive })) {
                try self.control.closeDoor(@intCast(number));
            }
            const run = @min(1, @as(f32, @floatFromInt(tape.travelled)) / @as(f32, @floatFromInt(gamma60.tape.reel_time)));
            panel.fill(.{ .x = door.x, .y = y + height, .w = door.w, .h = 3 }, color.plate_edge, 0);
            panel.fill(.{ .x = door.x, .y = y + height, .w = door.w * run, .h = 3 }, color.red, 0);
        }
    }

    /// Below the plates: the speed, the languages, and the explanation, which goes
    /// last because everything else has had its say by then.
    fn showFoot(self: *Desk, panel: *const Panel) void {
        const y = 902;
        const languages = std.enums.values(Language);
        for (languages, 0..) |offered, index| {
            const x = 1584 - @as(f32, @floatFromInt(languages.len - index)) * 92 + 8;
            if (self.button(panel, .{ .x = x, .y = y, .w = 84, .h = 26 }, offered.name(), .{ .lit = self.spoken == offered, .hint = .language })) self.spoken = offered;
        }
        const speeds = std.enums.values(Speed);
        const left = 1584 - 2 * 92 - 24 - @as(f32, @floatFromInt(speeds.len)) * 66;
        panel.engrave(.{ left - 8, y + 4 }, 16, color.body_ink, .right, self.text().speed);
        for (speeds, 0..) |speed, index| {
            const x = left + @as(f32, @floatFromInt(index)) * 66;
            if (self.button(panel, .{ .x = x, .y = y, .w = 60, .h = 26 }, speed.name(), .{ .lit = self.speed == speed, .hint = .speed })) self.speed = speed;
        }
        panel.engrave(.{ 20, y + 3 }, 17, color.body_ink, .left, language.of(self.text().hints, self.hint));
    }
};

fn callStyle(lamp: gamma60.port.Lamp) Panel.LampStyle {
    return if (lamp == .red) .alarm else .call;
}

/// The record shows the whole run while it is short, then its last 400 ms, two
/// turns of the printer.
fn recordSpan(clock: Time) Time {
    return std.math.clamp(clock, std.time.ns_per_ms, 400 * std.time.ns_per_ms);
}

fn xAt(chart: Rect, origin: Time, span: Time, time: Time) f32 {
    const elapsed: f32 = @floatFromInt(@as(i64, @intCast(time)) - @as(i64, @intCast(origin)));
    return chart.x + chart.w * elapsed / @as(f32, @floatFromInt(span));
}

fn print(buffer: []u8, comptime format: []const u8, arguments: anytype) []const u8 {
    return std.fmt.bufPrint(buffer, format, arguments) catch unreachable;
}
