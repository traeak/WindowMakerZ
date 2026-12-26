//! What the user has set for the text of all programs: the X resources that Xft looks at.

const std = @import("std");
const render = @import("render");

const Display = opaque {};
extern "c" fn XGetDefault(display: *Display, program: [*:0]const u8, name: [*:0]const u8) ?[*:0]const u8;
extern "c" fn XDisplayHeight(display: *Display, screen: c_int) c_int;
extern "c" fn XDisplayHeightMM(display: *Display, screen: c_int) c_int;
extern "c" fn XRenderQuerySubpixelOrder(display: *Display, screen: c_int) c_int;
extern "c" fn FcNameConstant(name: [*:0]const u8, result: *c_int) c_int;

pub fn read(display: *anyopaque, screen: c_int) render.FontSettings {
    const resources: Resources = .{ .display = @ptrCast(display) };
    return .{
        .dpi = resources.number(f64, "dpi") orelse resources.dotsPerInch(screen),
        .antialias = resources.boolean("antialias"),
        .hinting = resources.boolean("hinting"),
        .autohint = resources.boolean("autohint"),
        .hint_style = resources.constant("hintstyle"),
        // The numbers of XRender are those of fontconfig
        .rgba = resources.constant("rgba") orelse XRenderQuerySubpixelOrder(resources.display, screen),
        .lcd_filter = resources.constant("lcdfilter"),
    };
}

const Resources = struct {
    display: *Display,

    fn dotsPerInch(resources: Resources, screen: c_int) f64 {
        const height: f64 = @floatFromInt(XDisplayHeight(resources.display, screen));
        const mm: f64 = @floatFromInt(@max(1, XDisplayHeightMM(resources.display, screen)));
        return height * 25.4 / mm;
    }

    fn get(resources: Resources, name: [*:0]const u8) ?[:0]const u8 {
        return std.mem.span(XGetDefault(resources.display, "Xft", name) orelse return null);
    }

    fn number(resources: Resources, comptime T: type, name: [*:0]const u8) ?T {
        const value = resources.get(name) orelse return null;
        return switch (T) {
            f64 => std.fmt.parseFloat(f64, value) catch null,
            else => std.fmt.parseInt(T, value, 0) catch null,
        };
    }

    fn boolean(resources: Resources, name: [*:0]const u8) ?bool {
        const value = resources.get(name) orelse return null;
        if (value.len == 0) return null;
        return switch (std.ascii.toLower(value[0])) {
            't', 'y', '1' => true,
            'f', 'n', '0' => false,
            'o' => value.len > 1 and std.ascii.toLower(value[1]) == 'n',
            else => null,
        };
    }

    /// A number, or one of the names that fontconfig has for it.
    fn constant(resources: Resources, name: [*:0]const u8) ?c_int {
        const value = resources.get(name) orelse return null;
        var result: c_int = 0;
        if (FcNameConstant(value.ptr, &result) != 0) return result;
        return resources.number(c_int, name);
    }
};
