//! The fonts of the window manager.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const display = @import("x11/display.zig");
const gpa = common.gpa;
const fontnames = @import("fontnames");
const fontsettings = @import("fontsettings");
const programsettings = @import("programsettings.zig");
const render = @import("render");
const shortening = @import("shorten.zig");

pub const Font = render.Font;
pub const Weight = fontnames.Weight;
const Fonts = fontnames.Fonts(common, settings);

/// The headers know the type only by its name.
pub fn get(font: ?*Font) *render.Font {
    return @ptrCast(@alignCast(font.?));
}

/// One that the user has chosen. Null if it cannot be opened.
pub fn chosen(name: [:0]const u8) ?*Font {
    prepare();
    return forHeaders((Fonts.keep(name) orelse return null).font);
}

pub fn forHeaders(font: *render.Font) *Font {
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

/// The text as it fits, for free().
pub fn shorten(font: *render.Font, text: [*:0]const u8, longest: c_int) [*:0]u8 {
    return (shortening.shorten(gpa, std.mem.span(text), longest, font) catch common.oom()).ptr;
}

var known_settings: ?fontnames.Settings = null;

fn settings() fontnames.Settings {
    return known_settings.?;
}

/// Reads what the user has set. Only once, for the next start.
fn prepare() void {
    if (known_settings != null) return;
    render.setFontSettings(fontsettings.read(display.dpy.?, display.wDefaultScreen()));
    const size = programsettings.number("DefaultFontSize");
    known_settings = .{
        .names = .init(.{
            .normal = nonEmpty("SystemFont") orelse "sans serif",
            .bold = nonEmpty("BoldSystemFont") orelse "sans serif:bold",
        }),
        .size = if (size > 0) size else 12,
        .antialias = !programsettings.isSet("AntialiasedText") or programsettings.boolean("AntialiasedText"),
    };
}

fn nonEmpty(setting: [:0]const u8) ?[:0]const u8 {
    const name = programsettings.string(setting) orelse return null;
    return if (name.len == 0) null else gpa.dupeSentinel(u8, name, 0) catch common.oom();
}
