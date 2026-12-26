//! What appears while windows are moved, which balloons there are, and more about the convenience.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const settings = @import("settings.zig");
const ui = @import("ui");
const c = common.c;
const tr = common.tr;
const N_ = common.N_;
const Widget = ui.Widget;

export fn InitPreferences(parent: ?*anyopaque) *c.Panel {
    return host_zig.Section(Preferences).add(parent);
}

const Preferences = struct {
    size_display: *Widget,
    position_display: *Widget,
    /// In the order of `balloon_settings`.
    balloons: [balloon_settings.len]*Widget,
    /// In the order of `bounce_settings`.
    bounces: [bounce_settings.len]*Widget,
    border: *Widget,
    border_label: *Widget,
    border_text: [64]u8,
    border_left_right: *Widget,
    border_top_bottom: *Widget,

    pub const title = N_("Miscellaneous Ergonomic Preferences");
    pub const description = N_("Various settings like balloon text, geometry\ndisplays etc.");
    pub const icon = "ergonomic";

    /// A setting or a value of one, and what it is called here.
    const Choice = [2][:0]const u8;

    const size_displays = [_]Choice{
        .{ "corner", N_("Corner of screen") },
        .{ "center", N_("Center of screen") },
        .{ "floating", N_("Center of resized window") },
        .{ "line", N_("Technical drawing-like") },
        .{ "none", N_("Disabled") },
    };

    const position_displays = [_]Choice{
        .{ "corner", N_("Corner of screen") },
        .{ "center", N_("Center of screen") },
        .{ "floating", N_("Center of resized window") },
        .{ "none", N_("Disabled") },
    };

    const balloon_settings = [_]Choice{
        .{ "WindowTitleBalloons", N_("incomplete window titles") },
        .{ "MiniwindowTitleBalloons", N_("miniwindow titles") },
        .{ "AppIconBalloons", N_("application/dock icons") },
        .{ "HelpBalloons", N_("internal help") },
    };

    const Bounce = struct { setting: [:0]const u8, default: bool = false, text: [:0]const u8, hint: ?[:0]const u8 = null };
    const bounce_settings = [_]Bounce{
        .{ .setting = "DoNotMakeAppIconsBounce", .text = N_("Disable AppIcon bounce"), .hint = N_("By default, the AppIcon bounces when the application is launched") },
        .{ .setting = "BounceAppIconsWhenUrgent", .default = true, .text = N_("Bounce when the application wants attention") },
        .{ .setting = "RaiseAppIconsWhenBouncing", .text = N_("Raise AppIcon when bouncing"), .hint = N_("Otherwise you will not see it bouncing if\nthere is a window in front of the AppIcon") },
    };

    pub fn create(preferences: *Preferences, host: *host_zig.Host) error{OutOfMemory}!void {
        const size = try host.addFrame(.{ .x = 15, .y = 7, .w = 255, .h = 52 }, N_("Size Display"));
        size.frame.hint = tr("The position or style of the window size\ndisplay that's shown when a window is resized.");
        preferences.size_display = try addPopUp(size, &size_displays);

        const position = try host.addFrame(.{ .x = 15, .y = 66, .w = 255, .h = 52 }, N_("Position Display"));
        position.frame.hint = tr("The position or style of the window position\ndisplay that's shown when a window is moved.");
        preferences.position_display = try addPopUp(position, &position_displays);

        const balloons = try host.addFrame(.{ .x = 285, .y = 7, .w = 220, .h = 130 }, N_("Show balloon for..."));
        for (&preferences.balloons, balloon_settings, 0..) |*button, balloon, i| {
            button.* = try balloons.addSwitch(balloons.at(11, @intCast(20 + 26 * i), 198, 20), balloon[1]);
        }

        const bounces = try host.addFrame(.{ .x = 15, .y = 125, .w = 255, .h = 96 }, N_("AppIcon bouncing"));
        for (&preferences.bounces, bounce_settings, 0..) |*button, bounce, i| {
            button.* = try bounces.addSwitch(bounces.at(9, @intCast(16 + 26 * i), 237, 26), bounce.text);
            if (bounce.hint) |hint| button.*.hint = tr(hint);
        }

        const border = try host.addFrame(.{ .x = 285, .y = 144, .w = 220, .h = 77 }, N_("Workspace border"));
        preferences.border = try host.panel.addSlider(border.at(11, 22, 80, 15), .{ .min = 0, .max = 5, .value = 0 }, .init(preferences, onBorder));
        preferences.border_label = try host.panel.addLabel(border.at(105, 22, 100, 15), .{ .font = host.font });
        preferences.border_left_right = try border.addSwitch(border.at(11, 40, 95, 30), N_("Left/Right"));
        preferences.border_top_bottom = try border.addSwitch(border.at(110, 40, 105, 30), N_("Top/Bottom"));
    }

    fn addPopUp(group: host_zig.Group, comptime choices: []const Choice) error{OutOfMemory}!*Widget {
        var items: [choices.len]ui.PopUp.Item = undefined;
        for (&items, choices) |*item, choice| item.* = .{ .text = tr(choice[1]) };
        return group.host.panel.addPopUp(group.at(14, 20, 227, 20), .{ .font = group.host.font, .items = &items }, null);
    }

    fn onBorder(preferences: *Preferences, _: *Widget) void {
        const size = preferences.border.value();
        const buffer = &preferences.border_text;
        preferences.border_label.setLabel(switch (size) {
            0 => tr("OFF"),
            1 => tr("1 pixel"),
            else => blk: {
                // Some languages have different words for few and for many
                const format = if (size <= 4) tr("%i pixels") else tr("%i pixels ");
                _ = c.snprintf(buffer, buffer.len, format, size);
                break :blk std.mem.sliceTo(buffer, 0);
            },
        });
    }

    pub fn load(preferences: *Preferences) error{OutOfMemory}!void {
        preferences.size_display.choose(wantedDisplay("ResizeDisplay", &size_displays));
        preferences.position_display.choose(wantedDisplay("MoveDisplay", &position_displays));

        preferences.border.setValue(settings.integer("WorkspaceBorderSize"));
        onBorder(preferences, preferences.border);
        const border = settings.string("WorkspaceBorder") orelse "none";
        const all = settings.eql(border, "AllDirections");
        preferences.border_left_right.setSelected(all or settings.eql(border, "LeftRight"));
        preferences.border_top_bottom.setSelected(all or settings.eql(border, "TopBottom"));

        for (preferences.bounces, bounce_settings) |button, bounce| {
            const is_set = settings.string(bounce.setting) != null;
            button.setSelected(if (is_set) settings.boolean(bounce.setting) else bounce.default);
        }
        for (preferences.balloons, balloon_settings) |button, balloon| button.setSelected(settings.boolean(balloon[0]));
    }

    fn wantedDisplay(name: [*:0]const u8, choices: []const Choice) usize {
        const wanted = settings.string(name) orelse return 0;
        for (choices, 0..) |choice, i| if (settings.eql(choice[0], wanted)) return i;
        common.warning(@src(), tr("bad value \"%s\" for option %s, using default \"%s\""), .{ wanted.ptr, name, choices[0][0].ptr });
        return 0;
    }

    pub fn store(preferences: *Preferences) void {
        settings.setString("ResizeDisplay", size_displays[preferences.size_display.choice()][0]);
        settings.setString("MoveDisplay", position_displays[preferences.position_display.choice()][0]);
        const left_right = preferences.border_left_right.isSelected();
        const top_bottom = preferences.border_top_bottom.isSelected();
        settings.setString("WorkspaceBorder", if (left_right and top_bottom)
            "AllDirections"
        else if (left_right)
            "LeftRight"
        else if (top_bottom)
            "TopBottom"
        else
            "None");
        settings.setInteger("WorkspaceBorderSize", preferences.border.value());
        for (preferences.bounces, bounce_settings) |button, bounce| settings.setBoolean(bounce.setting, button.isSelected());
        for (preferences.balloons, balloon_settings) |button, balloon| settings.setBoolean(balloon[0], button.isSelected());
    }
};
