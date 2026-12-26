//! Whether there are a dock, a clip and drawers, and how fast the clip opens and closes.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const settings = @import("settings.zig");
const ui = @import("ui");
const c = common.c;
const tr = common.tr;
const N_ = common.N_;
const Widget = ui.Widget;

export fn InitDocks(parent: ?*anyopaque) *c.Panel {
    return host_zig.Section(Docks).add(parent);
}

const Docks = struct {
    rows: [delays.len]Row,
    /// In the order of `docks`.
    toggles: [docks.len]*Widget,

    pub const title = N_("Dock Preferences");
    pub const description = N_("Dock and clip features.\nEnable/disable the Dock and Clip, and tune some delays.");
    pub const icon = "dockclipdrawersection";

    const frames = [_][:0]const u8{ N_("Clip autocollapsing delays"), N_("Clip autoraising delays") };

    /// The settings and what they are called here, two for each frame.
    const delays = [_][2][:0]const u8{
        .{ "ClipAutoexpandDelay", N_("Before auto-expansion") },
        .{ "ClipAutocollapseDelay", N_("Before auto-collapsing") },
        .{ "ClipAutoraiseDelay", N_("Before auto-raising") },
        .{ "ClipAutolowerDelay", N_("Before auto-lowering") },
    };

    /// In milliseconds, one for each picture.
    const presets = [_][]const u8{ "0", "100", "250", "600", "1000" };

    const Row = struct {
        buttons: [presets.len]*Widget,
        field: *Widget,

        /// The button is the one with exactly this text, if there is one.
        fn selectButton(row: Row) void {
            for (row.buttons, presets) |button, preset| button.setSelected(std.mem.eql(u8, preset, row.field.text()));
        }
    };

    const Dock = struct { setting: [:0]const u8, picture: [:0]const u8, hint: [:0]const u8 };
    const docks = [_]Dock{
        .{ .setting = "DisableDock", .picture = "dock", .hint = N_("Disable/enable the application Dock (the\nvertical icon bar in the side of the screen).") },
        .{ .setting = "DisableClip", .picture = "clip", .hint = N_("Disable/enable the Clip (that thing with\na paper clip icon).") },
        .{ .setting = "DisableDrawers", .picture = "drawer", .hint = N_("Disable/enable Drawers (a dock that stores\napplication icons horizontally). The dock is required.") },
    };

    pub fn create(contents: *Docks, host: *host_zig.Host) error{OutOfMemory}!void {
        var group: host_zig.Group = undefined;
        for (&contents.rows, delays, 0..) |*row, delay, i| {
            const y: i32 = @intCast(25 + 40 * (i % 2));
            if (i % 2 == 0) group = try host.addFrame(.{ .x = 11, .y = @intCast(10 + 110 * (i / 2)), .w = 372, .h = 100 }, frames[i / 2]);
            _ = try host.panel.addLabel(group.at(8, y + 2, 152, 20), .{ .text = tr(delay[1]), .font = host.font });
            for (&row.buttons, 0..) |*button, j| {
                const x: i32 = @intCast(160 + 26 * j);
                button.* = try group.addPicture(group.at(x, y, 25, 25), i, host.loadChoice("timer", j), .init(contents, onPreset));
            }
            row.field = try host.panel.addField(group.at(293, y + 2, 41, 20), host.font, "", true);
            row.field.action = .init(contents, onTyped);
            _ = try host.panel.addLabel(group.at(337, y + 5, 26, 16), .{ .text = tr("ms"), .font = host.fontOfSize(10), .color = ui.colors.dark_gray });
        }

        const group_of_docks = try host.addFrame(.{ .x = 394, .y = 10, .w = 115, .h = 210 }, N_("Dock/Clip/Drawer"));
        for (&contents.toggles, docks, 0..) |*toggle, dock, i| {
            const y: i32 = @intCast(20 + 62 * i);
            toggle.* = try group_of_docks.addToggle(group_of_docks.at(30, y, 56, 56), try host.loadToggle(dock.picture), "");
            toggle.*.hint = tr(dock.hint);
            toggle.*.action = .init(contents, onToggle);
        }
    }

    pub fn load(contents: *Docks) error{OutOfMemory}!void {
        for (contents.rows, delays) |row, delay| {
            try row.field.setText(settings.string(delay[0]) orelse "");
            row.selectButton();
        }
        for (contents.toggles, docks) |toggle, dock| toggle.setSelected(!settings.boolean(dock.setting));
    }

    fn onPreset(contents: *Docks, pushed: *Widget) void {
        for (contents.rows) |row| for (row.buttons, presets) |button, preset| {
            if (button == pushed) row.field.setText(preset) catch common.oom();
        };
    }

    fn onTyped(contents: *Docks, field: *Widget) void {
        for (contents.rows) |row| if (row.field == field) row.selectButton();
    }

    /// There are no drawers without the dock.
    fn onToggle(contents: *Docks, pushed: *Widget) void {
        const dock = contents.toggles[0];
        const drawers = contents.toggles[2];
        if (pushed == dock and !dock.isSelected()) drawers.setSelected(false);
        if (pushed == drawers and drawers.isSelected()) dock.setSelected(true);
    }

    pub fn store(contents: *Docks) void {
        for (contents.rows, delays) |row, delay| {
            const text = common.gpa.dupeSentinel(u8, row.field.text(), 0) catch common.oom();
            defer common.gpa.free(text);
            settings.setString(delay[0], text);
        }
        for (contents.toggles, docks) |toggle, dock| settings.setBoolean(dock.setting, !toggle.isSelected());
    }
};
