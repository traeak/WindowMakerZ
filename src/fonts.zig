//! The fonts of the renderer that belong to those of WINGs.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;
const render = @import("render");

var opened: std.StringHashMapUnmanaged(*render.Font) = .empty;

/// They stay open: there are only a few, unless somebody keeps trying new ones.
pub fn get(font: ?*c.WMFont) *render.Font {
    return byName(std.mem.span(@as([*:0]const u8, c.WMGetFontName(font))));
}

pub const Weight = enum { normal, bold };

/// Size 0 is the usual one.
pub fn system(screen: *c.WScreen, weight: Weight, size: c_int) *render.Font {
    const font = switch (weight) {
        .normal => c.WMSystemFontOfSize(screen.wmscreen, size),
        .bold => c.WMBoldSystemFontOfSize(screen.wmscreen, size),
    };
    defer c.WMReleaseFont(font);
    return get(font);
}

/// The usual one if there is none like that.
pub fn named(screen: *c.WScreen, name: [*:0]const u8) *render.Font {
    const font = c.WMCreateFont(screen.wmscreen, name) orelse return system(screen, .normal, 0);
    defer c.WMReleaseFont(font);
    return get(font);
}

fn byName(name: [:0]const u8) *render.Font {
    if (opened.get(name)) |font| return font;
    if (opened.count() == 0) render.setFontSettings(settings());
    const font = render.Font.open(name) catch fallback: {
        const other = "sans serif:pixelsize=12";
        common.warning(@src(), common.tr("could not load font: %s."), .{name.ptr});
        break :fallback render.Font.open(other) catch {
            common.fatal(@src(), common.tr("could not load font: %s."), .{@as([*:0]const u8, other)});
            std.process.exit(1);
        };
    };
    const key = gpa.dupe(u8, name) catch common.oom();
    opened.put(gpa, key, font) catch common.oom();
    return font;
}

/// The X resources that Xft looks at.
fn settings() render.FontSettings {
    const screen = c.XDefaultScreen(c.dpy);
    const height: f64 = @floatFromInt(c.XDisplayHeight(c.dpy, screen));
    const mm: f64 = @floatFromInt(@max(1, c.XDisplayHeightMM(c.dpy, screen)));
    return .{
        .dpi = number(f64, "dpi") orelse height * 25.4 / mm,
        .antialias = boolean("antialias"),
        .hinting = boolean("hinting"),
        .autohint = boolean("autohint"),
        .hint_style = constant("hintstyle"),
        // The numbers of XRender are those of fontconfig
        .rgba = constant("rgba") orelse c.XRenderQuerySubpixelOrder(c.dpy, screen),
        .lcd_filter = constant("lcdfilter"),
    };
}

fn resource(name: [*:0]const u8) ?[:0]const u8 {
    return std.mem.span(@as([*:0]const u8, c.XGetDefault(c.dpy, "Xft", name) orelse return null));
}

fn number(comptime T: type, name: [*:0]const u8) ?T {
    const value = resource(name) orelse return null;
    return switch (T) {
        f64 => std.fmt.parseFloat(f64, value) catch null,
        else => std.fmt.parseInt(T, value, 0) catch null,
    };
}

fn boolean(name: [*:0]const u8) ?bool {
    const value = resource(name) orelse return null;
    if (value.len == 0) return null;
    return switch (std.ascii.toLower(value[0])) {
        't', 'y', '1' => true,
        'f', 'n', '0' => false,
        'o' => value.len > 1 and std.ascii.toLower(value[1]) == 'n',
        else => null,
    };
}

/// A number, or one of the names that fontconfig has for it.
fn constant(name: [*:0]const u8) ?c_int {
    const value = resource(name) orelse return null;
    var result: c_int = 0;
    if (c.FcNameConstant(value.ptr, &result) != 0) return result;
    return number(c_int, name);
}
