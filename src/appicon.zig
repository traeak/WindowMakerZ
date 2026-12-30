//! The icons of applications: when they appear, what the mouse and their menu do, and
//! moving them in and out of the dock, the clip and the drawers.

const std = @import("std");
const common = @import("common.zig");
const dialogs = @import("dialogs.zig");
const dragdrop = @import("x11/dragdrop.zig");
const explosion = @import("x11/explosion.zig");
const iconchooser = @import("iconchooser.zig");
const input = @import("x11/input.zig");
const main = @import("main.zig");
const objects = @import("x11/objects.zig");
const placement = @import("placement.zig");
const timers = @import("timers.zig");
const plist = @import("plist.zig");
const slide = @import("slide.zig");
const stacking = @import("stacking.zig");
const superfluous = @import("superfluous.zig");
const x11_client = @import("x11/client.zig");
const clicks = @import("clicks.zig");
const hide = @import("hide.zig");
const arrange = @import("arrange.zig");
const cores = @import("x11/window.zig");
const cursors = @import("x11/cursors.zig");
const dock_zig = @import("dock.zig");
const docklaunch = @import("docklaunch.zig");
const dockslots = @import("dockslots.zig");
const drawers = @import("drawers.zig");
const events = @import("x11/events.zig");
const global = @import("global.zig");
const iconpaint = @import("iconpaint.zig");
const icons = @import("icon.zig");
const menupaint = @import("menupaint.zig");
const menus = @import("menu.zig");
const preferences = @import("preferences.zig");
const wdefaults = @import("wdefaults.zig");
const workspaces = @import("workspace.zig");
const xinerama = @import("xinerama.zig");
const applications = @import("application.zig");
const docksettings = @import("docksettings.zig");
const screens = @import("screen.zig");
const windows = @import("window.zig");
const proplist = @import("base").proplist;
const PropList = proplist.PropList;
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const tr = common.tr;
const hasAttribute = common.hasAttribute;

const Application = applications.Application;
const Dock = dock_zig.Dock;
const Screen = screens.Screen;
const Window = windows.Window;

const has_drops = @hasDecl(c, "USE_DOCK_XDND");

/// The icon of a program.
pub const AppIcon = extern struct {
    xindex: c_short,
    yindex: c_short,
    next: [*c]AppIcon,
    prev: [*c]AppIcon,
    icon: [*c]icons.Icon,
    /// On the screen.
    x_pos: c_int,
    y_pos: c_int,
    /// Starts the program.
    command: [*c]u8,
    /// If something is dropped on the icon.
    dnd_command: [*c]u8,
    /// If something is pasted.
    paste_command: [*c]u8,
    wm_class: [*c]u8,
    wm_instance: [*c]u8,
    /// See retain() in common.zig.
    references: c_int,
    /// Until it looks normal again.
    launch_timer: timers.Timer,
    /// Of a program that the dock has started.
    pid: c.pid_t,
    main_window: c.Window,
    /// Null if it is not docked.
    dock: [*c]dock_zig.Dock,
    /// With its settings, if it is open.
    panel: ?*docksettings.DockSettings,
    docked: bool,
    /// On all workspaces, if it is in the clip.
    omnipresent: bool,
    /// The clip has taken it by itself.
    attracted: bool,
    launching: bool,
    running: bool,
    /// A second instance is starting.
    relaunching: bool,
    forced_dock: bool,
    /// Together with the window manager.
    auto_launch: bool,
    remote_start: bool,
    updated: bool,
    /// The settings are open.
    editing: bool,
    /// It starts because something was dropped on it.
    drop_launch: bool,
    /// It starts because something was pasted.
    paste_launch: bool,
    destroyed: bool,
    /// The dock should not rely on the hints of the program.
    buggy_app: bool,
    /// It must not be destroyed.
    lock: bool,
};

/// A list of them.
pub const Chain = extern struct {
    aicon: [*c]AppIcon,
    next: [*c]Chain,
};

// Their life

pub fn wAppIconCreateForDock(
    screen: *Screen,
    command: ?[*:0]const u8,
    instance: ?[*:0]const u8,
    class: ?[*:0]const u8,
    tile: c_int,
) *AppIcon {
    const icon = create(instance, class);
    addToList(screen, icon);
    if (command) |text| icon.command = common.copyText(text);

    const is_clip = preferences.flags.clip_merged_in_dock and class != null and std.mem.orderZ(u8, class.?, "WMDock") == .eq;
    attach(icon, icons.icon_create_for_dock(screen, command, instance, class, if (is_clip) icons.tiles.clip else tile));
    return icon;
}

fn createForWindow(leader: *Window) *AppIcon {
    const icon = create(leader.wm_instance, leader.wm_class);
    attach(icon, icons.icon_create_for_wwindow(leader));
    icon.icon.*.show_title = false;
    return icon;
}

fn create(instance: ?[*:0]const u8, class: ?[*:0]const u8) *AppIcon {
    const icon = gpa.create(AppIcon) catch common.oom();
    icon.* = std.mem.zeroInit(AppIcon, .{ .xindex = -1, .yindex = -1 });
    common.retain(icon);
    if (class) |name| icon.wm_class = common.copyText(name);
    if (instance) |name| icon.wm_instance = common.copyText(name);
    return icon;
}

/// The dock changes some of it.
fn attach(icon: *AppIcon, image: *icons.Icon) void {
    icon.icon = image;
    const core: *cores.Core = image.core;
    if (has_drops) dragdrop.wAllowDrops(core.window);
    core.descriptor.handle_mousedown = appIconMouseDown;
    core.descriptor.handle_expose = exposed;
    core.descriptor.parent_type = .app_icon;
    core.descriptor.parent = icon;
    stacking.AddToStackList(core);
}

/// Who called common.retain() can still read it after that.
pub fn wAppIconDestroy(icon: *AppIcon) void {
    const screen = screenOf(icon);
    // It may still wait to be painted after a launch
    timers.stop(&icon.launch_timer);
    stacking.RemoveFromStackList(icon.icon.*.core);
    icons.wIconDestroy(icon.icon);
    common.free(icon.command);
    if (has_drops) common.free(icon.dnd_command);
    common.free(icon.paste_command);
    common.free(icon.wm_instance);
    common.free(icon.wm_class);
    removeFromList(screen, icon);
    icon.destroyed = true;
    common.release(icon);
}

fn screenOf(icon: *const AppIcon) *Screen {
    return icon.icon.*.core.*.screen_ptr;
}

fn addToList(screen: *Screen, icon: *AppIcon) void {
    icon.prev = null;
    icon.next = screen.app_icon_list;
    if (icon.next != null) icon.next.*.prev = icon;
    screen.app_icon_list = icon;
}

/// It does not have to be there.
fn removeFromList(screen: *Screen, icon: *AppIcon) void {
    if (screen.app_icon_list == @as([*c]AppIcon, icon)) {
        screen.app_icon_list = icon.next;
        if (icon.next != null) icon.next.*.prev = null;
    } else {
        if (icon.next != null) icon.next.*.prev = icon.prev;
        if (icon.prev != null) icon.prev.*.next = icon.next;
    }
    icon.prev = null;
    icon.next = null;
}

fn isInList(screen: *const Screen, icon: *AppIcon) bool {
    return icon.next != null or icon.prev != null or screen.app_icon_list == @as([*c]AppIcon, icon);
}

pub fn wAppIconMove(icon: *AppIcon, x: c_int, y: c_int) void {
    cores.wCoreMove(icon.icon.*.core, x, y);
    icon.x_pos = x;
    icon.y_pos = y;
}

// Those of the applications

/// An application has its first window.
pub fn create_appicon_for_application(application: *Application, window: *Window) void {
    // Not only for a dialog
    if (window.transient_for != c.None and window.transient_for != window.screen_ptr.*.root_win) return;

    const icon = takeFromDock(application, window) orelse new: {
        const icon = createForWindow(application.main_window_desc);
        application.app_icon = icon;
        icons.wIconUpdate(icon.icon);
        if (!hasAttribute(application.main_window_desc, "no_appicon")) paint_app_icon(application);
        break :new icon;
    };
    // Now everything about the application is known. The dock needs its icon when it starts the
    // next time
    if (icon.docked and !hasAttribute(application.main_window_desc, "no_appicon")) save_appicon(icon);
}

fn takeFromDock(application: *Application, window: *Window) ?*AppIcon {
    application.app_icon = null;
    const icon = findInDocks(window.screen_ptr, application.main_window) orelse return null;
    application.app_icon = icon;

    const leader: *Window = application.main_window_desc;
    if (hasAttribute(leader, "no_appicon")) return icon;
    icon.running = true;
    icon.icon.*.owner = leader;
    if (!hasAttribute(window, "always_user_icon")) {
        const hints: ?*const c.XWMHints = leader.wm_hints;
        if (hints != null and hints.?.flags & c.IconWindowHint != 0) icon.icon.*.icon_win = hints.?.icon_window;
        icons.wIconUpdate(icon.icon);
    }
    return icon;
}

/// The one that was used last is first.
fn findInDocks(screen: *Screen, main_window: c.Window) ?*AppIcon {
    if (findInDock(screen.last_dock, main_window)) |icon| return icon;
    if (findInDock(screen.dock, main_window)) |icon| return icon;
    for (0..@intCast(screen.workspace_count)) |i| {
        if (findInDock(screen.workspaces[i].*.clip, main_window)) |icon| return icon;
    }
    var next = screen.drawers;
    while (next != null) : (next = next.*.next) {
        if (findInDock(next.*.adrawer, main_window)) |icon| return icon;
    }
    return null;
}

fn findInDock(maybe: ?*Dock, main_window: c.Window) ?*AppIcon {
    const dock = maybe orelse return null;
    if (docklaunch.wDockFindIconForWindow(dock, main_window)) |icon| return icon;
    docklaunch.wDockTrackWindowLaunch(dock, main_window);
    return docklaunch.wDockFindIconForWindow(dock, main_window);
}

/// Shows it, if it is not in the dock.
pub fn paint_app_icon(maybe: ?*Application) void {
    const application = maybe orelse return;
    const icon: *AppIcon = application.app_icon orelse return;
    const leader: *Window = application.main_window_desc orelse return;
    const screen: *Screen = leader.screen_ptr;
    icon.main_window = application.main_window;
    if (icon.docked) return;

    const is_new = !isInList(screen, icon);
    const attracting: ?*Dock = if (screen.attracting_drawer != null) screen.attracting_drawer else currentClip(screen);
    var x: c_int = 0;
    var y: c_int = 0;
    if (attracting != null and attracting.?.attract_icons and dockslots.wDockFindFreeSlot(attracting.?, &x, &y) != 0) {
        icon.attracted = true;
        icon.icon.*.shadowed = true;
        _ = dock_zig.wDockAttachIcon(attracting.?, icon, x, y);
    } else if (is_new) {
        placement.PlaceIcon(screen, &x, &y, xinerama.wGetHeadForWindow(leader));
        wAppIconMove(icon, x, y);
        stacking.wLowerFrame(icon.icon.*.core);
    }
    if (is_new and !hasAttribute(leader, "no_appicon")) addToList(screen, icon);

    if (attracting == null or !icon.attracted or !attracting.?.collapsed) cores.wCoreMap(icon.icon.*.core);
    if (preferences.auto_arrange_icons != 0 and !icon.attracted) arrange.wArrangeIcons(screen, c.True);
}

fn currentClip(screen: *const Screen) ?*Dock {
    return screen.workspaces[@intCast(screen.current_workspace)].*.clip;
}

/// Hides it, if it is not in the dock.
pub fn unpaint_app_icon(maybe: ?*Application) void {
    const application = maybe orelse return;
    const icon: *AppIcon = application.app_icon orelse return;
    if (icon.docked) return;
    const screen: *Screen = application.main_window_desc.*.screen_ptr;
    const clip = currentClip(screen);
    if (clip == null or !icon.attracted or !clip.?.collapsed) cores.wCoreUnmap(icon.icon.*.core);

    // Or there would be a hole when the icons are arranged
    removeFromList(screen, icon);
    if (preferences.auto_arrange_icons != 0 and !icon.attracted) arrange.wArrangeIcons(screen, c.True);
}

/// The application is gone. In the dock the icon stays.
pub fn removeAppIconFor(application: *Application) void {
    const icon: *AppIcon = application.app_icon orelse return;
    if (preferences.highlight_active_app != 0) icons.wIconSetHighlited(icon.icon, c.False);
    if (icon.docked and !icon.attracted) {
        icon.running = false;
        icon.main_window = c.None;
        icon.pid = 0;
        const image: *icons.Icon = icon.icon;
        image.shadowed = false;
        image.owner = null;
        image.icon_win = c.None;
        icons.set_icon_image_from_database(image, icon.wm_instance, icon.wm_class, icon.command);
        icons.wIconUpdate(image);
    } else if (icon.docked) {
        icon.running = false;
        if (icon.dock.*.type == dock_zig.kinds.drawer) drawers.wDrawerFillTheGap(icon.dock, icon, c.True);
        dock_zig.wDockDetach(icon.dock, icon);
    } else wAppIconDestroy(icon);
    application.app_icon = null;
    if (preferences.auto_arrange_icons != 0) arrange.wArrangeIcons(application.main_window_desc.*.screen_ptr, c.True);
}

// Their images

/// Saves the image that the application supplies, for the time when it does not run.
pub fn save_appicon(maybe: ?*AppIcon) void {
    const icon = maybe orelse return;
    if (!icon.docked or icon.attracted) return;
    const file: [*:0]u8 = icons.wIconStore(icon.icon) orelse return;
    defer common.free(file);
    useImage(file, icon.wm_instance, icon.wm_class);
}

/// The one of a directory that is an application, as in WPrefs.app/WPrefs.png.
pub fn wApplicationExtractDirPackIcon(path: [*:0]const u8, instance: ?[*:0]const u8, class: ?[*:0]const u8) void {
    const command = std.mem.span(path);
    if (std.mem.find(u8, command, ".app") == null) return;
    for ([_][]const u8{ "png", "xpm" }) |ending| {
        const file = std.fmt.allocPrintSentinel(gpa, "{s}.{s}", .{ command, ending }, 0) catch common.oom();
        defer gpa.free(file);
        if (std.c.access(file, std.c.R_OK) == 0) return useImage(file, instance, class);
    }
}

/// Unless the user has chosen one.
fn useImage(file: [*:0]const u8, instance: ?[*:0]const u8, class: ?[*:0]const u8) void {
    proplist.case_sensitive = true;
    defer proplist.case_sensitive = false;
    const name = icons.get_name_for_instance_class(instance, class).?;
    defer common.free(name);
    const program = std.mem.span(name);

    const all = plist.of(global.domain.window_attr.*.dictionary).?;
    const attributes = all.get(program) orelse new: {
        const attributes: *PropList = .create(.{ .dictionary = .empty });
        defer attributes.release();
        all.set(program, attributes);
        break :new attributes;
    };
    if (attributes.get("Icon") != null) return;
    const value: *PropList = .createString(std.mem.span(file));
    defer value.release();
    attributes.set("Icon", value);
    if (!preferences.flags.noupdates) plist.save(global.domain.window_attr);
}

// The menu

fn openMenu(application: *Application, x: c_int, y: c_int) *menus.Menu {
    const screen: *Screen = application.main_window_desc.*.screen_ptr;
    if (screen.icon_menu == null) {
        screen.icon_menu = createMenu(screen);
        // From now on it is one of two that nobody frees
        common.free(screen.icon_menu.*.entries[1].*.text);
    }
    const menu: *menus.Menu = screen.icon_menu;
    menu.entries[1].*.text = @constCast(if (application.flags.hidden) tr("Unhide") else tr("Hide"));
    menu.flags.realized = false;
    menupaint.wMenuRealize(menu);
    for (menu.entries[0..@intCast(menu.entry_no)]) |entry| entry.*.clientdata = application;

    const width = menu.frame.*.core.*.width;
    menus.wMenuMapAt(menu, @max(0, @min(x - @divTrunc(width, 2), screen.scr_width - width)), y, c.False);
    return menu;
}

fn createMenu(screen: *Screen) *menus.Menu {
    const menu: *menus.Menu = menus.wMenuCreate(screen, null, c.False);
    _ = menus.wMenuInsertCallback(menu, -1, tr("Unhide Here"), unhideHere, null);
    _ = menus.wMenuInsertCallback(menu, -1, tr("Hide"), hideOrUnhide, null);
    _ = menus.wMenuInsertCallback(menu, -1, tr("Launch"), launch, null);
    _ = menus.wMenuInsertCallback(menu, -1, tr("Set Icon..."), chooseImage, null);
    _ = menus.wMenuInsertCallback(menu, -1, tr("Kill"), kill, null);
    return menu;
}

fn applicationOf(entry: [*c]menus.Entry) *Application {
    return @ptrCast(@alignCast(entry.*.clientdata));
}

fn unhideHere(_: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    hide.wUnhideApplication(applicationOf(entry), c.False, c.True);
}

fn hideOrUnhide(menu: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    const application = applicationOf(entry);
    if (application.flags.hidden) {
        const leader = application.main_window;
        workspaces.wWorkspaceChange(menu.*.menu.*.screen_ptr, application.last_workspace);
        // It may have quit meanwhile
        hide.wUnhideApplication(objects.wApplicationOf(leader), c.False, c.False);
    } else hide.wHideApplication(application);
}

fn launch(_: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    launchAgain(applicationOf(entry));
}

/// Not each window knows the command.
fn launchAgain(application: *Application) void {
    var next: ?*Window = application.main_window_desc.*.screen_ptr.*.focused_window;
    while (next) |window| : (next = window.prev) if (window.prev == null) break;
    while (next) |window| {
        next = window.next;
        if (window.main_window == application.main_window and main.RelaunchWindow(window) != 0) return;
    }
}

fn chooseImage(_: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    const icon: *AppIcon = applicationOf(entry).app_icon.?;
    if (icon.editing) return;
    icon.editing = true;
    const screen = screenOf(icon);
    // The application may end while we ask
    common.retain(icon);
    defer common.release(icon);
    defer icon.editing = false;

    var file: [*c]u8 = null;
    if (iconchooser.wIconChooserDialog(screen, &file, icon.wm_instance, icon.wm_class) == 0) return;
    defer common.free(file);
    if (icon.destroyed) return;
    if (icons.wIconChangeImageFile(icon.icon, file) == 0) {
        _ = dialogs.wMessageDialog(screen, tr("Error"), tr("Could not open specified icon file"), tr("OK"), null, null);
    } else {
        wdefaults.wDefaultChangeIcon(icon.wm_instance, icon.wm_class, file);
        iconpaint.wIconPaint(icon.icon);
    }
}

fn kill(menu: [*c]menus.Menu, entry: [*c]menus.Entry) callconv(.c) void {
    const state = &global.program.state;
    if (state.* != .normal) return;
    state.* = .modal;
    defer state.* = .normal;

    const application = applicationOf(entry);
    const question = std.fmt.allocPrintSentinel(gpa, "{s}{s}", .{
        shortName(application.app_icon.*.wm_instance),
        tr(" will be forcibly closed.\nAny unsaved changes will be lost.\nPlease confirm."),
    }, 0) catch common.oom();
    defer gpa.free(question);

    // The application may end while we ask
    const leader: *Window = application.main_window_desc;
    const group = leader.fake_group;
    common.retain(leader);
    defer common.release(leader);
    if (preferences.dont_confirm_kill == 0 and
        dialogs.wMessageDialog(menu.*.frame.*.screen_ptr, tr("Kill Application"), question, tr("Yes"), tr("No"), null) != dialogs.Answer.default) return;

    if (group != null) {
        var next: ?*Window = leader.screen_ptr.*.focused_window;
        while (next) |window| {
            next = window.prev;
            if (window.fake_group == group) x11_client.wClientKill(window);
        }
    } else if (!leader.flags.destroyed) x11_client.wClientKill(leader);
}

/// Some programs have a path as their instance.
pub fn shortName(instance: ?[*:0]const u8) []const u8 {
    const path = std.mem.span(instance orelse return ".");
    const name = std.fs.path.basename(path);
    if (name.len > 0) return name;
    return if (path.len > 0) "/" else ".";
}

// The mouse

fn iconOf(descriptor: [*c]objects.Object) *AppIcon {
    return @ptrCast(@alignCast(descriptor.*.parent));
}

fn exposed(descriptor: [*c]objects.Object, event: [*c]events.Event) callconv(.c) void {
    if (event.*.count == 0) iconpaint.wIconPaint(iconOf(descriptor).icon);
}

fn has(event: *const events.Event, modifiers: c_uint) bool {
    return event.state & modifiers != 0;
}

/// Not for those in a dock.
pub fn appIconMouseDown(descriptor: [*c]objects.Object, pressed: [*c]events.Event) callconv(.c) void {
    const event: *events.Event = pressed;
    const icon = iconOf(descriptor);
    const screen = screenOf(icon);
    if (icon.editing or global.program.state == .modal) return;

    if (clicks.IsDoubleClick(screen, event) != 0) {
        // The first click was enough for the other buttons
        if (event.button == c.Button1) unhide(icon, event);
        return;
    }
    switch (event.button) {
        c.Button2 => if (objects.wApplicationOf(icon.icon.*.owner.*.main_window)) |application| launchAgain(application),
        c.Button3 => {
            const application: *Application = objects.wApplicationOf(icon.icon.*.owner.*.main_window) orelse return;
            if (event.send_event != 0 and input.wGrabPointer(icon.icon.*.core.*.window, c.True, input.drag_events, cursors.shapes.normal) == 0)
                return common.warning(@src(), "pointer grab failed for appicon menu", .{});
            const menu = openMenu(application, event.x_root, event.y_root);
            // The button can stay pressed to choose an entry
            event.send_event = c.True;
            menu.menu.*.descriptor.handle_mousedown.?(&menu.menu.*.descriptor, event);
        },
        else => {
            const moved = wHandleAppIconMove(icon, event) != 0;
            if (preferences.single_click != 0 and !moved and icon.dock != null) unhide(icon, event);
        },
    }
}

fn unhide(icon: *AppIcon, event: *const events.Event) void {
    const screen = screenOf(icon);
    const owner: *Window = icon.icon.*.owner;
    const leader = owner.main_window;
    const application: *Application = objects.wApplicationOf(leader).?;
    if (has(event, c.ControlMask)) return launchAgain(application);

    const is_here = has(event, c.ShiftMask);
    if (!is_here and application.last_workspace != screen.current_workspace)
        workspaces.wWorkspaceChange(screen, application.last_workspace);
    // It may have quit meanwhile
    if (objects.wApplicationOf(leader) == null) return;
    hide.wUnhideApplication(objects.wApplicationOf(leader), @intFromBool(event.button == c.Button2), @intFromBool(is_here));
    if (has(event, preferences.modifier_mask)) hide.wHideOtherApplications(owner);
}

/// Until the button is released. Returns whether the pointer moved at all, also if that was not
/// enough to move the icon. The icon may be gone after that if it moved.
pub fn wHandleAppIconMove(icon: *AppIcon, press: *events.Event) c.Bool {
    if (preferences.flags.noupdates and icon.dock != null) return c.False;

    const core: *cores.Core = icon.icon.*.core;
    if (!has(press, preferences.modifier_mask)) {
        stacking.wRaiseFrame(core);
    } else if (icon.dock == null) stacking.wLowerFrame(core); // Else the user wants to take it out of the dock
    if (input.wGrabPointer(core.window, c.True, input.drag_events, cursors.shapes.normal) == 0)
        common.warning(@src(), "Pointer grab failed in wHandleAppIconMove", .{});

    var move: Move = .init(icon);
    defer move.docks.deinit(gpa);
    move.showShadow();
    var moved = false;
    var dragged = false;
    while (true) {
        var event: events.Event = undefined;
        // If the pointer is fast, it enters other windows. That means nothing
        events.wWaitForEvent(c.PointerMotionMask | c.ButtonReleaseMask | c.ButtonPressMask |
            c.ButtonMotionMask | c.ExposureMask | c.EnterWindowMask, &event);
        switch (event.type) {
            c.Expose => events.wHandleEvent(&event),
            c.MotionNotify => {
                moved = true;
                if (!dragged) {
                    if (@abs(press.x - event.x) < c.MOVE_THRESHOLD and @abs(press.y - event.y) < c.MOVE_THRESHOLD) continue;
                    input.wChangeGrabCursor(cursors.shapes.move);
                    dragged = true;
                }
                move.to(event.x_root - press.x, event.y_root - press.y, has(&event, preferences.modifier_mask));
            },
            c.ButtonRelease => if (event.button == press.button) break,
            else => {},
        }
    }
    input.wUngrabPointer();
    move.finish();
    return @intFromBool(moved);
}

const Move = struct {
    icon: *AppIcon,
    screen: *Screen,
    /// Where the icon comes from, if it was in a dock.
    home: ?*Dock,
    /// Where it would go now. The shadow shows the place.
    dock: ?*Dock,
    /// The dock was collapsed before the icon came.
    was_collapsed: bool = false,
    /// Those that may want it, in this order.
    docks: std.ArrayList(*Dock) = .empty,
    superfluous: bool,
    omnipresent: bool,
    shows_all_clips: bool = false,

    old_x: c_int,
    old_y: c_int,
    x: c_int,
    y: c_int,
    shadow_x: c_int,
    shadow_y: c_int,
    /// In the dock.
    column: c_int,
    row: c_int,

    fn init(icon: *AppIcon) Move {
        const screen = screenOf(icon);
        const home: ?*Dock = icon.dock;
        var move: Move = .{
            .icon = icon,
            .screen = screen,
            .home = home,
            .dock = home,
            // They may change until the end
            .superfluous = preferences.superfluous != 0,
            .omnipresent = icon.omnipresent,
            .old_x = icon.x_pos,
            .old_y = icon.y_pos,
            .x = icon.x_pos,
            .y = icon.y_pos,
            .shadow_x = icon.x_pos,
            .shadow_y = icon.y_pos,
            .column = icon.xindex,
            .row = icon.yindex,
        };
        if (!isDockable(icon)) return move;
        if (home) |dock| move.add(dock);
        var next = screen.drawers;
        while (next != null) : (next = next.*.next) move.addOther(next.*.adrawer);
        if (!preferences.flags.nodock) move.addOther(screen.dock);
        if (!preferences.flags.noclip) move.addOther(currentClip(screen));
        return move;
    }

    fn isDockable(icon: *const AppIcon) bool {
        if (icon.dock != null) return true;
        const flags = &preferences.flags;
        if (flags.nodock and flags.noclip and flags.nodrawer) return false;
        const owner: *const Window = icon.icon.*.owner orelse return false;
        return owner.wm_class != null or owner.wm_instance != null;
    }

    fn add(move: *Move, dock: *Dock) void {
        move.docks.append(gpa, dock) catch common.oom();
    }

    fn addOther(move: *Move, maybe: ?*Dock) void {
        const dock = maybe orelse return;
        if (dock != move.home) move.add(dock);
    }

    fn showShadow(move: *Move) void {
        const shadow = move.screen.dock_shadow;
        const size: c_uint = @bitCast(preferences.icon_size);
        cores.wCorePlaceUnder(shadow, move.icon.icon.*.core);
        cores.wCoreMoveResize(shadow, move.icon.x_pos, move.icon.y_pos, size, size);
        if (move.superfluous) superfluous.wShowGhostIcon(move.icon.icon, shadow.*.window);
        if (move.home != null) cores.wCoreMap(shadow);
    }

    /// With the modifier it can leave its dock.
    fn to(move: *Move, x: c_int, y: c_int, with_modifier: bool) void {
        if (move.omnipresent and !move.shows_all_clips) {
            move.forOtherClips(dock_zig.wDockShowIcons);
            move.shows_all_clips = true;
        }
        move.x = x;
        move.y = y;
        wAppIconMove(move.icon, x, y);

        const next = move.dockHere(with_modifier);
        if (move.dock != null and move.dock != next) move.leave(move.dock.?);
        const shadow = move.screen.dock_shadow;
        if (next) |dock| {
            const was_shown = move.dock != null;
            if (move.dock != next) move.enter(dock);
            move.shadow_x = dock.x_pos +% move.column *% preferences.icon_size;
            move.shadow_y = dock.y_pos +% move.row *% preferences.icon_size;
            cores.wCoreMove(shadow, move.shadow_x, move.shadow_y);
            if (!was_shown) cores.wCoreMap(shadow);
        } else if (move.dock != null) cores.wCoreUnmap(shadow);
        move.dock = next;
    }

    fn dockHere(move: *Move, with_modifier: bool) ?*Dock {
        const icon = move.icon;
        if (with_modifier and !icon.launching and !icon.lock and move.home != null) return null;
        for (move.docks.items) |dock| {
            if (dockslots.wDockSnapIcon(dock, icon, move.x, move.y, &move.column, &move.row, @intFromBool(dock == move.home)) != 0) return dock;
        }
        // These do not leave the last one if no other wants them
        return if (move.home != null and (icon.launching or icon.lock or icon.running)) move.dock else null;
    }

    fn leave(move: *Move, dock: *Dock) void {
        if (dock.type == dock_zig.kinds.drawer) drawers.wDrawerFillTheGap(dock, move.icon, @intFromBool(dock == move.home));
        if (move.was_collapsed) collapse(dock);
        if (dock.auto_raise_lower) dock_zig.wDockLower(dock);
    }

    fn enter(move: *Move, dock: *Dock) void {
        move.was_collapsed = dock.collapsed;
        if (dock.collapsed) {
            dock.collapsed = false;
            dock_zig.wDockShowIcons(dock);
        }
        if (dock.auto_raise_lower) {
            dock_zig.wDockRaise(dock);
            // The icon stays above it
            stacking.wRaiseFrame(move.icon.icon.*.core);
        }
    }

    fn collapse(dock: *Dock) void {
        dock.collapsed = true;
        dock_zig.wDockHideIcons(dock);
    }

    fn forOtherClips(move: *Move, comptime change: fn (?*Dock) void) void {
        const screen = move.screen;
        var i: c_int = 0;
        while (i < screen.workspace_count) : (i += 1) {
            if (i != screen.current_workspace) change(screen.workspaces[@intCast(i)].*.clip);
        }
    }

    fn finish(move: *Move) void {
        const stays_docked = if (move.dock) |dock| move.drop(dock) else none: {
            if (move.home) |home| move.takeOut(home);
            break :none false;
        };
        if (move.superfluous) cores.wCoreSetBackground(move.screen.dock_shadow, .{ .red = 255, .green = 255, .blue = 255, .alpha = 255 });
        if (move.shows_all_clips) move.forOtherClips(dock_zig.wDockHideIcons);
        if (preferences.auto_arrange_icons != 0 and !stays_docked) arrange.wArrangeIcons(move.screen, c.True);
    }

    /// Returns whether it was in a dock and still is.
    fn drop(move: *Move, dock: *Dock) bool {
        const icon = move.icon;
        slide.slide_window(icon.icon.*.core.*.window, move.x, move.y, move.shadow_x, move.shadow_y);
        cores.wCoreUnmap(move.screen.dock_shadow);
        if (move.home == dock) {
            dock_zig.wDockReattachIcon(dock, icon, move.column, move.row);
            return true;
        }

        // It fails if the user does not tell the command. The application may end while we ask
        common.retain(icon);
        defer common.release(icon);
        const home = move.home orelse {
            if (dock_zig.wDockAttachIcon(dock, icon, move.column, move.row) == 0 and !icon.destroyed) {
                if (dock.type == dock_zig.kinds.drawer) drawers.wDrawerFillTheGap(dock, icon, c.False);
                move.slideBack();
                wAppIconMove(icon, move.old_x, move.old_y);
            }
            return false;
        };
        const has_moved = dock_zig.wDockMoveIconBetweenDocks(home, dock, icon, move.column, move.row) != 0;
        if (!has_moved and !icon.destroyed) {
            if (dock.type == dock_zig.kinds.drawer) drawers.wDrawerFillTheGap(dock, icon, c.False);
            if (home.type == dock_zig.kinds.drawer) makeRoom(home, icon);
            move.slideBack();
            dock_zig.wDockReattachIcon(home, icon, icon.xindex, icon.yindex);
        } else tidyUp(home);
        return has_moved;
    }

    fn slideBack(move: *Move) void {
        slide.slide_window(move.icon.icon.*.core.*.window, move.x, move.y, move.old_x, move.old_y);
    }

    /// The icon goes back to its drawer.
    fn makeRoom(drawer: *Dock, icon: *AppIcon) void {
        var behind: std.ArrayList(*AppIcon) = .empty;
        defer behind.deinit(gpa);
        for (drawer.icon_array[0..@intCast(drawer.max_icons)]) |other| {
            if (other == null or other == @as([*c]AppIcon, icon)) continue;
            if (@abs(other.*.xindex) >= @abs(icon.xindex)) behind.append(gpa, other) catch common.oom();
        }
        const count = cast(c_int, behind.items.len);
        const index: c_int = icon.xindex;
        const expected = drawer.icon_count - cast(c_int, @abs(index)) - 1;
        if (count != expected) common.warning(
            @src(),
            "Shifting j=%d appicons (instead of %d!) to reinsert aicon at index %d.",
            .{ count, expected, index },
        );
        drawers.wSlideAppicons(behind.items.ptr, count, @intFromBool(drawer.on_right_side));
    }

    fn takeOut(move: *Move, home: *Dock) void {
        const icon = move.icon;
        if (move.superfluous and !icon.running and preferences.no_animations == 0) {
            // It has to look as usual for this
            if (icon.icon.*.selected) icons.wIconSelect(icon.icon);
            explosion.wExplode(icon.icon.*.core, move.x, move.y);
        }
        dock_zig.wDockDetach(home, icon);
        tidyUp(home);
    }

    /// The pointer is not in the dock any more.
    fn tidyUp(dock: *Dock) void {
        if (dock.auto_collapse and !dock.collapsed) collapse(dock);
        if (dock.auto_raise_lower) dock_zig.wDockLower(dock);
    }
};
