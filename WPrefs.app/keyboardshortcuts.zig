//! The keys for the actions of Window Maker.

const std = @import("std");
const capture = @import("capture.zig");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const render = @import("render");
const settings = @import("settings.zig");
const ui = @import("ui");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const N_ = common.N_;
const Widget = ui.Widget;

export fn InitKeyboardShortcuts(parent: ?*anyopaque) *c.Panel {
    return host_zig.Section(KeyboardShortcuts).add(parent);
}

const Action = struct {
    setting: [:0]const u8,
    title: [:0]const u8,

    /// Those that only differ at the end stay in the order of the table.
    fn isBefore(_: void, a: Action, b: Action) bool {
        return std.mem.order(u8, a.title[0..@min(a.title.len, 20)], b.title[0..@min(b.title.len, 20)]) == .lt;
    }
};

const actions = blk: {
    @setEvalBranchQuota(200_000);
    var sorted = unsorted;
    std.sort.insertion(Action, &sorted, {}, Action.isBefore);
    break :blk sorted;
};

const unsorted = [_]Action{
    .{ .setting = "RootMenuKey", .title = N_("Open applications menu") },
    .{ .setting = "WindowListKey", .title = N_("Open window list menu") },
    .{ .setting = "WindowMenuKey", .title = N_("Open window commands menu") },
    .{ .setting = "HideKey", .title = N_("Hide active application") },
    .{ .setting = "HideOthersKey", .title = N_("Hide other applications") },
    .{ .setting = "MiniaturizeKey", .title = N_("Miniaturize active window") },
    .{ .setting = "MinimizeAllKey", .title = N_("Miniaturize all windows") },
    .{ .setting = "CloseKey", .title = N_("Close active window") },
    .{ .setting = "MaximizeKey", .title = N_("Maximize active window") },
    .{ .setting = "VMaximizeKey", .title = N_("Maximize active window vertically") },
    .{ .setting = "HMaximizeKey", .title = N_("Maximize active window horizontally") },
    .{ .setting = "LHMaximizeKey", .title = N_("Maximize active window left half") },
    .{ .setting = "RHMaximizeKey", .title = N_("Maximize active window right half") },
    .{ .setting = "THMaximizeKey", .title = N_("Maximize active window top half") },
    .{ .setting = "BHMaximizeKey", .title = N_("Maximize active window bottom half") },
    .{ .setting = "TLCMaximizeKey", .title = N_("Maximize active window top left corner") },
    .{ .setting = "TRCMaximizeKey", .title = N_("Maximize active window top right corner") },
    .{ .setting = "BLCMaximizeKey", .title = N_("Maximize active window bottom left corner") },
    .{ .setting = "BRCMaximizeKey", .title = N_("Maximize active window bottom right corner") },
    .{ .setting = "MaximusKey", .title = N_("Tile active window") },
    .{ .setting = "CenterKey", .title = N_("Center active window") },
    .{ .setting = "KeepOnTopKey", .title = N_("Toggle window on top status") },
    .{ .setting = "KeepAtBottomKey", .title = N_("Toggle window at bottom status") },
    .{ .setting = "OmnipresentKey", .title = N_("Toggle window omnipresent status") },
    .{ .setting = "RaiseKey", .title = N_("Raise active window") },
    .{ .setting = "LowerKey", .title = N_("Lower active window") },
    .{ .setting = "RaiseLowerKey", .title = N_("Raise/Lower window under mouse pointer") },
    .{ .setting = "ShadeKey", .title = N_("Shade active window") },
    .{ .setting = "MoveResizeKey", .title = N_("Move/Resize active window") },
    .{ .setting = "SelectKey", .title = N_("Select active window") },
    .{ .setting = "FocusNextKey", .title = N_("Focus next window") },
    .{ .setting = "FocusPrevKey", .title = N_("Focus previous window") },
    .{ .setting = "FocusWindowLeftKey", .title = N_("Focus the window to the left") },
    .{ .setting = "FocusWindowRightKey", .title = N_("Focus the window to the right") },
    .{ .setting = "FocusWindowUpKey", .title = N_("Focus the window above") },
    .{ .setting = "FocusWindowDownKey", .title = N_("Focus the window below") },
    .{ .setting = "GroupNextKey", .title = N_("Focus next group window") },
    .{ .setting = "GroupPrevKey", .title = N_("Focus previous group window") },
    .{ .setting = "MarkSetKey", .title = N_("Mark window: set mark") },
    .{ .setting = "MarkUnsetKey", .title = N_("Mark window: unset mark") },
    .{ .setting = "MarkBringKey", .title = N_("Mark window: bring marked window here") },
    .{ .setting = "MarkJumpKey", .title = N_("Mark window: jump to marked window") },
    .{ .setting = "MarkSwapKey", .title = N_("Mark window: swap with marked window") },
    .{ .setting = "WorkspaceMapKey", .title = N_("Open workspace pager") },
    .{ .setting = "NextWorkspaceKey", .title = N_("Switch to next workspace") },
    .{ .setting = "PrevWorkspaceKey", .title = N_("Switch to previous workspace") },
    .{ .setting = "LastWorkspaceKey", .title = N_("Switch to last used workspace") },
    .{ .setting = "NextWorkspaceLayerKey", .title = N_("Switch to next ten workspaces") },
    .{ .setting = "PrevWorkspaceLayerKey", .title = N_("Switch to previous ten workspaces") },
    .{ .setting = "Workspace1Key", .title = N_("Switch to workspace 1") },
    .{ .setting = "Workspace2Key", .title = N_("Switch to workspace 2") },
    .{ .setting = "Workspace3Key", .title = N_("Switch to workspace 3") },
    .{ .setting = "Workspace4Key", .title = N_("Switch to workspace 4") },
    .{ .setting = "Workspace5Key", .title = N_("Switch to workspace 5") },
    .{ .setting = "Workspace6Key", .title = N_("Switch to workspace 6") },
    .{ .setting = "Workspace7Key", .title = N_("Switch to workspace 7") },
    .{ .setting = "Workspace8Key", .title = N_("Switch to workspace 8") },
    .{ .setting = "Workspace9Key", .title = N_("Switch to workspace 9") },
    .{ .setting = "Workspace10Key", .title = N_("Switch to workspace 10") },
    .{ .setting = "MoveToNextWorkspaceKey", .title = N_("Move window to next workspace") },
    .{ .setting = "MoveToPrevWorkspaceKey", .title = N_("Move window to previous workspace") },
    .{ .setting = "MoveToLastWorkspaceKey", .title = N_("Move window to last used workspace") },
    .{ .setting = "MoveToNextWorkspaceLayerKey", .title = N_("Move window to next ten workspaces") },
    .{ .setting = "MoveToPrevWorkspaceLayerKey", .title = N_("Move window to previous ten workspaces") },
    .{ .setting = "MoveToWorkspace1Key", .title = N_("Move window to workspace 1") },
    .{ .setting = "MoveToWorkspace2Key", .title = N_("Move window to workspace 2") },
    .{ .setting = "MoveToWorkspace3Key", .title = N_("Move window to workspace 3") },
    .{ .setting = "MoveToWorkspace4Key", .title = N_("Move window to workspace 4") },
    .{ .setting = "MoveToWorkspace5Key", .title = N_("Move window to workspace 5") },
    .{ .setting = "MoveToWorkspace6Key", .title = N_("Move window to workspace 6") },
    .{ .setting = "MoveToWorkspace7Key", .title = N_("Move window to workspace 7") },
    .{ .setting = "MoveToWorkspace8Key", .title = N_("Move window to workspace 8") },
    .{ .setting = "MoveToWorkspace9Key", .title = N_("Move window to workspace 9") },
    .{ .setting = "MoveToWorkspace10Key", .title = N_("Move window to workspace 10") },
    .{ .setting = "WindowShortcut1Key", .title = N_("Shortcut for window 1") },
    .{ .setting = "WindowShortcut2Key", .title = N_("Shortcut for window 2") },
    .{ .setting = "WindowShortcut3Key", .title = N_("Shortcut for window 3") },
    .{ .setting = "WindowShortcut4Key", .title = N_("Shortcut for window 4") },
    .{ .setting = "WindowShortcut5Key", .title = N_("Shortcut for window 5") },
    .{ .setting = "WindowShortcut6Key", .title = N_("Shortcut for window 6") },
    .{ .setting = "WindowShortcut7Key", .title = N_("Shortcut for window 7") },
    .{ .setting = "WindowShortcut8Key", .title = N_("Shortcut for window 8") },
    .{ .setting = "WindowShortcut9Key", .title = N_("Shortcut for window 9") },
    .{ .setting = "WindowShortcut10Key", .title = N_("Shortcut for window 10") },
    .{ .setting = "MoveTo12to6Head", .title = N_("Move to right/bottom/left/top head") },
    .{ .setting = "MoveTo6to12Head", .title = N_("Move to left/top/right/bottom head") },
    .{ .setting = "WindowRelaunchKey", .title = N_("Launch new instance of application") },
    .{ .setting = "ScreenSwitchKey", .title = N_("Switch to next screen/monitor") },
    .{ .setting = "RunKey", .title = N_("Run application") },
    .{ .setting = "ExitKey", .title = N_("Exit Window Maker") },
    .{ .setting = "DockRaiseLowerKey", .title = N_("Raise/Lower Dock") },
    .{ .setting = "ClipRaiseLowerKey", .title = N_("Raise/Lower Clip") },
    .{ .setting = "ScreenCaptureKey", .title = N_("Capture the entire screen") },
    .{ .setting = "WindowCaptureKey", .title = N_("Capture a window") },
    .{ .setting = "PartialCaptureKey", .title = N_("Capture a portion of the screen") },
} ++ (if (@hasDecl(c, "XKB_MODELOCK")) [_]Action{
    .{ .setting = "ToggleKbdModeKey", .title = N_("Toggle keyboard language") },
} else [_]Action{});

const KeyboardShortcuts = struct {
    host: *host_zig.Host,
    list: *Widget,
    field: *Widget,
    capture: *Widget,
    instructions: *Widget,
    /// Of each action.
    shortcuts: [actions.len]?[]const u8,
    capturing: c.Bool,

    pub const title = N_("Keyboard Shortcut Preferences");
    pub const description = N_("Change the keyboard shortcuts for actions such\nas changing workspaces and opening menus.");
    pub const icon = "keyshortcuts";

    pub fn create(keys: *KeyboardShortcuts, host: *host_zig.Host) error{OutOfMemory}!void {
        const panel = &host.panel;
        const font = host.font;
        try host.addTitle(.{ .x = 9, .y = 9, .w = 314, .h = 20 }, N_("Actions"));
        var list: ui.List = .init(font);
        list.painter = .{ .context = keys, .call = paintRow };
        for (actions) |action| try list.append(tr(action.title));
        keys.* = .{
            .host = host,
            .list = undefined,
            .field = undefined,
            .capture = undefined,
            .instructions = undefined,
            .shortcuts = @splat(null),
            .capturing = 0,
        };
        keys.list = try panel.addList(.{ .x = 9, .y = 31, .w = 314, .h = 191 }, list, .init(keys, onRow));

        const frame = try host.addFrame(.{ .x = 333, .y = 8, .w = 178, .h = 214 }, N_("Shortcut"));
        keys.field = try panel.addField(frame.at(9, 65, 160, 20), font, "", true);
        keys.field.action = .init(keys, onTyped);
        _ = try panel.addButton(frame.at(9, 95, 75, 24), .{ .text = tr("Clear"), .font = font }, .init(keys, onClear));
        keys.capture = try panel.addButton(frame.at(94, 95, 75, 24), .{ .text = tr("Capture"), .font = font }, .init(keys, onCapture));
        keys.instructions = try panel.addLabel(frame.at(9, 140, 160, 55), .{
            .text = tr("Click on Capture to interactively define the shortcut key."),
            .font = font,
            .alignment = .center,
            .wrap = true,
        });
    }

    pub fn load(keys: *KeyboardShortcuts) error{OutOfMemory}!void {
        for (actions, 0..) |action, row| {
            const shortcut = trimmed(settings.string(action.setting) orelse continue);
            if (!settings.eql(shortcut, "None")) try keys.set(row, shortcut);
        }
        keys.list.paint();
    }

    pub fn store(keys: *KeyboardShortcuts) void {
        for (actions, keys.shortcuts) |action, shortcut| {
            const text = trimmed(shortcut orelse "");
            const own = gpa.dupeSentinel(u8, if (text.len > 0) text else "None", 0) catch common.oom();
            defer gpa.free(own);
            settings.setString(action.setting, own);
        }
    }

    fn trimmed(text: []const u8) []const u8 {
        return std.mem.trim(u8, text, &std.ascii.whitespace);
    }

    /// Without a text there is none.
    fn set(keys: *KeyboardShortcuts, row: usize, text: []const u8) error{OutOfMemory}!void {
        const new = if (text.len > 0) try gpa.dupe(u8, text) else null;
        if (keys.shortcuts[row]) |old| gpa.free(old);
        keys.shortcuts[row] = new;
        keys.list.paint();
    }

    fn paintRow(context: *anyopaque, canvas: render.Canvas, place: render.Rect, row: usize, text: []const u8) void {
        const keys: *KeyboardShortcuts = @ptrCast(@alignCast(context));
        const mark = ui.check_mark;
        if (keys.shortcuts[row] != null) {
            mark.draw(canvas, place.x + @divTrunc(20 - mark.width(), 2), place.y + @divTrunc(place.h - mark.height(), 2));
        }
        canvas.text(keys.host.fontOfSize(12), place.x + 20, place.y, text, ui.colors.black);
    }

    fn selected(keys: *const KeyboardShortcuts) ?usize {
        return keys.list.kind.list.selected;
    }

    fn onRow(keys: *KeyboardShortcuts, _: *Widget) void {
        const row = keys.selected() orelse return;
        keys.field.setText(keys.shortcuts[row] orelse "") catch common.oom();
    }

    fn onTyped(keys: *KeyboardShortcuts, field: *Widget) void {
        keys.set(keys.selected() orelse return, field.text()) catch common.oom();
    }

    /// Also ends a capture.
    fn onClear(keys: *KeyboardShortcuts, _: *Widget) void {
        keys.capturing = 0;
        keys.field.setText("") catch common.oom();
        if (keys.selected()) |row| keys.set(row, "") catch common.oom();
    }

    /// While it captures, the button is there to cancel that. This function is called again then.
    fn onCapture(keys: *KeyboardShortcuts, button: *Widget) void {
        const display = keys.host.display;
        if (keys.capturing == 0) {
            keys.capturing = 1;
            button.setLabel(tr("Cancel"));
            keys.instructions.setLabel(tr("Press the desired shortcut key(s) or click Cancel to stop capturing."));
            keys.host.update();
            _ = c.XGrabKeyboard(display, c.WMWidgetXID(keys.host.box), c.True, c.GrabModeAsync, c.GrabModeAsync, c.CurrentTime);
            if (capture.capture_shortcut(display, &keys.capturing, c.True)) |text| {
                defer c.wfree(text);
                keys.use(std.mem.span(text)) catch common.oom();
            }
        }
        keys.capturing = 0;
        button.setLabel(tr("Capture"));
        keys.instructions.setLabel(tr("Click on Capture to interactively define the shortcut key(s)."));
        _ = c.XUngrabKeyboard(display, c.CurrentTime);
    }

    fn use(keys: *KeyboardShortcuts, shortcut: [:0]const u8) error{OutOfMemory}!void {
        const user = for (keys.shortcuts, 0..) |other, row| {
            if (std.mem.eql(u8, trimmed(other orelse continue), shortcut)) break row;
        } else null;
        if (user != null and user != keys.selected()) return keys.refuse(actions[user.?].title);
        try keys.field.setText(shortcut);
        if (keys.selected()) |row| try keys.set(row, shortcut);
    }

    fn refuse(keys: *KeyboardShortcuts, user: [:0]const u8) error{OutOfMemory}!void {
        const message = try std.mem.concatWithSentinel(gpa, u8, &.{ tr("Key shortcut already in use by the "), tr(user) }, 0);
        defer gpa.free(message);
        keys.host.update();
        _ = c.WMRunAlertPanel(keys.host.screen, c.GetWindow(), tr("Error"), message, tr("OK"), null, null);
        keys.host.panel.releaseMouse();
    }
};
