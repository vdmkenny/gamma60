//! The desk, laid out for use in the zones of the real one [davous p.35, maitre software page]: checking and forcing at the left, the typewriter in the centre,
//! switching on and the state of the units at the right. The printer, the units and the tape drives, which had panels of
//! their own, are added so that the whole machine is in view (`desk-appearance`).
//! Everything drawn shows or controls something, and the line at the bottom explains
//! what the pointer is on.

const std = @import("std");
const gamma60 = @import("gamma60");
const zgui = @import("zgui");
const control_module = gamma60.control;
const Control = control_module.Control;
const element = gamma60.element;
const Kind = gamma60.catalogue.Kind;
const CardUnit = gamma60.card_unit.CardUnit;
const DeskUnit = gamma60.desk.Desk;
const Printer = gamma60.printer.Printer;
const paper_tape_units = gamma60.paper_tape_units;
const listing = gamma60.listing;
const paper_module = gamma60.paper;
const typescript = gamma60.typescript;
const Key = gamma60.desk.Desk.Key;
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

/// Keys struck on the keyboard, in order.
pub const Strokes = struct {
    keys: [32]Key = undefined,
    len: usize = 0,

    /// More than anyone types in a frame is lost.
    pub fn add(self: *Strokes, key: Key) void {
        if (self.len == self.keys.len) return;
        self.keys[self.len] = key;
        self.len += 1;
    }

    pub fn items(self: *const Strokes) []const Key {
        return self.keys[0..self.len];
    }
};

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
    /// The printer's second paper is shown.
    second_paper: bool = false,
    /// The operator chose to type. The keyboard also types whenever the machine
    /// waits for an order.
    typing: bool = false,
    hint: Hint = .none,
    /// A key that could not be obeyed, until the next one.
    refusal: ?Refusal = null,

    const Refusal = union(enum) { read: Fault, write: Fault };

    pub fn text(self: *const Desk) *const language.Text {
        return self.spoken.text();
    }

    pub fn show(self: *Desk, panel: *const Panel, struck: []const Key) !void {
        self.hint = .none;
        try self.obeyKeyboard(struck);
        panel.fill(.{ .x = 0, .y = 0, .w = panel_module.width, .h = panel_module.height }, color.body, 0);
        try self.showControls(panel, .{ .x = 16, .y = 16, .w = 1172, .h = 88 });
        try self.showPower(panel, .{ .x = 1204, .y = 16, .w = 380, .h = 88 });
        self.showProgram(panel, .{ .x = 16, .y = 120, .w = 400, .h = 474 });
        self.showChecks(panel, .{ .x = 16, .y = 610, .w = 400, .h = 130 });
        try self.showPrinter(panel, .{ .x = 432, .y = 120, .w = 756, .h = 324 });
        try self.showTypewriter(panel, .{ .x = 432, .y = 460, .w = 610, .h = 280 });
        try self.showProgrammeLamps(panel, .{ .x = 1058, .y = 460, .w = 130, .h = 280 });
        self.showUnits(panel, .{ .x = 1204, .y = 120, .w = 380, .h = 390 });
        self.showRegisters(panel, .{ .x = 1204, .y = 526, .w = 380, .h = 244 });
        self.showCore(panel, .{ .x = 16, .y = 756, .w = 656, .h = 188 });
        self.showSwitches(panel, .{ .x = 688, .y = 756, .w = 124, .h = 188 });
        self.showDistributor(panel, .{ .x = 828, .y = 756, .w = 360, .h = 188 });
        try self.showDrives(panel, .{ .x = 1204, .y = 786, .w = 380, .h = 158 });
        self.showFoot(panel);
    }

    fn obeyKeyboard(self: *Desk, struck: []const Key) !void {
        if (zgui.isKeyPressed(.escape, false)) self.typing = false;
        if (self.takesTyping()) {
            for (struck) |key| _ = try self.control.strike(key);
            return;
        }
        if (zgui.isKeyPressed(.space, false)) {
            if (self.control.state == .running) self.control.halt() else try self.control.run();
        }
        if (zgui.isKeyPressed(.s, false)) try self.control.step();
    }

    fn takesTyping(self: *const Desk) bool {
        return self.isOn() and (self.typing or (self.control.state != .halted and self.awaitsOrder()));
    }

    fn isOn(self: *const Desk) bool {
        return self.control.power == .on;
    }

    fn awaitsOrder(self: *const Desk) bool {
        const desk = self.control.machine.first(DeskUnit) orelse return false;
        return desk.awaitsOperator();
    }

    /// Explains an area. What is drawn on it later may explain itself instead.
    fn explain(self: *Desk, panel: *const Panel, area: Rect, hint: Hint) void {
        if (panel.over(area)) self.hint = hint;
    }

    const Button = struct { tint: u32 = color.button_face, lit: bool = false, live: bool = true, hint: Hint };

    fn button(self: *Desk, panel: *const Panel, area: Rect, name: []const u8, look: Button) bool {
        self.explain(panel, area, look.hint);
        if (look.live) return panel.pushButton(area, name, look.tint, look.lit);
        panel.deadButton(area, name);
        return false;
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
        const names = self.text();
        const on = self.isOn();
        const top: Rect = .{ .x = area.x + 16, .y = area.y + 16, .w = 92, .h = 54 };
        if (self.button(panel, top.right(0), names.start, .{ .tint = color.button, .live = on and (control.canRun() or control.state == .running), .hint = .start })) try control.run();
        if (self.button(panel, top.right(1), names.halt, .{ .tint = color.red, .live = on, .hint = .halt })) control.halt();
        if (self.button(panel, top.right(2), names.step, .{ .tint = color.button, .live = on and (control.canRun() or control.state == .running), .hint = .step })) try control.step();
        if (self.button(panel, top.right(3), names.clear, .{ .tint = color.button, .live = on, .hint = .clear })) {
            try control.reset();
            self.refusal = null;
        }
        self.showStatus(panel, .{ area.x + 436, area.y + 14 });

        // Davous lists the ways of halting the machine [davous p.35]. STEP is the
        // elementary instruction.
        const modes = [_]struct { control_module.Mode, []const u8, Hint }{
            .{ .each_cycle, names.each_cycle, .each_cycle },
            .{ .each_complete_instruction, names.each_complete_instruction, .each_complete_instruction },
            .{ .at_address, names.at_address, .at_address },
            .{ .at_instruction, names.at_instruction, .at_instruction },
        };
        const first: Rect = .{ .x = area.x + area.w - 252, .y = area.y + 25, .w = 114, .h = 24 };
        panel.engrave(.{ first.x, area.y + 5 }, 15, color.faint_ink, .left, names.stop_after);
        for (modes, 0..) |entry, index| {
            const mode, const name, const hint = entry;
            const chosen = control.mode == mode;
            var place = first.right(index % 2);
            place.y += @as(f32, @floatFromInt(index / 2)) * 30;
            if (self.button(panel, place, name, .{ .lit = chosen, .hint = hint })) {
                control.mode = if (chosen) .continuous else mode;
            }
        }
    }

    /// The supplies and the clock, in the order the machine wants them [davous p.35].
    fn showPower(self: *Desk, panel: *const Panel, area: Rect) !void {
        const names = self.text();
        const control = self.control;
        self.explain(panel, area, .power);
        panel.plate(area);
        panel.engrave(.{ area.x + 12, area.y + 5 }, 15, color.faint_ink, .left, names.power);
        const first: Rect = .{ .x = area.x + 12, .y = area.y + 34, .w = 112, .h = 36 };
        const supplied = control.power != .off;
        for ([_]bool{ supplied, self.isOn() }, 0..) |lit, index| {
            const under = first.right(index);
            panel.lamp(.{ under.x + under.w - 14, area.y + 20 }, 6, lit, .on_plate);
        }
        if (self.button(panel, first.right(0), names.supplies, .{ .tint = color.button, .live = !supplied, .hint = .supplies })) control.switchOnSupplies();
        if (self.button(panel, first.right(1), names.clock, .{ .tint = color.button, .live = control.power == .supplied, .hint = .clock })) control.startClock();
        if (self.button(panel, first.right(2), names.switch_off, .{ .tint = color.red, .live = supplied, .hint = .switch_off })) {
            try control.switchOff();
            self.refusal = null;
        }
    }

    /// In two lines: what the machine is doing, and what that is about.
    fn showStatus(self: *const Desk, panel: *const Panel, at: panel_module.Point) void {
        const control = self.control;
        const names = self.text();
        const fresh = control.last_instruction == null;
        const waiting = control.state == .at_rest and self.awaitsOrder();
        const name = switch (control.state) {
            .off => names.off,
            .running => names.running,
            .halted => if (fresh) names.ready else names.halted,
            .at_rest => if (waiting) names.waiting else names.at_rest,
            .faulted => names.incident,
        };
        panel.lamp(.{ at[0] + 10, at[1] + 15 }, 9, control.state != .off and (control.state != .halted or fresh), switch (control.state) {
            .off, .running => .on_plate,
            .halted, .at_rest => .call,
            .faulted => .alarm,
        });
        var buffer: [128]u8 = undefined;
        panel.engrave(.{ at[0] + 32, at[1] }, 28, color.ink, .left, if (self.isOn()) print(&buffer, "{s}   {d}.{d:0>3} ms", .{
            name, control.clock / std.time.ns_per_ms, control.clock % std.time.ns_per_ms / std.time.ns_per_us,
        }) else name);
        panel.engrave(.{ at[0] + 32, at[1] + 34 }, 17, color.ink, .left, self.statusDetail(&buffer));
    }

    fn statusDetail(self: *const Desk, buffer: []u8) []const u8 {
        const control = self.control;
        const names = self.text();
        switch (control.power) {
            .off => return names.needs_supplies,
            .supplied => return names.needs_clock,
            .on => {},
        }
        if (self.refusal) |refusal| return switch (refusal) {
            .read => |fault| print(buffer, "{s}: {s}.", .{ names.refused_read, language.of(names.faults, fault) }),
            .write => |fault| print(buffer, "{s}: {s}.", .{ names.refused_write, language.of(names.faults, fault) }),
        };
        if (control.fault) |err| return print(buffer, "{s} {d}: {s}. {s}", .{
            names.at, control.machine.program_distributor.current, language.of(names.faults, Fault.of(err)), names.start_again,
        });
        if (control.state == .at_rest) {
            if (self.awaitsOrder()) return names.waits_typewriter;
            for (control.machine.units.items) |unit| if (unit.lamp() != .off) return switch (unit) {
                .lect, .pect => names.waits_cards,
                .leba, .peba => names.waits_paper_tape,
                else => names.waits_printer,
            };
            for (&control.machine.drives.drives) |*drive| if (drive.lamp != .off) return names.waits_drive;
            return print(buffer, "{s} {s}", .{ names.nothing_left, names.start_again });
        }
        const last = control.last_instruction orelse {
            if (!control.canRun()) return names.needs_programme;
            return print(buffer, "{s} {d}", .{ names.at, control.entry.? });
        };
        return print(buffer, "{s} {d}   {f}", .{ names.at, last.address, self.listed(last.address, last.word) });
    }

    /// Core around the last instruction, read as code B. Pressing a line sets its
    /// address.
    fn showProgram(self: *Desk, panel: *const Panel, area: Rect) void {
        self.plate(panel, area, self.text().program, .program);
        const line_height = 17;
        const visible = 22;
        const paper: Rect = .{ .x = area.x + 12, .y = area.y + 42, .w = area.w - 24, .h = 12 + visible * line_height };
        panel.fill(paper, color.paper, 1);

        const control = self.control;
        const last: ?Address = if (control.last_instruction) |done| done.address else null;
        const top = self.listing_top orelse if (last) |address| address -| visible / 2 else control.entry orelse control.keyed_address - control.keyed_address % visible;
        for (0..visible) |index| {
            const address = std.math.cast(Address, @as(usize, top) + index) orelse break;
            const word = control.machine.core.read(address) catch break;
            const row: Rect = .{ .x = paper.x, .y = paper.y + 6 + @as(f32, @floatFromInt(index)) * line_height, .w = paper.w, .h = line_height };
            if (address == last) panel.fill(row, color.highlight, 0);
            if (address == control.keyed_address) panel.fill(.{ .x = row.x, .y = row.y, .w = 4, .h = row.h }, color.red, 0);
            var buffer: [64]u8 = undefined;
            panel.typewrite(.{ row.x + 12, row.y }, 15, color.ink, print(&buffer, "{d:>5}  {f}  {f}", .{ address, word, self.listed(address, word) }));
            panel.typewrite(.{ row.x + row.w - 48, row.y }, 15, color.faint_ink, print(&buffer, "{f}", .{character.Shown{ .word = word }}));
            if (panel.clicked(row)) self.keyAddress(address);
        }
        switch (self.leaf(panel, .{ area.x + 12, area.y + area.h - 34 }, self.listing_top == null)) {
            .none => {},
            .back => self.listing_top = top -| (visible - 2),
            .on => self.listing_top = top +| (visible - 2),
            .follow => self.listing_top = null,
        }
    }

    fn keyAddress(self: *Desk, address: Address) void {
        self.control.keyed_address = address;
        self.control.target = .core;
    }

    /// A lamp for each checker of the central unit, and one for the units' own
    /// [davous p.35] (`checker-lamps`).
    fn showChecks(self: *Desk, panel: *const Panel, area: Rect) void {
        const names = self.text();
        self.plate(panel, area, names.checks, .checks);
        const failed: ?Fault = if (self.control.fault) |err| .of(err) else null;
        const rows = 4;
        for (0..Fault.checked.len + 1) |index| {
            const x = area.x + 24 + @as(f32, @floatFromInt(index / rows)) * 190;
            const y = area.y + 46 + @as(f32, @floatFromInt(index % rows)) * 21;
            const name, const lit = if (index < Fault.checked.len)
                .{ language.of(names.checkers, Fault.checked[index]), failed == Fault.checked[index] }
            else
                .{ names.unit_incident, self.control.hasElementIncident() };
            panel.lamp(.{ x, y }, 6, lit, .alarm);
            panel.engrave(.{ x + 16, y - 8 }, 16, color.ink, .left, name);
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
    fn elementAt(self: *const Desk, address: Address) ?Kind {
        const first = self.control.entry orelse return null;
        var above = address;
        while (above > first) {
            above -= 1;
            const word = self.control.machine.core.read(above) catch return null;
            if (listing.elementAfter(word)) |kind| return kind;
        }
        return null;
    }

    /// The paper, as large as what is on it allows, with the end of each sheet
    /// marked.
    fn showPrinter(self: *Desk, panel: *const Panel, area: Rect) !void {
        const names = self.text();
        self.plate(panel, area, names.printer, .printer);
        const sheet: Rect = .{ .x = area.x + 12, .y = area.y + 42, .w = area.w - 24, .h = area.h - 84 };
        panel.fill(sheet, color.paper, 1);
        const margin = 14;
        const machine = self.control.machine.first(Printer) orelse
            return panel.engrave(.{ sheet.x + margin, sheet.y + margin }, 17, color.faint_ink, .left, names.no_printer);
        const paper = if (machine.second) |*second| (if (self.second_paper) &second.paper else &machine.paper) else &machine.paper;
        const impressions = paper.impressions.items;
        if (impressions.len == 0) panel.engrave(.{ sheet.x + margin, sheet.y + margin }, 17, color.faint_ink, .left, names.nothing_printed);

        var columns: usize = 60;
        for (impressions) |*impression| columns = @max(columns, impression.width());
        const size = @min(18, (sheet.w - 2 * margin) / (panel_module.typewriter_pitch * @as(f32, @floatFromInt(columns))));
        const line_height = size * 1.15;
        const visible: usize = @intFromFloat((sheet.h - margin) / line_height);
        const top = self.paper_top orelse (paper.line + 1) -| visible;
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
        if (machine.second != null) {
            if (self.button(panel, .{ .x = area.x + 378, .y = y, .w = 100, .h = 24 }, names.second_paper, .{ .tint = color.button, .lit = self.second_paper, .hint = .second_paper })) {
                self.second_paper = !self.second_paper;
                self.paper_top = null;
            }
        }
        // The call for the operator, and the button that answers it [cours p.135].
        if (machine.call.lamp != .off) {
            const right = area.x + area.w - 12;
            panel.lamp(.{ right - 130, y + 12 }, 7, true, callStyle(machine.call.lamp));
            panel.engrave(.{ right - 146, y + 3 }, 16, color.ink, .right, names.printer_calls);
            if (self.button(panel, .{ .x = right - 112, .y = y, .w = 112, .h = 24 }, names.printer_start, .{ .tint = color.button, .hint = .printer_start })) {
                try self.control.pressStart(self.control.machine.find(Printer).?);
            }
        }
    }

    /// The conversation, and below it the paper tape reader and punch that share the
    /// typewriter's line [manual_1961 p.47].
    fn showTypewriter(self: *Desk, panel: *const Panel, area: Rect) !void {
        const names = self.text();
        self.plate(panel, area, names.typewriter, .typewriter);
        const sheet: Rect = .{ .x = area.x + 12, .y = area.y + 42, .w = area.w - 24, .h = area.h - 84 };
        panel.fill(sheet, color.paper, 1);
        const desk = self.control.machine.first(DeskUnit) orelse
            return panel.engrave(.{ sheet.x + 14, sheet.y + 14 }, 17, color.faint_ink, .left, names.no_typewriter);
        if (panel.pressed) self.typing = panel.over(sheet);
        const typing = self.takesTyping();
        if (typing) panel.outline(sheet, color.lamp, 1, 3);

        var buffer: [4 * typescript.line_length]u8 = undefined;
        if (desk.awaitsOperator()) {
            const right = area.x + area.w - 12;
            const wanted = print(&buffer, "{d} {s}", .{ desk.order.capacity(), language.of(names.order, desk.order.code) });
            panel.engrave(.{ right, area.y + 9 }, 16, color.ink, .right, wanted);
            panel.lamp(.{ right - panel.engravedWidth(16, wanted) - 16, area.y + 18 }, 6, true, .call);
        }

        const size = 13;
        const line_height = 15;
        const visible: usize = @intFromFloat((sheet.h - 12) / line_height);
        const log = desk.log.lines.items;
        const shown = log[log.len -| (visible - 1)..];
        for (shown, 0..) |*entry, index| {
            const tint = if (entry.author == .operator) color.red else color.ink;
            panel.typewrite(.{ sheet.x + 14, sheet.y + 6 + @as(f32, @floatFromInt(index)) * line_height }, size, tint, print(&buffer, "{f}", .{entry.line}));
        }
        const y = sheet.y + 6 + @as(f32, @floatFromInt(shown.len)) * line_height;
        panel.typewrite(.{ sheet.x + 14, y }, size, if (desk.activity == .typing) color.ink else color.red, print(&buffer, "{f}", .{desk.line}));
        if (typing) {
            const x = sheet.x + 14 + @as(f32, @floatFromInt(desk.line.len)) * size * panel_module.typewriter_pitch;
            panel.fill(.{ .x = x, .y = y + line_height - 3, .w = size * panel_module.typewriter_pitch, .h = 2 }, color.red, 0);
        }

        const on = self.isOn();
        const loaded = !desk.reader.isAtEnd();
        const below = area.y + area.h - 34;
        if (self.button(panel, .{ .x = area.x + 12, .y = below, .w = 112, .h = 24 }, names.punch, .{ .lit = desk.punch_on, .live = on, .hint = .punch })) desk.punch_on = !desk.punch_on;
        if (self.button(panel, .{ .x = area.x + 134, .y = below, .w = 160, .h = 24 }, names.transfer, .{ .live = on and desk.punched.frames.items.len > 0, .hint = .transfer })) {
            desk.transferTape();
            try self.control.switchReader(desk.reader_on);
        }
        if (self.button(panel, .{ .x = area.x + 304, .y = below, .w = 112, .h = 24 }, names.reader, .{ .lit = desk.reader_on, .live = on and (loaded or desk.reader_on), .hint = .reader })) {
            try self.control.switchReader(!desk.reader_on);
        }
        const frames = desk.reader.frames.items.len;
        if (frames > 0) {
            const left = area.x + 432;
            const run = @as(f32, @floatFromInt(desk.reader.position)) / @as(f32, @floatFromInt(frames));
            const strip: Rect = .{ .x = left + 44, .y = below + 8, .w = area.x + area.w - 12 - left - 44, .h = 8 };
            panel.engrave(.{ left, below + 3 }, 16, color.faint_ink, .left, names.tape_state);
            panel.fill(strip, color.paper, 1);
            panel.fill(.{ .x = strip.x, .y = strip.y, .w = strip.w * run, .h = strip.h }, color.red, 1);
            panel.outline(strip, color.plate_edge, 1, 1);
        }
    }

    /// Eight lamps for each of eight programmes, beside the typewriter as in the colour
    /// photograph, and the button that starts a programme [maitre software page].
    fn showProgrammeLamps(self: *Desk, panel: *const Panel, area: Rect) !void {
        const names = self.text();
        self.plate(panel, area, names.programme_lamps, .programme_lamps);
        const lamps: [8]u8 = if (self.control.machine.first(DeskUnit)) |desk| desk.lamps else @splat(0);
        for (lamps, 0..) |row, index| {
            const y = area.y + 50 + @as(f32, @floatFromInt(index)) * 21;
            const digit = [1]u8{'1' + @as(u8, @intCast(index))};
            panel.engrave(.{ area.x + 12, y - 8 }, 15, color.faint_ink, .left, &digit);
            for (0..8) |place| {
                const x = area.x + 31 + @as(f32, @floatFromInt(place)) * 12.2;
                panel.lamp(.{ x, y }, 4.5, row >> @intCast(place) & 1 == 1, .on_plate);
            }
        }
        const live = self.isOn() and self.control.state != .faulted;
        if (self.button(panel, .{ .x = area.x + 10, .y = area.y + area.h - 58, .w = area.w - 20, .h = 46 }, names.intervention, .{ .tint = color.red, .live = live, .hint = .intervention })) {
            try self.control.intervene();
            self.refusal = null;
            self.listing_top = null;
        }
    }

    /// Six switches that programmes test [maitre software page].
    fn showSwitches(self: *Desk, panel: *const Panel, area: Rect) void {
        const names = self.text();
        self.plate(panel, area, names.switches, .switches);
        const desk = self.control.machine.first(DeskUnit) orelse return;
        for (&desk.switches, 0..) |*set, index| {
            const x = area.x + 38 + @as(f32, @floatFromInt(index % 2)) * 48;
            const y = area.y + 60 + @as(f32, @floatFromInt(index / 2)) * 46;
            const digit = [1]u8{'1' + @as(u8, @intCast(index))};
            panel.engrave(.{ x - 14, y - 8 }, 16, color.ink, .right, &digit);
            const key: BitRow = .{ .right = x + 11, .y = y, .count = 1, .pitch = 22, .gap = 0 };
            set.* = panel.keyRow(key, @intFromBool(set.*)) == 1;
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
            panel.lamp(.{ area.x + 22, y + @min(16, pitch / 2) }, 6, present.working, .on_plate);
            var buffer: [96]u8 = undefined;
            const size = @min(18, pitch * 0.55);
            panel.engrave(.{ area.x + 38, y + 1 }, size, color.ink, .left, self.unitName(&buffer, number));
            panel.engrave(.{ area.x + 38, y + 1 + size }, @min(14, pitch * 0.44), color.faint_ink, .left, self.unitState(&buffer, present, next));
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
        const identity = Kind.identityOf(number) orelse return "";
        // A card reader and a reader-punch have the same numbers.
        const kind = if (self.control.machine.unitOf(number)) |unit| std.meta.activeTag(unit.*) else identity.kind;
        const name = language.of(self.text().elements, kind);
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

    /// Where each unit's sequence goes on, and its four current addresses. Pressing an
    /// address register turns the keys to it.
    fn showRegisters(self: *Desk, panel: *const Panel, area: Rect) void {
        const names = self.text();
        self.plate(panel, area, names.registers, .registers);
        const control = self.control;
        const units = control.machine.installed.items;
        const pitch = @min(22, (area.h - 66) / @as(f32, @floatFromInt(@max(1, units.len))));
        const size = @min(16, pitch * 0.75);
        const top = area.y + 58;
        const next_right = area.x + 170;
        const column = 47;
        panel.engrave(.{ next_right, area.y + 38 }, 14, color.faint_ink, .right, names.next_instruction);
        for (0..4) |index| {
            const digit = [1]u8{'0' + @as(u8, @intCast(index))};
            panel.engrave(.{ next_right + column * @as(f32, @floatFromInt(index + 1)), area.y + 38 }, 14, color.faint_ink, .right, &digit);
        }
        var buffer: [32]u8 = undefined;
        for (units, 0..) |number, row| {
            const y = top + pitch * @as(f32, @floatFromInt(row));
            if (row % 2 == 0) panel.fill(.{ .x = area.x + 12, .y = y, .w = area.w - 24, .h = pitch }, color.dead, 0);
            const baseline = y + (pitch - size) / 2;
            panel.engrave(.{ area.x + 18, baseline }, size, color.ink, .left, self.unitName(&buffer, number));
            if (control.machine.program_distributor.sequences[number].next) |address| {
                panel.engrave(.{ next_right, baseline }, size, color.ink, .right, print(&buffer, "{d}", .{address}));
                if (panel.clicked(.{ .x = next_right - column + 6, .y = y, .w = column, .h = pitch })) self.keyAddress(address);
            }
            for (control.machine.registers[number], 0..) |address, index| {
                const right = next_right + column * @as(f32, @floatFromInt(index + 1));
                const cell: Rect = .{ .x = right - column + 6, .y = y, .w = column, .h = pitch };
                const register: control_module.Register = .{ .number = number, .index = @intCast(index) };
                const chosen = std.meta.eql(control.target, .{ .register = register });
                if (chosen) panel.fill(cell, color.red, 2);
                panel.engrave(.{ right, baseline }, size, if (chosen) color.button_ink else color.ink, .right, print(&buffer, "{d}", .{address}));
                if (panel.clicked(cell)) control.target = if (chosen) .core else .{ .register = register };
            }
        }
    }

    /// An address and a word on keys, to read or change core or a register and to
    /// stop on.
    fn showCore(self: *Desk, panel: *const Panel, area: Rect) void {
        const names = self.text();
        self.plate(panel, area, names.memory, .memory);
        const control = self.control;
        const right = area.x + area.w - 14;
        const word_row: BitRow = .{ .right = right, .y = area.y + 160, .count = 24, .pitch = 22, .gap = 14 };
        const address_row: BitRow = .{ .right = word_row.left() + 15 * 22 + 4 * 14, .y = area.y + 88, .count = 15, .pitch = 22, .gap = 14 };

        var buffer: [64]u8 = undefined;
        var name: [32]u8 = undefined;
        panel.engrave(.{ address_row.left(), address_row.y - 40 }, 17, color.ink, .left, print(&buffer, "{s}  {d}", .{ names.address, control.keyed_address }));
        switch (control.target) {
            .core => {},
            .register => |register| panel.engrave(.{ right, address_row.y - 40 }, 17, color.red, .right, print(&buffer, "{s} {s} {d}", .{
                names.register, self.unitName(&name, register.number), register.index,
            })),
        }
        panel.engrave(.{ word_row.left(), word_row.y - 38 }, 17, color.ink, .left, print(&buffer, "{s}  {f}   {f}   {f}", .{
            names.word, control.keyed_word, character.Shown{ .word = control.keyed_word }, self.listed(control.keyed_address, control.keyed_word),
        }));
        self.explain(panel, address_row.area(), .address_keys);
        self.explain(panel, word_row.area(), .word_keys);
        const address: Address = @intCast(panel.keyRow(address_row, control.keyed_address));
        if (address != control.keyed_address) self.keyAddress(address);
        control.keyed_word = .fromInt(panel.keyRow(word_row, control.keyed_word.toInt()));

        const y = area.y + 68;
        if (self.button(panel, .{ .x = right - 216, .y = y, .w = 102, .h = 38 }, names.read, .{ .tint = color.button, .live = control.canForce(), .hint = .read })) {
            self.refusal = if (control.display()) |_| null else |err| .{ .read = .of(err) };
        }
        if (self.button(panel, .{ .x = right - 102, .y = y, .w = 102, .h = 38 }, names.write, .{ .tint = color.red, .live = control.canForce(), .hint = .write })) {
            self.refusal = if (control.force()) |_| null else |err| .{ .write = .of(err) };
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
            const row: BitRow = .{ .right = strip.x + strip.w - 10, .y = strip.y + 20, .count = 24, .pitch = 11, .gap = 5 };
            panel.lampRow(row, word.toInt(), 4, .on_strip);
            var digits: [4]u8 = undefined;
            for (0..row.count) |position| if (position % 3 == 0 or position == row.count - 1) {
                panel.engrave(.{ row.center(position), strip.y }, 11, color.strip_ink, .center, print(&digits, "{d}", .{position + 1}));
            };
        }
        var line: [160]u8 = undefined;
        var name: [32]u8 = undefined;
        const serving = self.unitName(&name, distributor.serving);
        panel.engrave(.{ area.x + 12, area.y + 126 }, 16, color.ink, .left, print(&line, "{s} {d}   {s} {s}   {s} {d}", .{
            names.current_address, distributor.current,        names.serving, if (serving.len > 0) serving else names.nobody,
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
    fn showDrives(self: *Desk, panel: *const Panel, whole: Rect) !void {
        self.plate(panel, whole, self.text().tape_drives, .drives);
        const paper_tape_height = 28;
        try self.showPaperTape(panel, .{ .x = whole.x, .y = whole.y + 38, .w = whole.w, .h = paper_tape_height });
        try self.showCards(panel, .{ .x = whole.x, .y = whole.y + 38 + paper_tape_height, .w = whole.w, .h = paper_tape_height });
        const media_height = 2 * paper_tape_height;
        const area: Rect = .{ .x = whole.x, .y = whole.y + media_height, .w = whole.w, .h = whole.h - media_height };
        const per_row = 6;
        const drives = &self.control.machine.drives.drives;
        var mounted_count: usize = 0;
        for (drives) |*drive| mounted_count += @intFromBool(drive.tape != null);
        if (mounted_count == 0) {
            return panel.engrave(.{ area.x + 12, area.y + 44 }, 16, color.faint_ink, .left, self.text().no_tapes);
        }
        const rows: f32 = @floatFromInt(std.math.divCeil(usize, mounted_count, per_row) catch unreachable);
        const pitch: [2]f32 = .{ 57, @min(36, (area.h - 46) / rows) };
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

    /// The first paper tape reader and punch: their call lamps, a button for each that
    /// answers, how far the tape has been read and how much was punched.
    fn showPaperTape(self: *Desk, panel: *const Panel, area: Rect) !void {
        const names = self.text();
        const machine = &self.control.machine;
        const half = area.w / 2;
        const button_width = 92;
        if (machine.first(paper_tape_units.Reader)) |reader| {
            const face: Rect = .{ .x = area.x + 31, .y = area.y, .w = button_width, .h = 24 };
            try self.showCaller(panel, face, paper_tape_units.Reader, .paper_tape);
            const rows = reader.tape.rows.items.len;
            const strip: Rect = .{ .x = face.x + face.w + 8, .y = area.y + 8, .w = half - button_width - 49, .h = 8 };
            const run = if (rows == 0) 0 else @as(f32, @floatFromInt(reader.tape.position)) / @as(f32, @floatFromInt(rows));
            panel.fill(strip, color.paper, 1);
            panel.fill(.{ .x = strip.x, .y = strip.y, .w = strip.w * run, .h = strip.h }, color.red, 1);
            panel.outline(strip, color.plate_edge, 1, 1);
        }
        if (machine.first(paper_tape_units.Punch)) |punch| {
            const face: Rect = .{ .x = area.x + half + 19, .y = area.y, .w = button_width, .h = 24 };
            try self.showCaller(panel, face, paper_tape_units.Punch, .paper_tape);
            var buffer: [32]u8 = undefined;
            panel.engrave(.{ face.x + face.w + 8, area.y + 4 }, 14, color.ink, .left, print(&buffer, "{d} {s}", .{ punch.tape.rows.items.len, names.tape_punched }));
        }
    }

    /// The first card unit: its call lamp, a button that answers, and where its cards
    /// are.
    fn showCards(self: *Desk, panel: *const Panel, area: Rect) !void {
        const names = self.text();
        const machine = &self.control.machine;
        const unit = machine.first(CardUnit) orelse return;
        const face: Rect = .{ .x = area.x + 31, .y = area.y, .w = 92, .h = 24 };
        try self.showCaller(panel, face, CardUnit, .cards);
        var buffer: [96]u8 = undefined;
        panel.engrave(.{ face.x + face.w + 8, area.y + 4 }, 14, color.ink, .left, print(&buffer, "{d} {s}   {d} {s}   {d} {s}", .{
            unit.magazine.remaining(),                                           names.cards_to_read,
            unit.stackers[0].cards.items.len,                                    names.cards_stacked,
            unit.stackers[1].cards.items.len + unit.stackers[2].cards.items.len, names.cards_in_pockets,
        }));
    }

    /// The call lamp of the first unit of this type, and a button that answers it.
    fn showCaller(self: *Desk, panel: *const Panel, face: Rect, comptime Unit: type, hint: Hint) !void {
        const machine = &self.control.machine;
        const number = machine.find(Unit).?;
        const unit = machine.unitOf(number).?;
        const lamp = unit.lamp();
        panel.lamp(.{ face.x - 11, face.y + face.h / 2 }, 5, lamp != .off, callStyle(lamp));
        const name = language.of(self.text().elements, @as(Kind, unit.*));
        if (self.button(panel, face, name, .{ .tint = color.button, .live = lamp != .off, .hint = hint })) try self.control.pressStart(number);
    }

    /// Below the plates: the speed, the languages, and the explanation, which goes
    /// last because everything else has had its say by then.
    fn showFoot(self: *Desk, panel: *const Panel) void {
        const y = 958;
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
