//! Docks, menus, splash screens and other types of windows: what one may do with them, and in
//! which level they are.

const std = @import("std");
const common = @import("common.zig");
const ewmh = @import("ewmh.zig");
const framepaint = @import("framepaint.zig");
const properties = @import("x11/properties.zig");
const stacking = @import("stacking.zig");
const windowframe = @import("windowframe.zig");
const windowlevels = @import("windowlevels.zig");
const windows = @import("window.zig");
const windowstates = @import("windowstates.zig");
const xinerama = @import("xinerama.zig");
const c = common.c;
const cast = common.cast;
const atom = ewmh.atom;

const Type = enum {
    desktop,
    dock,
    toolbar,
    menu,
    utility,
    splash,
    dialog,
    dropdown_menu,
    popup_menu,
    tooltip,
    notification,
    combo,
    dnd,
    normal,

    fn from(wanted: c.Atom) ?Type {
        inline for (comptime std.enums.values(Type)) |kind| {
            if (wanted == atom(@field(ewmh.Name, "wm_window_type_" ++ @tagName(kind)))) return kind;
        }
        return null;
    }
};

pub fn levelOf(window: *const windows.Window) c_int {
    var level: c_int = windowlevels.normal;
    if (Type.from(window.type)) |kind| switch (kind) {
        .desktop => level = windowlevels.desktop,
        .dock => level = windowlevels.dock,
        .toolbar => level = windowlevels.main_menu,
        .menu, .dropdown_menu, .popup_menu, .combo => level = windowlevels.submenu,
        .notification => level = windowlevels.pop_up,
        .dialog => if (window.transient_for != c.None) {
            const owner: ?*windows.Window = windows.wWindowFor(window.transient_for);
            if (owner != null and owner.?.flags.fullscreen) level = windowlevels.fullscreen;
        },
        .utility, .splash, .tooltip, .dnd, .normal => {},
    };
    if (window.client_flags.sunken) level = @min(level, windowlevels.sunken);
    if (window.client_flags.floating) level = @max(level, windowlevels.floating);
    return level;
}

/// Most of them are not windows that one works with.
fn restrict(window: *windows.Window, kind: Type) void {
    const flags = &window.client_flags;
    switch (kind) {
        .normal, .dialog => return,
        .utility => {
            flags.no_appicon = true;
            return;
        },
        else => {},
    }
    flags.no_resizable = true;
    flags.no_miniaturizable = true;
    flags.no_resizebar = true;
    flags.no_shadeable = true;
    flags.skip_window_list = true;
    flags.skip_switchpanel = true;
    flags.dont_move_off = true;
    if (kind != .dock) flags.no_appicon = true;
    if (kind == .toolbar or kind == .menu) return;

    flags.no_titlebar = true;
    if (kind == .dropdown_menu or kind == .popup_menu or kind == .combo) return;

    flags.no_movable = true;
    window.flags.net_skip_pager = true;
    if (kind != .splash and kind != .tooltip) flags.no_border = true;
    switch (kind) {
        .desktop => {
            flags.omnipresent = true;
            window.frame_x = 0;
            window.frame_y = 0;
        },
        .dock => flags.omnipresent = true,
        .tooltip => flags.no_focusable = true,
        .notification => {
            flags.omnipresent = true;
            flags.no_hide_others = true;
            flags.no_focusable = true;
        },
        else => {},
    }
}

/// A window can have several types, the first one we know counts. Returns its level, or null if
/// the window has no type.
pub fn read(window: *windows.Window) ?c_int {
    var count: c_int = undefined;
    const types = properties.wGetNumbers(window.client_win, atom(.wm_window_type), c.XA_ATOM, 1, &count) orelse return null;
    defer common.free(types);
    var level: ?c_int = null;
    for (types[0..cast(usize, count)]) |number| {
        window.type = @bitCast(number);
        const kind = Type.from(window.type);
        if (kind) |known| restrict(window, known);
        if (common.hasAttribute(window, "ignore_decoration_changes")) decorate(window);
        level = levelOf(window);
        if (kind != null) break;
    }
    return level;
}

fn decorate(window: *windows.Window) void {
    const flags = &window.client_flags;
    flags.no_titlebar = false;
    flags.no_resizable = false;
    flags.no_miniaturizable = false;
    flags.no_resizebar = false;
    flags.no_border = false;
    flags.no_movable = false;
}

/// The type may have changed.
pub fn update(window: *windows.Window) void {
    const level = read(window);
    if (window.frame == null) return;
    if (level) |known| stacking.ChangeStackingLevel(window.frame.?.core, known);
    windowframe.wWindowConfigureBorders(window);
    framepaint.wFrameWindowPaint(window.frame.?);
    windowstates.tellActions(window);
}

/// In the middle of the monitor with the pointer.
pub fn wNETWMPositionSplash(window: *windows.Window, x: *c_int, y: *c_int, width: c_int, height: c_int) void {
    if (window.type != atom(.wm_window_type_splash)) return;
    const screen = window.screen_ptr;
    const rect = xinerama.wGetRectForHead(screen, xinerama.wGetHeadForPointerLocation(screen));
    // It can be larger than the monitor
    x.* = rect.pos.x +% @divTrunc(@as(c_int, @bitCast(rect.size.width)) -% width, 2);
    y.* = rect.pos.y +% @divTrunc(@as(c_int, @bitCast(rect.size.height)) -% height, 2);
}
