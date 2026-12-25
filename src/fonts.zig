//! The fonts of the renderer that belong to those of WINGs.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const display = @import("x11/display.zig");
const gpa = common.gpa;
const render = @import("render");
const shortening = @import("shorten.zig");

var opened: std.StringHashMapUnmanaged(*render.Font) = .empty;

/// They stay open: there are only a few, unless somebody keeps trying new ones.
pub fn get(font: ?*c.WMFont) *render.Font {
    return byName(std.mem.span(@as([*:0]const u8, c.WMGetFontName(font))));
}

pub const Weight = enum { normal, bold };

/// The fonts for text in dialogs. Size 0 is the usual one.
pub fn system(weight: Weight, size: c_int) *render.Font {
    const names = &(system_fonts orelse readNames());
    const name = switch (weight) {
        .normal => names.normal,
        .bold => names.bold,
    };
    // Names of X start like this
    const pattern = (if (name[0] == '-') XftXlfdParse(name, c.False, c.False) else c.FcNameParse(name)) orelse
        c.FcNameParse("sans serif") orelse common.oom();
    defer c.FcPatternDestroy(pattern);
    if (size > 0) {
        _ = c.FcPatternDel(pattern, "pixelsize");
        _ = c.FcPatternAddDouble(pattern, "pixelsize", @floatFromInt(size));
    } else if (!has(pattern, "size") and !has(pattern, "pixelsize")) {
        _ = c.FcPatternAddDouble(pattern, "pixelsize", @floatFromInt(names.size));
    }
    const complete = c.FcNameUnparse(pattern) orelse common.oom();
    defer c.FcStrFree(complete);
    return named(std.mem.span(@as([*:0]const u8, complete)));
}

/// The text as it fits, for wfree().
pub fn shorten(font: ?*c.WMFont, text: [*:0]const u8, longest: c_int) [*:0]u8 {
    const measured: Measured = .{ .font = font };
    return (shortening.shorten(gpa, std.mem.span(text), longest, measured) catch common.oom()).ptr;
}

const Measured = struct {
    font: ?*c.WMFont,

    pub fn width(measured: Measured, text: []const u8) c_int {
        return c.WMWidthOfString(measured.font, text.ptr, common.cast(c_int, text.len));
    }
};

extern "c" fn XftXlfdParse(name: [*:0]const u8, ignore_scalable: c_int, complete: c_int) ?*c.FcPattern;

fn has(pattern: ?*c.FcPattern, name: [*:0]const u8) bool {
    var value: c.FcValue = undefined;
    return c.FcPatternGet(pattern, name, 0, &value) == c.FcResultMatch;
}

const Names = struct { normal: [*:0]const u8, bold: [*:0]const u8, size: c_int, antialias: bool };

/// Read only once: the dialogs have to fit to those that WINGs still has.
var system_fonts: ?Names = null;

fn readNames() Names {
    const defaults = c.WMGetStandardUserDefaults();
    const size = c.WMGetUDIntegerForKey(defaults, "DefaultFontSize");
    const names: Names = .{
        .normal = nonEmpty(c.WMGetUDStringForKey(defaults, "SystemFont")) orelse "sans serif",
        .bold = nonEmpty(c.WMGetUDStringForKey(defaults, "BoldSystemFont")) orelse "sans serif:bold",
        .size = if (size > 0) size else 12,
        .antialias = c.WMGetUDObjectForKey(defaults, "AntialiasedText") == null or c.WMGetUDBoolForKey(defaults, "AntialiasedText") != 0,
    };
    system_fonts = names;
    return names;
}

fn nonEmpty(name: [*c]const u8) ?[*:0]const u8 {
    return if (name == null or name[0] == 0) null else name;
}

pub fn named(name: [:0]const u8) *render.Font {
    const names = system_fonts orelse readNames();
    if (names.antialias or std.mem.find(u8, name, ":antialias=") != null) return byName(name);
    const complete = std.fmt.allocPrintSentinel(gpa, "{s}:antialias=false", .{name}, 0) catch common.oom();
    defer gpa.free(complete);
    return byName(complete);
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
    return .{
        .dpi = number(f64, "dpi") orelse display.dotsPerInch(),
        .antialias = boolean("antialias"),
        .hinting = boolean("hinting"),
        .autohint = boolean("autohint"),
        .hint_style = constant("hintstyle"),
        .rgba = constant("rgba") orelse display.subpixelOrder(),
        .lcd_filter = constant("lcdfilter"),
    };
}

fn resource(name: [*:0]const u8) ?[:0]const u8 {
    return display.resource("Xft", name);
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
