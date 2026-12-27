//! All kinds of settings that have no place in another section.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const settings = @import("settings.zig");
const ui = @import("ui");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const N_ = common.N_;
const Widget = ui.Widget;

export fn InitExpert(parent: ?*anyopaque) *c.Panel {
    return host_zig.Section(Expert).add(parent);
}

const Option = struct {
    text: [:0]const u8,
    setting: [:0]const u8,
    kind: Kind = .{ .flag = false },

    const Kind = union(enum) {
        /// With what it is if there is no such setting.
        flag: bool,
        number: c_int,
        /// The pictures of the switch panel, or "None" if there is no panel.
        pictures,
        /// A setting of WPrefs and not of the window manager.
        own,
    };
};

/// In the order of their texts, without the translation.
const options = [_]Option{
    .{ .text = N_("Allow move half-maximized windows between multiple screens."), .setting = "MoveHalfMaximizedWindowsBetweenScreens" },
    .{ .text = N_("Allow windows to take focus using mouse wheel."), .setting = "MouseWheelFocus" },
    .{ .text = N_("Alternative transitions between states for half maximized windows."), .setting = "AlternativeHalfMaximized" },
} ++ (if (@hasDecl(c, "USE_RANDR")) [_]Option{
    .{ .text = N_("Automatically (de)activate monitors on hotplug events."), .setting = "HotplugMonitor" },
} else [_]Option{}) ++ [_]Option{
    .{ .text = N_("Automatically save session when exiting Window Maker."), .setting = "SaveSessionOnExit" },
    .{ .text = N_("Close rootmenu when mouse (left or right) is clicked outside focus."), .setting = "CloseRootMenuByLeftOrRightMouseClick" },
    .{ .text = N_("Cycle all windows from all workspaces."), .setting = "CycleAllWorkspaces" },
    .{ .text = N_("Cycle windows only on the active head."), .setting = "CycleActiveHeadOnly" },
    .{ .text = N_("Disable confirmation panel for the Kill command."), .setting = "DontConfirmKill" },
    .{ .text = N_("Disable miniwindows (icons for minimized windows). For use with KDE/GNOME."), .setting = "DisableMiniwindows" },
    .{ .text = N_("Disable selection animation for selected icons."), .setting = "DisableBlinking" },
    .{ .text = N_("Distance from corner to begin window snap."), .setting = "SnapCornerDetect", .kind = .{ .number = 10 } },
    .{ .text = N_("Distance from edge to begin window snap."), .setting = "SnapEdgeDetect", .kind = .{ .number = 1 } },
    .{ .text = N_("Do not set non-WindowMaker specific parameters (do not use xset)."), .setting = "NoXSetStuff", .kind = .own },
    .{ .text = N_("Double click on titlebar maximizes/minimizes a window to/from full screen."), .setting = "DbClickFullScreen" },
} ++ (if (@hasDecl(c, "XKB_MODELOCK")) [_]Option{
    .{ .text = N_("Enable keyboard language switch button in window titlebars."), .setting = "KbdModeLock" },
} else [_]Option{}) ++ [_]Option{
    .{ .text = N_("Enable workspace pager."), .setting = "EnableWorkspacePager" },
    .{ .text = N_("Highlight the icon of the application when it has the focus."), .setting = "HighlightActiveApp", .kind = .{ .flag = true } },
    .{ .text = N_("Ignore decoration hints for GTK applications."), .setting = "IgnoreGtkHints" },
    .{ .text = N_("Ignore minimized windows when cycling."), .setting = "CycleIgnoreMinimized" },
    .{ .text = N_("Keep dock on primary head."), .setting = "KeepDockOnPrimaryHead" },
    .{ .text = N_("Move mouse pointer with half maximized windows."), .setting = "PointerWithHalfMaxWindows" },
    .{ .text = N_("Open dialogs in the same workspace as their owners."), .setting = "OpenTransientOnOwnerWorkspace" },
    .{ .text = N_("Show app icons in window list."), .setting = "WindowListAppIcons" },
    .{ .text = N_("Show switch panel when cycling windows."), .setting = "SwitchPanelImages", .kind = .pictures },
    .{ .text = N_("Show workspace title on Clip."), .setting = "ShowClipTitle", .kind = .{ .flag = true } },
    .{ .text = N_("Smooth font edges (needs restart)."), .setting = "AntialiasedText", .kind = .{ .flag = true } },
    .{ .text = N_("Snap a window to edge or corner by dragging."), .setting = "WindowSnapping" },
    .{ .text = N_("Snap a window to the top to maximize it to the full screen."), .setting = "SnapToTopMaximizesFullscreen" },
    .{ .text = N_("Use SaveUnder in window frames, icons, menus and other objects."), .setting = "UseSaveUnders" },
    .{ .text = N_("Wrap dock-attached icons around the screen edges."), .setting = "WrapAppiconsInDock", .kind = .{ .flag = true } },
};

const Expert = struct {
    /// The switch or the field of each option.
    widgets: [options.len]*Widget,

    pub const title = N_("Expert User Preferences");
    pub const description = N_("Options for people who know what they're doing...\nAlso has some other misc. options.");
    pub const icon = "expert";

    const row_h = 25;
    /// The space for the widgets of a section.
    const section_w = 520;

    pub fn create(expert: *Expert, host: *host_zig.Host) error{OutOfMemory}!void {
        const panel = &host.panel;
        const area = try panel.addArea(.{ .x = 12, .y = 10, .w = 500, .h = 215 }, options.len * row_h + 8);
        const visible = area.kind.area.viewport(area.place);
        panel.adding_in = area;
        defer panel.adding_in = null;
        for (&expert.widgets, options, 0..) |*widget, option, i| {
            const x = visible.x + 5;
            const y = visible.y + 5 + row_h * @as(i32, @intCast(i));
            const text = tr(option.text);
            if (option.kind != .number) {
                widget.* = try panel.addButton(.{ .x = x, .y = y, .w = section_w - 40, .h = row_h }, .{ .kind = .@"switch", .text = text, .font = host.font }, null);
                continue;
            }
            widget.* = try panel.addField(.{ .x = x + 17, .y = y + 2, .w = 41, .h = 20 }, host.font, "", true);
            const less: ui.Button = .{ .text = "", .font = host.font, .picture = ui.down_arrow };
            const more: ui.Button = .{ .text = "", .font = host.font, .picture = ui.up_arrow };
            _ = try panel.addButton(.{ .x = x, .y = y + 4, .w = 16, .h = 16 }, less, .init(widget.*, onLess));
            _ = try panel.addButton(.{ .x = x + 59, .y = y + 4, .w = 16, .h = 16 }, more, .init(widget.*, onMore));
            _ = try panel.addLabel(.{ .x = x + 80, .y = y, .w = section_w - 99, .h = row_h }, .{ .text = text, .font = host.font, .wrap = true });
        }
    }

    fn onLess(field: *Widget, _: *Widget) void {
        showNumber(field, numberIn(field) -| 1) catch common.oom();
    }

    fn onMore(field: *Widget, _: *Widget) void {
        showNumber(field, numberIn(field) +| 1) catch common.oom();
    }

    fn showNumber(field: *Widget, number: c_int) error{OutOfMemory}!void {
        var buffer: [16]u8 = undefined;
        try field.setText(std.fmt.bufPrint(&buffer, "{d}", .{number}) catch unreachable);
    }

    /// Only decimal, unlike the numbers in the settings.
    fn numberIn(field: *Widget) c_int {
        const text = gpa.dupeSentinel(u8, field.text(), 0) catch common.oom();
        defer gpa.free(text);
        return c.atoi(text);
    }

    pub fn load(expert: *Expert) error{OutOfMemory}!void {
        for (expert.widgets, options) |widget, option| {
            const value = settings.string(option.setting);
            switch (option.kind) {
                .flag => |default| widget.setSelected(if (value != null) settings.boolean(option.setting) else default),
                .number => |default| try showNumber(widget, if (value != null) settings.integer(option.setting) else default),
                .pictures => widget.setSelected(!isNone(value)),
                .own => widget.setSelected(c.WMGetUDBoolForKey(c.WMGetStandardUserDefaults(), option.setting) != 0),
            }
        }
    }

    fn isNone(value: ?[:0]const u8) bool {
        return settings.eql(value orelse return false, "None");
    }

    pub fn store(expert: *Expert) void {
        for (expert.widgets, options) |widget, option| switch (option.kind) {
            .flag => settings.setBoolean(option.setting, widget.isSelected()),
            .number => settings.setInteger(option.setting, numberIn(widget)),
            // The user may have chosen pictures in the file
            .pictures => if (!widget.isSelected()) {
                settings.setString(option.setting, "None");
            } else if (isNone(settings.string(option.setting))) {
                c.RemoveObjectForKey(option.setting);
            },
            .own => c.WMSetUDBoolForKey(c.WMGetStandardUserDefaults(), @intFromBool(widget.isSelected()), option.setting),
        };
    }
};
