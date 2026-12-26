//! How menus scroll and where submenus appear.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const settings = @import("settings.zig");
const ui = @import("ui");
const c = common.c;
const N_ = common.N_;
const Widget = ui.Widget;

export fn InitMenuPreferences(parent: ?*anyopaque) *c.Panel {
    return host_zig.Section(MenuPreferences).add(parent);
}

const MenuPreferences = struct {
    speeds: [5]*Widget,
    not_aligned: *Widget,
    aligned: *Widget,
    wraps: *Widget,
    scrolls: *Widget,
    vi_keys: *Widget,

    pub const title = N_("Menu Preferences");
    pub const description = N_("Menu usability related options. Scrolling speed,\nalignment of submenus etc.");
    pub const icon = "menuprefs";

    const RadioGroup = enum { speed, alignment };

    pub fn create(preferences: *MenuPreferences, host: *host_zig.Host) error{OutOfMemory}!void {
        const speed = try host.addFrame(.{ .x = 25, .y = 20, .w = 235, .h = 90 }, N_("Menu Scrolling Speed"));
        for (&preferences.speeds, 0..) |*button, i| {
            var name: [16]u8 = undefined;
            const images: ui.Button.Images = .{
                .normal = host.loadImage(std.fmt.bufPrintSentinel(&name, "speed{d}", .{i}, 0) catch unreachable),
                .selected = host.loadImage(std.fmt.bufPrintSentinel(&name, "speed{d}s", .{i}, 0) catch unreachable),
            };
            const x: i32 = @intCast(15 + 40 * i);
            button.* = try speed.addPicture(speed.at(x, 30, 40, 40), @backingInt(RadioGroup.speed), images, null);
        }

        const alignment = try host.addFrame(.{ .x = 280, .y = 20, .w = 220, .h = 90 }, N_("Submenu Alignment"));
        const group = @backingInt(RadioGroup.alignment);
        preferences.not_aligned = try alignment.addPicture(alignment.at(56, 25, 48, 48), group, .{ .normal = host.loadImage("menualign1"), .has_edge = true }, null);
        preferences.aligned = try alignment.addPicture(alignment.at(120, 25, 48, 48), group, .{ .normal = host.loadImage("menualign2"), .has_edge = true }, null);

        const options = try host.addFrame(.{ .x = 25, .y = 120, .w = 475, .h = 96 }, "");
        preferences.wraps = try options.addSwitch(options.at(25, 8, 440, 32), N_("Always open submenus inside the screen, instead of scrolling."));
        preferences.scrolls = try options.addSwitch(options.at(25, 34, 440, 32), N_("Scroll off-screen menus when pointer is moved over them."));
        preferences.vi_keys = try options.addSwitch(options.at(25, 58, 440, 32), N_("Use h/j/k/l keys to select menu options."));
    }

    pub fn load(preferences: *MenuPreferences) error{OutOfMemory}!void {
        preferences.speeds[settings.speed("MenuScrollSpeed")].select();
        (if (settings.boolean("AlignSubmenus")) preferences.aligned else preferences.not_aligned).select();
        preferences.wraps.setSelected(settings.boolean("WrapMenus"));
        preferences.scrolls.setSelected(settings.boolean("ScrollableMenus"));
        preferences.vi_keys.setSelected(settings.boolean("ViKeyMenus"));
    }

    pub fn store(preferences: *MenuPreferences) void {
        for (preferences.speeds, 0..) |button, i| if (button.isSelected()) settings.setSpeed("MenuScrollSpeed", i);
        settings.setBoolean("AlignSubmenus", preferences.aligned.isSelected());
        settings.setBoolean("WrapMenus", preferences.wraps.isSelected());
        settings.setBoolean("ScrollableMenus", preferences.scrolls.isSelected());
        settings.setBoolean("ViKeyMenus", preferences.vi_keys.isSelected());
    }
};
