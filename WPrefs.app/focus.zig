//! Which window gets the keys, and when windows come to the front.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const settings = @import("settings.zig");
const ui = @import("ui");
const c = common.c;
const tr = common.tr;
const N_ = common.N_;
const Widget = ui.Widget;

pub const Focus = struct {
    manual: *Widget,
    automatic: *Widget,
    colormap_manual: *Widget,
    colormap_automatic: *Widget,
    delay_buttons: [delays.len]*Widget,
    delay: *Widget,
    /// It comes from one of the buttons.
    delay_is_chosen: bool,
    ignores_click: *Widget,
    focuses_new: *Widget,
    keeps_focus: *Widget,
    raises: *Widget,

    pub const title = N_("Window Focus Preferences");
    pub const description = N_("Keyboard focus switching policy and related options.");
    pub const icon = "windowfocus";

    /// In milliseconds.
    const delays = [_]c_int{ 0, 10, 100, 350, 800 };

    const RadioGroup = enum { mode, colormap, delay };

    pub fn create(focus: *Focus, host: *host_zig.Host) error{OutOfMemory}!void {
        focus.delay_is_chosen = false;

        const mode = try host.addFrame(.{ .x = 15, .y = 10, .w = 240, .h = 125 }, N_("Input Focus Mode"));
        focus.manual = try mode.addRadio(mode.at(10, 15, 220, 50), @backingInt(RadioGroup.mode), N_("Manual:  Click on the window to set keyboard input focus"));
        focus.automatic = try mode.addRadio(mode.at(10, 65, 220, 50), @backingInt(RadioGroup.mode), N_("Auto:  Set keyboard input focus to the window under the mouse pointer"));

        const colormap = try host.addFrame(.{ .x = 15, .y = 143, .w = 240, .h = 77 }, N_("Install colormap from the window..."));
        colormap.frame.hint = tr("This option is for screens that can display only a limited number\nof colors at a time, so they use an indexed table of colors (called\na ColorMap) that each application customizes for its needs, and\nWindowMaker will set the global ColorMap dynamically from the\nactive application.\nYou can know the capability of your screen in WindowMaker's info\npanel as the 'visual'.");
        focus.colormap_manual = try colormap.addRadio(colormap.at(9, 18, 226, 24), @backingInt(RadioGroup.colormap), N_("...that has the input focus"));
        focus.colormap_automatic = try colormap.addRadio(colormap.at(9, 43, 226, 24), @backingInt(RadioGroup.colormap), N_("...that's under the mouse pointer"));

        const raise = try host.addFrame(.{ .x = 265, .y = 10, .w = 245, .h = 60 }, N_("Automatic Window Raise Delay"));
        for (&focus.delay_buttons, 0..) |*button, i| {
            const x: i32 = @intCast(12 + 30 * i);
            button.* = try raise.addPicture(raise.at(x, 25, 25, 25), @backingInt(RadioGroup.delay), host.loadChoice("timer", i), .init(focus, onDelayButton));
        }
        focus.delay = try host.panel.addField(raise.at(165, 28, 36, 20), host.font, "", true);
        focus.delay.action = .init(focus, onDelayTyped);
        _ = try host.panel.addLabel(raise.at(205, 32, 36, 16), .{ .text = tr("ms"), .font = host.fontOfSize(10), .color = ui.colors.dark_gray });

        const options = try host.addFrame(.{ .x = 265, .y = 76, .w = 245, .h = 144 }, "");
        focus.ignores_click = try options.addSwitch(options.at(10, 4, 228, 34), N_("Do not let applications receive the click used to focus windows"));
        focus.focuses_new = try options.addSwitch(options.at(10, 38, 228, 34), N_("Automatically focus new windows"));
        focus.keeps_focus = try options.addSwitch(options.at(10, 72, 228, 34), N_("Do not focus new windows that appear too late"));
        focus.keeps_focus.hint = tr("If you have done something else since you started a program,\nits window does not take the focus. Its icon bounces instead.");
        focus.raises = try options.addSwitch(options.at(10, 106, 228, 34), N_("Raise window when switching focus with keyboard"));
    }

    pub fn load(focus: *Focus) error{OutOfMemory}!void {
        const mode = settings.string("FocusMode") orelse "manual";
        if (isOneOf(mode, &.{ "manual", "clicktofocus" })) {
            focus.manual.select();
        } else if (isOneOf(mode, &.{ "auto", "semiauto", "sloppy" })) {
            focus.automatic.select();
        } else {
            common.warning(@src(), tr("bad option value %s for option FocusMode. Using default Manual"), .{mode.ptr});
            focus.manual.select();
        }

        const colormap = settings.string("ColormapMode") orelse "auto";
        if (isOneOf(colormap, &.{ "manual", "clicktofocus" })) {
            focus.colormap_manual.select();
        } else if (isOneOf(colormap, &.{ "auto", "focusfollowsmouse" })) {
            focus.colormap_automatic.select();
        } else {
            common.warning(@src(), tr("bad option value %s for option ColormapMode. Using default Auto"), .{colormap.ptr});
            focus.colormap_manual.select();
        }

        const delay = settings.integer("RaiseDelay");
        try focus.showDelay(delay);
        for (delays, focus.delay_buttons) |value, button| if (value == delay) {
            button.select();
            button.click();
        };

        focus.ignores_click.setSelected(settings.boolean("IgnoreFocusClick"));
        focus.focuses_new.setSelected(settings.boolean("AutoFocus"));
        focus.keeps_focus.setSelected(!settings.isSet("PreventFocusStealing") or settings.boolean("PreventFocusStealing"));
        focus.raises.setSelected(settings.boolean("CirculateRaise"));
    }

    fn isOneOf(value: []const u8, names: []const []const u8) bool {
        for (names) |name| if (settings.eql(value, name)) return true;
        return false;
    }

    fn showDelay(focus: *Focus, delay: c_int) error{OutOfMemory}!void {
        var buffer: [16]u8 = undefined;
        try focus.delay.setText(std.fmt.bufPrint(&buffer, "{d}", .{delay}) catch unreachable);
    }

    fn onDelayButton(focus: *Focus, pushed: *Widget) void {
        focus.delay_is_chosen = true;
        const delay = for (delays, focus.delay_buttons) |value, button| {
            if (button == pushed) break value;
        } else unreachable;
        (if (delay == 0) focus.delay.setText(tr("OFF")) else focus.showDelay(delay)) catch common.oom();
    }

    fn onDelayTyped(focus: *Focus, _: *Widget) void {
        if (!focus.delay_is_chosen) return;
        for (focus.delay_buttons) |button| button.setSelected(false);
        focus.delay_is_chosen = false;
    }

    pub fn store(focus: *Focus) void {
        settings.setString("FocusMode", if (focus.automatic.isSelected()) "sloppy" else "manual");
        settings.setString("ColormapMode", if (focus.colormap_manual.isSelected()) "manual" else "auto");
        settings.setInteger("RaiseDelay", settings.parse(focus.delay.text()));
        settings.setBoolean("IgnoreFocusClick", focus.ignores_click.isSelected());
        settings.setBoolean("AutoFocus", focus.focuses_new.isSelected());
        settings.setBoolean("PreventFocusStealing", focus.keeps_focus.isSelected());
        settings.setBoolean("CirculateRaise", focus.raises.isSelected());
    }
};
