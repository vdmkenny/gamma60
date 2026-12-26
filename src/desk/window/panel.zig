//! Drawing and hit testing for the desk's plates, lamps, keys and buttons.
//!
//! Positions are in panel units on a sheet of `width` by `height`, scaled to fit
//! the window.

const std = @import("std");
const zgui = @import("zgui");

pub const width = 1600;
pub const height = 1000;

pub const Point = [2]f32;

pub const Rect = struct {
    x: f32,
    y: f32,
    w: f32,
    h: f32,

    pub fn inset(self: Rect, amount: f32) Rect {
        return .{ .x = self.x + amount, .y = self.y + amount, .w = self.w - 2 * amount, .h = self.h - 2 * amount };
    }

    /// The place of the same size `count` places to the right, 10 units apart.
    pub fn right(self: Rect, count: usize) Rect {
        return .{ .x = self.x + (self.w + 10) * @as(f32, @floatFromInt(count)), .y = self.y, .w = self.w, .h = self.h };
    }

    fn contains(self: Rect, point: Point) bool {
        return point[0] >= self.x and point[0] < self.x + self.w and point[1] >= self.y and point[1] < self.y + self.h;
    }
};

/// After the colour photograph of a desk [natan photograph], with its magenta cast
/// taken out by eye: grey-beige plates in a dark body, black and red keys, amber
/// lamps (`desk-appearance`).
pub const color = struct {
    pub const body = rgb(0x35302f);
    pub const body_ink = rgb(0xb9b2a4);
    pub const plate = rgb(0xbdb7a8);
    pub const plate_edge = rgb(0x8f897b);
    pub const ink = rgb(0x24211e);
    pub const faint_ink = rgb(0x5a554b);
    pub const strip = rgb(0x1d1b1a);
    pub const strip_ink = rgb(0xa6a79f);
    pub const paper = rgb(0xf3efe2);
    pub const highlight = rgb(0xe3c67f);
    pub const lamp = rgb(0xffc860);
    pub const lamp_glow = rgba(0xffb03055);
    pub const lamp_off = rgb(0x4d4438);
    pub const lamp_off_on_plate = rgb(0x97907f);
    pub const call = rgb(0x4fae62);
    pub const call_glow = rgba(0x4fae6255);
    pub const alarm = rgb(0xe2452f);
    pub const alarm_glow = rgba(0xe2452f55);
    pub const button = rgb(0x24231f);
    pub const button_face = rgb(0x3b3a35);
    pub const button_ink = rgb(0xf4f0e2);
    pub const red = rgb(0x9c2f22);
    pub const dead = rgb(0xaea898);
    pub const dead_ink = rgb(0x7d7768);
};

fn rgb(comptime hex: u24) u32 {
    return rgba(@as(u32, hex) << 8 | 0xff);
}

/// ImGui keeps red in the lowest byte.
fn rgba(comptime hex: u32) u32 {
    return @byteSwap(hex);
}

pub const Fonts = struct { engraving: zgui.Font, typewriter: zgui.Font };
/// Advance of a character of the typewriter face, for each unit of its size.
pub const typewriter_pitch = 0.6;

pub const Align = enum { left, center, right };
const Face = enum { engraving, typewriter };

pub const Panel = struct {
    draw: zgui.DrawList,
    fonts: Fonts,
    scale: f32,
    offset: Point,
    pointer: Point,
    pressed: bool,
    held: bool,

    /// `pointer` and `size` are in framebuffer pixels.
    pub fn begin(fonts: Fonts, size: Point, pointer: Point) Panel {
        const scale = @min(size[0] / width, size[1] / height);
        const offset: Point = .{ (size[0] - width * scale) / 2, (size[1] - height * scale) / 2 };
        return .{
            .draw = zgui.getBackgroundDrawList(),
            .fonts = fonts,
            .scale = scale,
            .offset = offset,
            .pointer = .{ (pointer[0] - offset[0]) / scale, (pointer[1] - offset[1]) / scale },
            .pressed = zgui.isMouseClicked(.left),
            .held = zgui.isMouseDown(.left),
        };
    }

    pub fn fill(self: *const Panel, area: Rect, tint: u32, rounding: f32) void {
        self.draw.addRectFilled(.{
            .pmin = self.place(.{ area.x, area.y }),
            .pmax = self.place(.{ area.x + area.w, area.y + area.h }),
            .col = tint,
            .rounding = rounding * self.scale,
        });
    }

    pub fn outline(self: *const Panel, area: Rect, tint: u32, rounding: f32, thickness: f32) void {
        self.draw.addRect(.{
            .pmin = self.place(.{ area.x, area.y }),
            .pmax = self.place(.{ area.x + area.w, area.y + area.h }),
            .col = tint,
            .rounding = rounding * self.scale,
            .thickness = thickness * self.scale,
        });
    }

    pub fn line(self: *const Panel, from: Point, to: Point, tint: u32, thickness: f32) void {
        self.draw.addLine(.{ .p1 = self.place(from), .p2 = self.place(to), .col = tint, .thickness = thickness * self.scale });
    }

    /// A plate let into the body.
    pub fn plate(self: *const Panel, area: Rect) void {
        self.fill(.{ .x = area.x - 3, .y = area.y - 3, .w = area.w + 6, .h = area.h + 6 }, color.strip, 4);
        self.fill(area, color.plate, 2);
        self.outline(area, color.plate_edge, 2, 1);
    }

    pub fn engrave(self: *const Panel, at: Point, size: f32, tint: u32, alignment: Align, text: []const u8) void {
        self.write(.engraving, at, size, tint, alignment, text);
    }

    pub fn typewrite(self: *const Panel, at: Point, size: f32, tint: u32, text: []const u8) void {
        self.write(.typewriter, at, size, tint, .left, text);
    }

    pub fn engravedWidth(self: *const Panel, size: f32, text: []const u8) f32 {
        zgui.pushFont(self.fonts.engraving, size * self.scale);
        defer zgui.popFont();
        return zgui.calcTextSize(text, .{})[0] / self.scale;
    }

    fn write(self: *const Panel, face: Face, at: Point, size: f32, tint: u32, alignment: Align, text: []const u8) void {
        const font = switch (face) {
            .engraving => self.fonts.engraving,
            .typewriter => self.fonts.typewriter,
        };
        const pixels = size * self.scale;
        var position = self.place(at);
        if (alignment != .left) {
            zgui.pushFont(font, pixels);
            defer zgui.popFont();
            const extent = zgui.calcTextSize(text, .{})[0];
            position[0] -= if (alignment == .center) extent / 2 else extent;
        }
        self.draw.addTextExtendedUnformatted(position, tint, text, .{ .font = font, .font_size = pixels });
    }

    pub const LampStyle = enum { on_strip, on_plate, call, alarm };

    pub fn lamp(self: *const Panel, at: Point, radius: f32, lit: bool, style: LampStyle) void {
        const center = self.place(at);
        const pixels = radius * self.scale;
        const glass, const glow = switch (style) {
            .alarm => .{ color.alarm, color.alarm_glow },
            .call => .{ color.call, color.call_glow },
            .on_strip, .on_plate => .{ color.lamp, color.lamp_glow },
        };
        if (lit) self.draw.addCircleFilled(.{ .p = center, .r = pixels * 1.9, .col = glow });
        self.draw.addCircleFilled(.{
            .p = center,
            .r = pixels,
            .col = if (lit) glass else if (style == .on_strip) color.lamp_off else color.lamp_off_on_plate,
        });
        if (style != .on_strip) {
            self.draw.addCircle(.{ .p = center, .r = pixels, .col = color.ink, .thickness = self.scale });
        }
    }

    /// One lamp per bit, position 1 at the right, spaced in groups of three.
    pub fn lampRow(self: *const Panel, bits: BitRow, value: u24, radius: f32, style: LampStyle) void {
        for (0..bits.count) |index| {
            self.lamp(.{ bits.center(index), bits.y }, radius, value >> @intCast(index) & 1 == 1, style);
        }
    }

    /// A row of keys, one per bit. Returns the value with any pressed key changed.
    pub fn keyRow(self: *const Panel, bits: BitRow, value: u24) u24 {
        var result = value;
        for (0..bits.count) |index| {
            const down = value >> @intCast(index) & 1 == 1;
            const area: Rect = .{ .x = bits.center(index) - 8, .y = bits.y - 13, .w = 16, .h = 26 };
            const octal_group_is_odd = index / 3 % 2 == 1;
            self.fill(.{ .x = area.x, .y = area.y + 3, .w = area.w, .h = area.h }, color.plate_edge, 3);
            const top: Rect = if (down) .{ .x = area.x, .y = area.y + 3, .w = area.w, .h = area.h } else area;
            const up_tint = if (octal_group_is_odd) color.button_face else color.button;
            self.fill(top, if (down) color.red else up_tint, 3);
            self.outline(top, color.ink, 3, 1);
            if (self.clicked(area)) result ^= @as(u24, 1) << @intCast(index);
        }
        return result;
    }

    /// A button that cannot be used now, flush with its plate.
    pub fn deadButton(self: *const Panel, area: Rect, text: []const u8) void {
        self.fill(area, color.dead, 4);
        self.outline(area, color.plate_edge, 4, 1);
        self.engrave(.{ area.x + area.w / 2, area.y + area.h / 2 - 9 }, 17, color.dead_ink, .center, text);
    }

    pub fn pushButton(self: *const Panel, area: Rect, text: []const u8, tint: u32, lit: bool) bool {
        const down = self.held and self.over(area);
        self.fill(.{ .x = area.x, .y = area.y + 3, .w = area.w, .h = area.h }, color.plate_edge, 4);
        const top: Rect = if (down) .{ .x = area.x, .y = area.y + 2, .w = area.w, .h = area.h } else area;
        self.fill(top, tint, 4);
        self.outline(top, if (lit) color.lamp else color.ink, 4, if (lit) 3 else 1);
        self.engrave(.{ top.x + top.w / 2, top.y + top.h / 2 - 9 }, 17, color.button_ink, .center, text);
        return self.clicked(area);
    }

    /// Keeps drawing inside `area` until `unclip`.
    pub fn clip(self: *const Panel, area: Rect) void {
        self.draw.pushClipRect(.{
            .pmin = self.place(.{ area.x, area.y }),
            .pmax = self.place(.{ area.x + area.w, area.y + area.h }),
        });
    }

    pub fn unclip(self: *const Panel) void {
        self.draw.popClipRect();
    }

    pub fn clicked(self: *const Panel, area: Rect) bool {
        return self.pressed and self.over(area);
    }

    pub fn over(self: *const Panel, area: Rect) bool {
        return area.contains(self.pointer);
    }

    fn place(self: *const Panel, point: Point) Point {
        return .{ self.offset[0] + point[0] * self.scale, self.offset[1] + point[1] * self.scale };
    }
};

/// Where the bits of a row sit.
pub const BitRow = struct {
    /// Right edge of position 1.
    right: f32,
    y: f32,
    count: usize,
    pitch: f32,
    /// Extra space between octal digits.
    gap: f32,

    pub fn center(self: BitRow, index: usize) f32 {
        const position: f32 = @floatFromInt(index);
        const group: f32 = @floatFromInt(index / 3);
        return self.right - self.pitch * (position + 0.5) - self.gap * group;
    }

    pub fn area(self: BitRow) Rect {
        return .{ .x = self.left(), .y = self.y - 16, .w = self.right - self.left(), .h = 32 };
    }

    pub fn left(self: BitRow) f32 {
        return self.center(self.count - 1) - self.pitch / 2;
    }
};
