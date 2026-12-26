//! How fast the mouse is, and what its buttons do.

const std = @import("std");
const autostart = @import("autostart.zig");
const common = @import("common.zig");
const DoubleClickTest = @import("doubleclick.zig").DoubleClickTest;
const host_zig = @import("host.zig");
const modifiers = @import("modifiers.zig");
const settings = @import("settings.zig");
const ui = @import("ui");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const N_ = common.N_;
const Widget = ui.Widget;

export fn InitMouseSettings(parent: ?*anyopaque) *c.Panel {
    return host_zig.Section(MouseSettings).add(parent);
}

const MouseSettings = struct {
    host: *host_zig.Host,
    /// The names of the modifiers, for the pop-up button.
    arena: std.heap.ArenaAllocator,
    modifier_names: []const []const u8,
    modifier: *Widget,
    /// How much faster it gets, and after how many pixels.
    speed: *Widget,
    acceleration: *Widget,
    threshold: *Widget,
    max_threshold: c_int,
    /// The one that is in use.
    current_acceleration: f32,
    delay_buttons: [delay_count]*Widget,
    delay: *Widget,
    tester: DoubleClickTest,
    ignores_buttons: *Widget,
    /// In the order of `buttons`.
    actions: [buttons.len]*Widget,

    pub const title = N_("Mouse Preferences");
    pub const description = N_("Mouse speed/acceleration, double click delay,\nmouse button bindings etc.");
    pub const icon = "mousesettings";

    const default_threshold = 4;

    /// The value of a setting, and what it is called here.
    const Choice = [2][:0]const u8;

    const button_actions = [_]Choice{
        .{ "None", N_("None") },
        .{ "OpenApplicationsMenu", N_("Applications Menu") },
        .{ "OpenWindowListMenu", N_("Window List Menu") },
        .{ "SelectWindows", N_("Select Windows") },
        .{ "MoveToPrevWorkspace", N_("Previous Workspace") },
        .{ "MoveToNextWorkspace", N_("Next Workspace") },
        .{ "MoveToPrevWindow", N_("Previous Window") },
        .{ "MoveToNextWindow", N_("Next Window") },
    };

    const wheel_actions = [_]Choice{
        .{ "None", N_("None") },
        .{ "SwitchWorkspaces", N_("Switch Workspaces") },
        .{ "SwitchWindows", N_("Switch Windows") },
    };

    const MouseButton = struct { setting: [:0]const u8, default: usize = 0, choices: []const Choice = &button_actions, text: [:0]const u8 };
    const buttons = [_]MouseButton{
        .{ .setting = "MouseLeftButtonAction", .default = 3, .text = N_("Left Button") },
        .{ .setting = "MouseMiddleButtonAction", .default = 2, .text = N_("Middle Button") },
        .{ .setting = "MouseRightButtonAction", .default = 1, .text = N_("Right Button") },
        .{ .setting = "MouseBackwardButtonAction", .text = N_("Back Button") },
        .{ .setting = "MouseForwardButtonAction", .text = N_("Forward Button") },
        .{ .setting = "MouseWheelAction", .choices = &wheel_actions, .text = N_("Mouse Wheel") },
        .{ .setting = "MouseWheelTiltAction", .choices = &wheel_actions, .text = N_("Mouse Wheel Tilt") },
    };

    const delay_count = 5;

    /// Of the double clicks that a button stands for, in milliseconds.
    fn delayOf(button: usize) c_int {
        return @intCast(170 + 75 * button);
    }

    pub fn create(mouse: *MouseSettings, host: *host_zig.Host) error{OutOfMemory}!void {
        mouse.host = host;
        mouse.arena = .init(gpa);

        const speed = try host.addFrame(.{ .x = 9, .y = 54, .w = 219, .h = 85 }, N_("Mouse Speed"));
        _ = try host.panel.addLabel(speed.at(8, 10, 40, 46), .{ .font = host.font, .image = host.loadShades("mousespeed") });
        mouse.speed = try host.panel.addSlider(speed.at(58, 30, 150, 15), .{ .min = 0, .max = 40, .value = 0, .continuous = false }, .init(mouse, onSpeed));
        _ = try host.panel.addLabel(speed.at(8, 58, 50, 16), .{ .text = tr("Accel.:"), .font = host.font, .alignment = .right });
        mouse.acceleration = try host.panel.addField(speed.at(58, 56, 40, 20), host.font, "", true);
        mouse.acceleration.on_finished = .init(mouse, onSpeedTyped);
        _ = try host.panel.addLabel(speed.at(98, 58, 80, 16), .{ .text = tr("Threshold:"), .font = host.font, .alignment = .right });
        mouse.threshold = try host.panel.addField(speed.at(178, 56, 30, 20), host.font, "", true);
        mouse.threshold.on_finished = .init(mouse, onSpeedTyped);

        const modifier = try host.addFrame(.{ .x = 9, .y = 5, .w = 219, .h = 46 }, N_("Mouse Grab Modifier"));
        modifier.frame.hint = tr("Keyboard modifier to use for actions that\ninvolve dragging windows with the mouse,\nclicking inside the window.");
        const arena = mouse.arena.allocator();
        mouse.modifier_names = try modifiers.list(host.display, arena);
        const names = try arena.alloc(ui.PopUp.Item, mouse.modifier_names.len);
        for (names, mouse.modifier_names) |*item, name| item.* = .{ .text = name };
        mouse.modifier = try host.panel.addPopUp(modifier.at(20, 17, 178, 20), .{ .font = host.font, .items = names }, null);

        const delay = try host.addFrame(.{ .x = 9, .y = 142, .w = 219, .h = 80 }, N_("Double-Click Delay"));
        for (&mouse.delay_buttons, 0..) |*button, i| {
            const x: i32 = @intCast(18 + 40 * i);
            button.* = try delay.addPicture(delay.at(x, 18, 25, 25), 0, host.loadChoice("timer", i + 1), .init(mouse, onDelay));
        }
        try mouse.tester.create(host, delay.at(20, 48, 84, 24), tr("Test"));
        mouse.delay = try host.panel.addField(delay.at(130, 50, 40, 20), host.font, "", true);
        _ = try host.panel.addLabel(delay.at(173, 54, 40, 16), .{ .text = tr("ms"), .font = host.fontOfSize(10), .color = ui.colors.dark_gray });

        const workspace = try host.addFrame(.{ .x = 236, .y = 5, .w = 276, .h = 217 }, N_("Workspace Mouse Actions"));
        mouse.ignores_buttons = try workspace.addSwitch(workspace.at(10, 15, 254, 18), N_("Disable mouse actions"));
        mouse.ignores_buttons.action = .init(mouse, onIgnoring);
        for (&mouse.actions, buttons, 0..) |*action, button, i| {
            const y: i32 = @intCast(37 + 25 * i);
            _ = try host.panel.addLabel(workspace.at(4, y, 115, 20), .{ .text = tr(button.text), .font = host.font, .alignment = .right });
            const items = try arena.alloc(ui.PopUp.Item, button.choices.len);
            for (items, button.choices) |*item, choice| item.* = .{ .text = tr(choice[1]) };
            action.* = try host.panel.addPopUp(workspace.at(121, y, 145, 20), .{ .font = host.font, .items = items }, null);
        }
    }

    fn onIgnoring(mouse: *MouseSettings, button: *Widget) void {
        for (mouse.actions) |action| action.setEnabled(!button.isSelected());
    }

    // The speed. It changes at once, but only until the server ends: the script does it again.

    fn accelerationAt(step: i32) f32 {
        return 0.25 + 0.25 * @as(f32, @floatFromInt(step));
    }

    fn onSpeed(mouse: *MouseSettings, slider: *Widget) void {
        mouse.current_acceleration = accelerationAt(slider.value());
        mouse.showAcceleration() catch common.oom();
        mouse.useSpeed();
    }

    fn showAcceleration(mouse: *MouseSettings) error{OutOfMemory}!void {
        var buffer: [64]u8 = undefined;
        // With the decimal point of the language, as when it is read
        const length = c.snprintf(&buffer, buffer.len, "%.2f", @as(f64, mouse.current_acceleration));
        try mouse.acceleration.setText(buffer[0..@min(@as(usize, @intCast(length)), buffer.len - 1)]);
    }

    fn typedAcceleration(mouse: *const MouseSettings) ?f32 {
        const value = settings.parseNumber(f32, "%f", mouse.acceleration.text()) orelse return null;
        return if (value >= 0) value else null;
    }

    fn onSpeedTyped(mouse: *MouseSettings, _: *Widget) void {
        mouse.current_acceleration = mouse.typedAcceleration() orelse
            return mouse.complain(tr("Invalid mouse acceleration value. Must be a positive real value."));
        mouse.useSpeed();
    }

    fn useSpeed(mouse: *MouseSettings) void {
        const threshold = settings.parseNumber(c_int, "%i", mouse.threshold.text()) orelse -1;
        if (threshold < 0 or threshold > mouse.max_threshold)
            return mouse.complain(tr("Invalid mouse acceleration threshold value. Must be the number of pixels to travel before accelerating."));
        _ = c.XChangePointerControl(mouse.host.display, c.True, c.True, tenths(mouse.current_acceleration), 10, threshold);
    }

    fn tenths(acceleration: f32) c_int {
        return std.math.lossyCast(c_int, acceleration * 10);
    }

    /// Waits until the user has closed the message.
    fn complain(mouse: *MouseSettings, message: [:0]const u8) void {
        _ = c.WMRunAlertPanel(mouse.host.screen, c.GetWindow(), tr("Error"), message, tr("OK"), null, null);
        mouse.host.panel.releaseMouse();
    }

    fn onDelay(mouse: *MouseSettings, pushed: *Widget) void {
        for (mouse.delay_buttons, 0..) |button, i| if (button == pushed) {
            c.WINGsConfiguration.doubleClickDelay = @intCast(delayOf(i));
            mouse.showDelay(delayOf(i)) catch common.oom();
        };
    }

    fn showDelay(mouse: *MouseSettings, delay: c_int) error{OutOfMemory}!void {
        var buffer: [16]u8 = undefined;
        try mouse.delay.setText(std.fmt.bufPrint(&buffer, "{d}", .{delay}) catch unreachable);
    }

    pub fn load(mouse: *MouseSettings) error{OutOfMemory}!void {
        for (mouse.actions, buttons) |action, button| action.choose(wantedAction(button));
        mouse.ignores_buttons.setSelected(settings.boolean("DisableWSMouseActions"));
        onIgnoring(mouse, mouse.ignores_buttons);

        try mouse.loadSpeed();

        const delay = settings.integer("DoubleClickTime");
        for (mouse.delay_buttons, 0..) |button, i| if (delayOf(i) == delay) {
            button.select();
            button.click();
        };
        try mouse.showDelay(delay);

        mouse.loadModifier();
    }

    fn wantedAction(button: MouseButton) usize {
        const wanted = settings.string(button.setting) orelse return button.default;
        for (button.choices, 0..) |choice, i| if (settings.eql(choice[0], wanted)) return i;
        common.warning(@src(), tr("bad value %s for option %s"), .{ wanted.ptr, button.setting.ptr });
        return button.default;
    }

    fn loadSpeed(mouse: *MouseSettings) error{OutOfMemory}!void {
        const display = mouse.host.display;
        var numerator: c_int = 0;
        var denominator: c_int = 1;
        var threshold: c_int = 0;
        _ = c.XGetPointerControl(display, &numerator, &denominator, &threshold);
        mouse.max_threshold = @max(threshold, c.XDisplayWidth(display, c.XDefaultScreen(display)));
        var buffer: [16]u8 = undefined;
        try mouse.threshold.setText(std.fmt.bufPrint(&buffer, "{d}", .{threshold}) catch unreachable);

        const acceleration = @as(f32, @floatFromInt(numerator)) / @as(f32, @floatFromInt(denominator));
        mouse.current_acceleration = acceleration;
        mouse.speed.setValue(std.math.lossyCast(i32, (acceleration - 0.25) / 0.25));
        try mouse.showAcceleration();
    }

    fn loadModifier(mouse: *MouseSettings) void {
        const setting = settings.string("ModifierKey") orelse "mod1";
        const name = modifiers.nameOf(mouse.host.display, setting);
        if (name) |wanted| for (mouse.modifier_names, 0..) |known, i| {
            if (std.mem.find(u8, known, wanted) != null) return mouse.modifier.choose(i);
        };
        mouse.modifier.choose(0);
        const used = gpa.dupeSentinel(u8, mouse.modifier_names[0], 0) catch common.oom();
        defer gpa.free(used);
        common.warning(@src(), tr("modifier key %s for option ModifierKey was not recognized. Using %s as default"), .{ (name orelse setting).ptr, used.ptr });
    }

    pub fn store(mouse: *MouseSettings) void {
        if (c.WMGetUDBoolForKey(c.WMGetStandardUserDefaults(), "NoXSetStuff") == 0) mouse.storeSpeed();

        const delay = settings.parse(mouse.delay.text());
        if (delay > 0) settings.setInteger("DoubleClickTime", delay);
        settings.setBoolean("DisableWSMouseActions", mouse.ignores_buttons.isSelected());
        for (mouse.actions, buttons) |action, button| settings.setString(button.setting, button.choices[action.choice()][0]);

        // Without the keys
        const chosen = mouse.modifier_names[mouse.modifier.choice()];
        const name = gpa.dupeSentinel(u8, chosen[0 .. std.mem.findScalar(u8, chosen, ' ') orelse chosen.len], 0) catch common.oom();
        defer gpa.free(name);
        settings.setString("ModifierKey", name);
    }

    fn storeSpeed(mouse: *MouseSettings) void {
        // It may have been typed without leaving the field
        if (mouse.typedAcceleration()) |acceleration| mouse.current_acceleration = acceleration;
        const typed = settings.parseNumber(c_int, "%i", mouse.threshold.text()) orelse -1;
        const threshold = if (typed < 0) default_threshold else typed;

        var buffer: [64]u8 = undefined;
        const command = std.fmt.bufPrint(&buffer, "xset m {d}/10 {d}", .{ tenths(mouse.current_acceleration), threshold }) catch unreachable;
        const path = std.fmt.allocPrintSentinel(gpa, "{s}/autostart", .{c.wuserconfigpath()}, 0) catch common.oom();
        defer gpa.free(path);
        autostart.setCommand(path, "xset m", command) catch |failure| switch (failure) {
            error.OutOfMemory => common.oom(),
            else => common.failure(@src(), tr("could not create %s"), .{path.ptr}),
        };
    }
};
