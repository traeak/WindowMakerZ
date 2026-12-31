//! What programs say about their windows with the properties of EWMH.

const common = @import("common.zig");
const startup = @import("startup.zig");
const motif = @import("motif.zig");
const framewin = @import("framewin.zig");
const ewmh = @import("ewmh.zig");
const iconpaint = @import("iconpaint.zig");
const icons = @import("icon.zig");
const properties = @import("x11/properties.zig");
const reserved = @import("reserved.zig");
const showdesktop = @import("showdesktop.zig");
const windowframe = @import("windowframe.zig");
const windowicon = @import("windowicon.zig");
const windows = @import("window.zig");
const shadows = @import("shadow.zig");
const windowstates = @import("windowstates.zig");
const windowtypes = @import("windowtypes.zig");
const c = common.c;
const cast = common.cast;
const atom = ewmh.atom;

/// For a new window. Level and workspace stay as they are if it does not ask for any.
pub fn wNETWMCheckClientHints(window: *windows.Window, level: *c_int, workspace: *c_int) void {
    const client = window.client_win;
    if (properties.wGetNumbers(client, atom(.wm_desktop), c.XA_CARDINAL, 1, null)) |numbers| {
        defer common.free(numbers);
        if (numbers[0] == -1) {
            window.client_flags.omnipresent = true;
        } else workspace.* = @truncate(numbers[0]);
    }
    var count: c_int = undefined;
    if (properties.wGetNumbers(client, atom(.wm_state), c.XA_ATOM, 1, &count)) |states| {
        defer common.free(states);
        for (states[0..cast(usize, count)]) |state| windowstates.startWith(window, @bitCast(state));
    }
    if (windowtypes.read(window)) |wanted| level.* = wanted;
    windowstates.tellActions(window);
    shadows.read(window);
    reserved.update(window);
}

/// Before the new window has a frame. This handles other events.
pub fn wNETWMCheckInitialClientState(window: *windows.Window) void {
    showdesktop.bringBack(window.screen_ptr);
    windowtypes.update(window);
    windowicon.updatePlace(window);
    windowicon.update(window);
}

pub fn wNETWMCheckInitialFrameState(window: *windows.Window) void {
    copyOpacity(window);
    shadows.passClicks(window);
}

/// We don't need it, but the programs that draw translucent windows look for it at the frame.
fn copyOpacity(window: *windows.Window) void {
    if (window.frame == null) return;
    const frame = window.frame.?.core.window;
    if (properties.wGetNumbers(window.client_win, atom(.wm_window_opacity), c.XA_CARDINAL, 1, null)) |numbers| {
        defer common.free(numbers);
        properties.wSetNumber(frame, atom(.wm_window_opacity), c.XA_CARDINAL, numbers[0]);
    } else properties.wDeleteProperty(frame, atom(.wm_window_opacity));
}

pub fn changed(window: *windows.Window, property: c.Atom) void {
    if (property == atom(.wm_strut) or property == atom(.wm_strut_partial)) {
        reserved.update(window);
    } else if (property == atom(.wm_handled_icons) or property == atom(.wm_icon_geometry)) {
        windowicon.updatePlace(window);
    } else if (property == atom(.gtk_frame_extents)) {
        shadows.changed(window);
    } else if (property == atom(.wm_window_type)) {
        windowtypes.update(window);
    } else if (property == atom(.wm_name)) {
        updateName(window);
    } else if (property == atom(.wm_icon_name)) {
        if (window.icon == null) return;
        icons.wIconChangeTitle(window.icon, window);
        iconpaint.wIconPaint(window.icon);
    } else if (property == atom(.wm_icon)) {
        windowicon.update(window);
    } else if (property == atom(.wm_window_opacity)) {
        copyOpacity(window);
    }
}

fn updateName(window: *windows.Window) void {
    const good = wNETWMGetWindowName(window.client_win);
    window.flags.net_has_title = good != null;
    // Without it the old property counts
    const name = good orelse properties.wGetName(window.client_win);
    windowframe.wWindowUpdateName(window, name);
    if (name) |known| common.free(known);
}

/// The caller frees it.
pub fn wNETWMGetWindowName(window: c.Window) ?[*:0]u8 {
    return properties.wGetText(window, atom(.wm_name), atom(.utf8_string), null);
}

/// The caller frees it.
pub fn iconName(window: c.Window) ?[*:0]u8 {
    return properties.wGetText(window, atom(.wm_icon_name), atom(.utf8_string), null);
}

/// Of its program, or 0.
pub fn wNETWMGetPidForWindow(window: c.Window) c_int {
    const numbers = properties.wGetNumbers(window, atom(.wm_pid), c.XA_CARDINAL, 1, null) orelse return 0;
    defer common.free(numbers);
    return @truncate(numbers[0]);
}

/// Tells the program how much larger the frame is than its window.
pub fn wNETFrameExtents(window: *windows.Window) void {
    const frame = window.frame.?;
    const border: c_long = if (common.hasBorder(window)) window.screen_ptr.frame_border_width else 0;
    const titlebar: c_long = if (frame.titlebar) |bar| bar.height else 0;
    const resizebar: c_long = if (frame.resizebar) |bar| bar.height else 0;
    const extents = [4]c_long{ border, border, border + titlebar, border + resizebar };
    properties.wSetNumbers(window.client_win, atom(.frame_extents), c.XA_CARDINAL, &extents, extents.len);
}

/// The program wants to know them before it shows the window. What the user has set for it
/// may still change them.
pub fn guessFrameExtents(client: c.Window) void {
    const screen = startup.wScreenForWindow(client) orelse return;
    const parts: motif.Parts = if (@hasDecl(c, "USE_MWM_HINTS")) motif.wantedParts(client) else .{};
    const border: c_long = if (parts.border) screen.frame_border_width else 0;
    const extents = [4]c_long{
        border,
        border,
        border + if (parts.titlebar) framewin.newTitleHeight(screen) else 0,
        border + if (parts.resizebar) c.RESIZEBAR_HEIGHT else 0,
    };
    properties.wSetNumbers(client, atom(.frame_extents), c.XA_CARDINAL, &extents, extents.len);
}

pub fn wNETCleanupFrameExtents(window: *windows.Window) void {
    properties.wDeleteProperty(window.client_win, atom(.frame_extents));
}
