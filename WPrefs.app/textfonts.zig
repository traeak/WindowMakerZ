//! The fonts for the text of WPrefs.

const std = @import("std");
const common = @import("common.zig");
const defaults = @import("defaults.zig");
const fontnames = @import("fontnames");
const fontsettings = @import("fontsettings");
const render = @import("render");
const c = common.c;

pub const Weight = fontnames.Weight;
const Fonts = fontnames.Fonts(common, settings);

/// Those of the usual size.
var usual: std.EnumArray(Weight, fontnames.Loaded) = undefined;

fn settings() fontnames.Settings {
    return .{
        .names = .init(.{ .normal = defaults.system_font, .bold = defaults.bold_system_font }),
        .size = defaults.font_size,
        .antialias = defaults.antialiased_text,
    };
}

/// Has to be called before the others, after the defaults are there.
pub fn init(display: *c.Display) error{FontNotFound}!void {
    render.setFontSettings(fontsettings.read(display, c.XDefaultScreen(display)));
    const normal = Fonts.load(.normal, 0);
    const bold = Fonts.load(.bold, 0) orelse normal;
    usual = .init(.{ .normal = normal orelse {
        common.warning(@src(), common.wingsText("could not load any fonts. Make sure your font installation and locale settings are correct."), .{});
        return error.FontNotFound;
    }, .bold = bold.? });
}

/// Size 0 is the usual one.
pub fn system(weight: Weight, size: c_int) *render.Font {
    return (Fonts.load(weight, size) orelse usual.get(weight)).font;
}

/// Of the usual size.
pub fn systemName(weight: Weight) [:0]const u8 {
    return usual.get(weight).name;
}

/// Any font. The caller has to close it.
pub const open = Fonts.open;
