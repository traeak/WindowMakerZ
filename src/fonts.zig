//! The fonts of the window manager.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const display = @import("x11/display.zig");
const gpa = common.gpa;
const fontnames = @import("fontnames");
const fontsettings = @import("fontsettings");
const render = @import("render");
const shortening = @import("shorten.zig");

pub const Weight = fontnames.Weight;
const Fonts = fontnames.Fonts(common, settings);

/// The headers know the type only by its name.
pub fn get(font: ?*c.WFont) *render.Font {
    return @ptrCast(@alignCast(font.?));
}

/// One that the user has chosen. Null if it cannot be opened.
pub fn chosen(name: [:0]const u8) ?*c.WFont {
    prepare();
    return forHeaders((Fonts.keep(name) orelse return null).font);
}

pub fn forHeaders(font: *render.Font) *c.WFont {
    return @ptrCast(font);
}

/// The fonts for text in dialogs. Size 0 is the usual one.
pub fn system(weight: Weight, size: c_int) *render.Font {
    const entry = systems.getOrPut(gpa, .{ weight, size }) catch common.oom();
    if (!entry.found_existing) {
        prepare();
        entry.value_ptr.* = if (Fonts.load(weight, size)) |loaded| loaded.font else lastResort();
    }
    return entry.value_ptr.*;
}

/// Those that were wanted already, so that there is only one warning for each.
var systems: std.AutoHashMapUnmanaged(struct { Weight, c_int }, *render.Font) = .empty;

pub fn named(name: [:0]const u8) *render.Font {
    prepare();
    if (Fonts.keep(name)) |loaded| return loaded.font;
    common.warning(@src(), common.wingsText("could not load font: %s."), .{name.ptr});
    return lastResort();
}

fn lastResort() *render.Font {
    const name = "sans serif:pixelsize=12";
    if (Fonts.keep(name)) |loaded| return loaded.font;
    common.fatal(@src(), common.wingsText("could not load font: %s."), .{@as([*:0]const u8, name)});
    std.process.exit(1);
}

/// The text as it fits, for wfree().
pub fn shorten(font: *render.Font, text: [*:0]const u8, longest: c_int) [*:0]u8 {
    return (shortening.shorten(gpa, std.mem.span(text), longest, font) catch common.oom()).ptr;
}

var known_settings: ?fontnames.Settings = null;

fn settings() fontnames.Settings {
    return known_settings.?;
}

/// Reads what the user has set. Only once: the text of dialogs has to fit to that of WINGs.
fn prepare() void {
    if (known_settings != null) return;
    render.setFontSettings(fontsettings.read(c.dpy.?, display.wDefaultScreen()));
    const defaults = c.WMGetStandardUserDefaults();
    const size = c.WMGetUDIntegerForKey(defaults, "DefaultFontSize");
    known_settings = .{
        .names = .init(.{
            .normal = nonEmpty(c.WMGetUDStringForKey(defaults, "SystemFont")) orelse "sans serif",
            .bold = nonEmpty(c.WMGetUDStringForKey(defaults, "BoldSystemFont")) orelse "sans serif:bold",
        }),
        .size = if (size > 0) size else 12,
        .antialias = c.WMGetUDObjectForKey(defaults, "AntialiasedText") == null or c.WMGetUDBoolForKey(defaults, "AntialiasedText") != 0,
    };
}

fn nonEmpty(name: [*c]const u8) ?[:0]const u8 {
    return if (name == null or name[0] == 0) null else gpa.dupeSentinel(u8, std.mem.span(@as([*:0]const u8, name)), 0) catch common.oom();
}
