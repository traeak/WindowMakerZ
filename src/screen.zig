//! An X screen: what belongs to it, how much of it windows may use, and what is
//! remembered about it until the next start.

const fonts = @import("fonts.zig");
const std = @import("std");
const common = @import("common.zig");
const leaders = @import("leaders.zig");
const Levels = @import("levels.zig").Levels;
const defaults = @import("defaults.zig");
const dockstate = @import("dockstate.zig");
const ewmh = @import("ewmh.zig");
const reserved = @import("reserved.zig");
const freespace = @import("freespace.zig");
const paths = @import("base").paths;
const plist = @import("plist.zig");
const rootmenu = @import("rootmenu.zig");
const session = @import("session.zig");
const colors = @import("x11/colors.zig");
const cursors = @import("x11/cursors.zig");
const balloon = @import("balloon.zig");
const display = @import("x11/display.zig");
const errors = @import("x11/errors.zig");
const geometryview = @import("geometryview.zig");
const input = @import("x11/input.zig");
const manager = @import("x11/manager.zig");
const outline = @import("x11/outline.zig");
const present = @import("x11/present.zig");
const properties = @import("x11/properties.zig");
const randr = @import("randr.zig");
const selection = @import("x11/selection.zig");
const arrange = @import("arrange.zig");
const cores = @import("x11/window.zig");
const docks = @import("dock.zig");
const global = @import("global.zig");
const menus = @import("menu.zig");
const pixmaps = @import("pixmap.zig");
const preferences = @import("preferences.zig");
const savedstates = @import("savedstates.zig");
const wdefaults = @import("wdefaults.zig");
const workspaces = @import("workspace.zig");
const xinerama = @import("xinerama.zig");
const proplist = @import("base").proplist;
const PropList = proplist.PropList;
const saveWorkspaces = @import("workspace.zig").saveState;
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const tr = common.tr;

/// Null if there is another window manager, or if we cannot work with the screen.
pub fn init(number: c_int) ?*c.WScreen {
    const screen = gpa.create(c.WScreen) catch common.oom();
    screen.* = std.mem.zeroes(c.WScreen);
    const levels = gpa.create(Levels) catch common.oom();
    levels.* = .{};
    screen.levels = @ptrCast(levels);
    screen.screen = number;
    screen.root_win = display.wGetRootWindow(number);
    display.wGetScreenSize(number, &screen.scr_width, &screen.scr_height, &screen.depth);
    initMonitors(screen);
    leaders.init(screen);

    if (!manage(screen)) {
        giveUp(screen);
        return null;
    }
    outline.wInitOutline(screen);
    defaults.readSettings(screen, plist.of(global.domain.wmaker.*.dictionary));

    input.wInitFocus(screen);
    screen.dock_shadow = cores.wCoreCreateShadow(screen, preferences.icon_size);
    screen.workspace_name = present.wCreatePopup(screen, 0, screen.icon_back_texture.*.normal);
    ewmh.start(screen);
    _ = workspaces.wWorkspaceNew(screen);
    createPixmaps(screen);

    properties.wSetIconSizes(screen.root_win, 8, preferences.icon_size - 4);
    properties.PropSetWMakerProtocols(screen.root_win);
    // Programs recognize us by it
    const noticeboard = global.atom.wmaker.noticeboard;
    for ([_]c.Window{ screen.info_window, screen.root_win }) |window|
        properties.wSetNumber(window, noticeboard, c.XA_WINDOW, @bitCast(screen.info_window));

    if (@hasDecl(c, "BALLOON_TEXT")) balloon.wBalloonInitialize(screen);
    screen.info_text_font = fonts.forHeaders(fonts.system(.bold, 12));
    screen.gview = @ptrCast(geometryview.WCreateGeometryView(screen.rcontext));
    wScreenUpdateUsableArea(screen);
    return screen;
}

fn initMonitors(screen: *c.WScreen) void {
    xinerama.wInitXinerama(screen);
    const usable = gpa.alloc(c.WArea, headCount(screen)) catch common.oom();
    for (usable, 0..) |*area, i| area.* = areaOf(xinerama.wGetRectForHead(screen, cast(c_int, i)));
    screen.usableArea = usable.ptr;
    screen.totalUsableArea = (gpa.dupe(c.WArea, usable) catch common.oom()).ptr;
    if (@hasDecl(c, "USE_RANDR")) randr.init(screen);
}

/// Whether we are the window manager now, and can open windows.
fn manage(screen: *c.WScreen) bool {
    errors.wExpectErrors();
    const is_free = manager.wBecomeManager(screen) != 0;
    if (is_free) input.wListenToRoot(screen);
    // Also if it has failed, or errors would never be shown again
    if (errors.wHaveErrors() != 0 or !is_free) return false;

    if (colors.wInitColors(screen) == 0) return false;
    selection.wCreateCutBuffers();
    // Not before: if it is not our screen, the cursor belongs to somebody else
    cursors.wShowCursor(screen.root_win, c.WCUR_ROOT);
    return true;
}

/// Another window manager may take the screen.
fn giveUp(screen: *c.WScreen) void {
    manager.wStopManaging(screen);
    deinit(screen);
    common.free(screen.xine_info.screens);
    leaders.deinit(screen);
    common.free(screen.totalUsableArea);
    common.free(screen.usableArea);
    const levels: *Levels = .of(screen);
    levels.entries.deinit(gpa);
    gpa.destroy(levels);
    gpa.destroy(screen);
}

/// The end comes soon, so this is only what would do harm until then.
pub fn deinit(screen: *c.WScreen) void {
    if (@hasDecl(c, "USE_RANDR")) randr.teardown(screen);
}

const indicators = .{
    .{ "menu_radio_indicator", &c.MENU_RADIO_INDICATOR_XBM_DATA, c.MENU_RADIO_INDICATOR_XBM_SIZE },
    .{ "menu_check_indicator", &c.MENU_CHECK_INDICATOR_XBM_DATA, c.MENU_CHECK_INDICATOR_XBM_SIZE },
    .{ "menu_mini_indicator", &c.MENU_MINI_INDICATOR_XBM_DATA, c.MENU_MINI_INDICATOR_XBM_SIZE },
    .{ "menu_hide_indicator", &c.MENU_HIDE_INDICATOR_XBM_DATA, c.MENU_HIDE_INDICATOR_XBM_SIZE },
    .{ "menu_shade_indicator", &c.MENU_SHADE_INDICATOR_XBM_DATA, c.MENU_SHADE_INDICATOR_XBM_SIZE },
    .{ "menu_snap_vertical_indicator", &c.MENU_SNAP_V_INDICATOR_XBM_DATA, c.MENU_SNAP_INDICATOR_W_XBM_SIZE },
    .{ "menu_snap_horizontal_indicator", &c.MENU_SNAP_H_INDICATOR_XBM_DATA, c.MENU_SNAP_INDICATOR_W_XBM_SIZE },
    .{ "menu_central_indicator", &c.MENU_CENTRAL_INDICATOR_XBM_DATA, c.MENU_SNAP_INDICATOR_W_XBM_SIZE },
    .{ "menu_snap_rh_indicator", &c.MENU_SNAP_RH_INDICATOR_XBM_DATA, c.MENU_SNAP_INDICATOR_W_XBM_SIZE },
    .{ "menu_snap_lh_indicator", &c.MENU_SNAP_LH_INDICATOR_XBM_DATA, c.MENU_SNAP_INDICATOR_W_XBM_SIZE },
    .{ "menu_snap_th_indicator", &c.MENU_SNAP_TH_INDICATOR_XBM_DATA, c.MENU_SNAP_INDICATOR_W_XBM_SIZE },
    .{ "menu_snap_bh_indicator", &c.MENU_SNAP_BH_INDICATOR_XBM_DATA, c.MENU_SNAP_INDICATOR_W_XBM_SIZE },
    .{ "menu_snap_tl_indicator", &c.MENU_SNAP_TL_INDICATOR_XBM_DATA, c.MENU_SNAP_INDICATOR_W_XBM_SIZE },
    .{ "menu_snap_tr_indicator", &c.MENU_SNAP_TR_INDICATOR_XBM_DATA, c.MENU_SNAP_INDICATOR_W_XBM_SIZE },
    .{ "menu_snap_bl_indicator", &c.MENU_SNAP_BL_INDICATOR_XBM_DATA, c.MENU_SNAP_INDICATOR_W_XBM_SIZE },
    .{ "menu_snap_br_indicator", &c.MENU_SNAP_BR_INDICATOR_XBM_DATA, c.MENU_SNAP_INDICATOR_W_XBM_SIZE },
    .{ "menu_snap_tiled_indicator", &c.MENU_SNAP_TILED_INDICATOR_XBM_DATA, c.MENU_SNAP_INDICATOR_W_XBM_SIZE },
};

/// Those that windows and menus share. Nobody frees them.
fn createPixmaps(screen: *c.WScreen) void {
    inline for (indicators) |indicator| {
        const name, const data, const width = indicator;
        const height = c.MENU_SNAP_INDICATOR_H_XBM_SIZE;
        comptime std.debug.assert(data.len == (width + 7) / 8 * height);
        @field(screen, name) = shared(pixmaps.wPixmapCreateFromXBMData(data, width, height));
    }
    create_logo_image(screen);

    const next = preferences.new_style == preferences.titlebars.next;
    const buttons = [_]struct { usize, [*c][*c]u8 }{
        .{ c.WBUT_CLOSE, if (next) &c.NEXT_CLOSE_XPM else &c.PRED_CLOSE_XPM },
        .{ c.WBUT_BROKENCLOSE, if (next) &c.NEXT_BROKEN_CLOSE_XPM else &c.PRED_BROKEN_CLOSE_XPM },
        .{ c.WBUT_ICONIFY, if (next) &c.NEXT_ICONIFY_XPM else &c.PRED_ICONIFY_XPM },
        .{ c.WBUT_KILL, if (next) &c.NEXT_KILL_XPM else &c.PRED_KILL_XPM },
    };
    for (buttons) |button| screen.b_pixmaps[button[0]] = shared(pixmaps.wPixmapCreateFromXPMData(screen, button[1]));
}

fn shared(pixmap: ?*c.WPixmap) ?*c.WPixmap {
    if (pixmap) |p| p.shared = true;
    return pixmap;
}

/// The icon that the dialogs show.
pub fn create_logo_image(screen: *c.WScreen) void {
    const image = wdefaults.get_icon_image(screen, "Logo", "WMPanel", 128) orelse {
        common.warning(@src(), tr("could not load logo image for panels: %s"), .{c.RMessageForError(c.RErrorCode)});
        return;
    };
    if (screen.logo) |old| c.RReleaseImage(old);
    screen.logo = image;
}

fn headCount(screen: *const c.WScreen) usize {
    return @intCast(@max(1, screen.xine_info.count));
}

fn areaOf(rect: c.WMRect) c.WArea {
    return .{
        .x1 = rect.pos.x,
        .y1 = rect.pos.y,
        .x2 = rect.pos.x +% @as(c_int, @bitCast(rect.size.width)),
        .y2 = rect.pos.y +% @as(c_int, @bitCast(rect.size.height)),
    };
}

/// After a change of the monitors, the settings or what programs reserve.
/// totalUsableArea is for windows, and usableArea for icons.
///
/// The numbers of programs and settings can be anything, so this must not overflow.
pub fn wScreenUpdateUsableArea(screen: *c.WScreen) void {
    for (0..headCount(screen)) |i| {
        const head = cast(c_int, i);
        const all = areaOf(xinerama.wGetRectForHead(screen, head));
        var icons = all;
        if (reserved.freeArea(screen, head)) |free| {
            icons.x1 = @max(all.x1, free.x1);
            icons.y1 = @max(all.y1, free.y1);
            icons.x2 = @min(all.x2, free.x2);
            icons.y2 = @min(all.y2, free.y2);
        }
        // Programs may reserve all there is
        if (icons.x2 <= icons.x1) useWidth(&icons, all);
        if (icons.y2 <= icons.y1) useHeight(&icons, all);
        screen.usableArea[i] = icons;

        var windows = icons;
        if (preferences.no_window_over_icons != 0) keepOffIcons(&windows);
        if (windows.x2 -% windows.x1 < @divTrunc(all.x2 -% all.x1, 2)) useWidth(&windows, all);
        if (windows.y2 -% windows.y1 < @divTrunc(all.y2 -% all.y1, 2)) useHeight(&windows, all);
        addBorder(&windows);
        screen.totalUsableArea[i] = windows;
    }
    if (preferences.auto_arrange_icons != 0) arrange.wArrangeIcons(screen, c.True);
}

fn useWidth(area: *c.WArea, all: c.WArea) void {
    area.x1 = all.x1;
    area.x2 = all.x2;
}

fn useHeight(area: *c.WArea, all: c.WArea) void {
    area.y1 = all.y1;
    area.y2 = all.y2;
}

fn keepOffIcons(area: *c.WArea) void {
    const size = preferences.icon_size;
    const yard = preferences.icon_yard;
    if (yard & preferences.yard.vertical != 0) {
        if (yard & preferences.yard.right != 0) area.x2 -%= size else area.x1 +%= size;
    } else {
        if (yard & preferences.yard.top != 0) area.y1 +%= size else area.y2 -%= size;
    }
}

fn addBorder(area: *c.WArea) void {
    const size: c_int = @bitCast(preferences.workspace_border_size);
    const position = preferences.workspace_border_position;
    if (position & preferences.workspace_border.left_right != 0) {
        area.x1 +%= size;
        area.x2 -%= size;
    }
    if (position & preferences.workspace_border.top_bottom != 0) {
        area.y1 +%= size;
        area.y2 -%= size;
    }
}

/// Makes sure that some of a window can be seen, on the monitor that has most of it.
/// Returns whether it has to move.
pub fn wScreenBringInside(screen: *c.WScreen, x: *c_int, y: *c_int, width: c_int, height: c_int) c_int {
    var flags: c_int = undefined;
    const head = xinerama.wGetRectPlacementInfo(screen, rectOf(x.*, y.*, width, height), &flags);
    const area = areaOf(xinerama.wGetRectForHead(screen, head));
    const new_x = freespace.visible(x.*, width, area.x1, area.x2);
    const new_y = freespace.visible(y.*, height, area.y1, area.y2);
    x.* = new_x orelse x.*;
    y.* = new_y orelse y.*;
    return @intFromBool(new_x != null or new_y != null);
}

/// Moves all of something onto the monitor that has most of it. Returns whether it has
/// to move.
pub fn wScreenKeepInside(screen: *c.WScreen, x: *c_int, y: *c_int, width: c_int, height: c_int) c_int {
    const head = xinerama.wGetHeadForRect(screen, rectOf(x.*, y.*, width, height));
    const area = areaOf(xinerama.wGetRectForHead(screen, head));
    const new_x = freespace.inside(x.*, width, area.x1, area.x2);
    const new_y = freespace.inside(y.*, height, area.y1, area.y2);
    x.* = new_x orelse x.*;
    y.* = new_y orelse y.*;
    return @intFromBool(new_x != null or new_y != null);
}

fn rectOf(x: c_int, y: c_int, width: c_int, height: c_int) c.WMRect {
    return .{ .pos = .{ .x = x, .y = y }, .size = .{ .width = @bitCast(width), .height = @bitCast(height) } };
}

/// Brings back the dock, the clip, the drawers and the workspaces.
pub fn restoreState(screen: *c.WScreen) void {
    rootmenu.OpenRootMenu(screen, -10000, -10000, c.False);
    menus.wMenuUnmap(screen.root_menu);

    const state = readState(screen);
    screen.session_state = plist.forC(state);
    const flags = &preferences.flags;
    if (!flags.nodock) screen.dock = dockstate.restoreDock(screen, state.get("Dock"), c.WM_DOCK);
    if (!flags.noclip) screen.clip_icon = dockstate.restoreClipIcon(screen, state.get("Clip"));
    if (!flags.nodrawer) {
        if (!screen.dock.*.on_right_side) {
            // Without a dock, when the settings were read, it was made for the right side
            c.RReleaseImage(screen.drawer_tile);
            screen.drawer_tile = docks.wDrawerMakeTile(screen, screen.icon_tile);
        }
        dockstate.wDrawersRestoreState(screen);
    }
    workspaces.wWorkspaceRestoreState(screen);
    wScreenUpdateUsableArea(screen);
}

fn readState(screen: *const c.WScreen) *PropList {
    if (readFile(statePath(screen))) |state| return state;
    // There may have been only one screen before
    if (global.screen_count > 1) {
        if (readFile(paths.ofDomain("WMState"))) |state| return state;
    }
    return plist.newDictionary();
}

fn readFile(path: [:0]u8) ?*PropList {
    defer common.gpa.free(path);
    return proplist.readFile(path);
}

/// Free it.
fn statePath(screen: *const c.WScreen) [:0]u8 {
    if (global.screen_count == 1) return paths.ofDomain("WMState");
    var buffer: [24]u8 = undefined;
    const domain = std.fmt.bufPrintSentinel(&buffer, "WMState.{d}", .{screen.screen}, 0) catch unreachable;
    return paths.ofDomain(domain);
}

pub fn wScreenSaveState(screen: *c.WScreen) void {
    // A dialog about the menu can be open before the state is read. The file is still right
    const old = plist.sessionOf(screen) orelse return;

    var next: ?*c.WWindow = screen.focused_window;
    while (next) |window| : (next = window.prev) savedstates.wWindowSaveState(window);

    const flags = &preferences.flags;
    if (flags.noupdates) return;

    const new = plist.newDictionary();
    screen.session_state = plist.forC(new);
    {
        // The names of programs may differ only in case
        proplist.case_sensitive = true;
        defer proplist.case_sensitive = false;

        // What is turned off now comes back when it is turned on
        if (flags.nodock) keep(new, old, "Dock") else dockstate.saveDock(screen, old.get("Dock"));
        if (flags.noclip) keep(new, old, "Clip") else dockstate.wClipSaveState(screen);
        saveWorkspaces(screen, old);
        if (flags.nodrawer) keep(new, old, "Drawers") else dockstate.wDrawersSaveState(screen);
        if (preferences.save_session_on_exit != 0) {
            session.wSessionSaveState(screen);
        } else {
            keep(new, old, "Applications");
            keep(new, old, "Workspace");
        }
    }
    menus.wMenuSaveState(screen);

    const path = statePath(screen);
    defer common.gpa.free(path);
    if (!proplist.saveFile(new, path)) common.err(@src(), tr("could not save session state in %s"), .{path.ptr});
    old.release();
}

fn keep(new: *PropList, old: *const PropList, name: [:0]const u8) void {
    new.set(name, old.get(name) orelse return);
}
