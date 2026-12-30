//! Screens with a palette show the colors of only one window correctly at a time: the
//! ones in the color map that is installed. All others have the same one always.

const common = @import("../common.zig");
const display = @import("display.zig");
const c = common.c;
const events = @import("events.zig");
const screens = @import("../screen.zig");
const windows = @import("../window.zig");

/// The one of the window that has the focus now, or of the screen without one.
pub fn wColormapInstallForWindow(screen: *screens.Screen, focused: ?*windows.Window) void {
    screen.cmap_window = focused;

    // A program can say which of its windows need one, the most important one first
    var done = false;
    if (focused) |window| if (window.cmap_windows != null) {
        var i: usize = @intCast(window.cmap_window_no);
        while (i > 0) {
            i -= 1;
            const part = window.cmap_windows[i];
            if (part == window.client_win) done = true;
            use(screen, colormapOf(part));
        }
    };
    if (!done) use(screen, colormapOf(if (focused) |window| window.client_win else screen.root_win));
    _ = c.XSync(display.dpy, c.False);
}

/// ICCCM 2.0: a program may ask to install them itself for a while. Afterwards there
/// has to be the one that we would have installed in the meantime.
pub fn wColormapAllowClientInstallation(screen: *screens.Screen, starting: c.Bool) void {
    screen.flags.colormap_stuff_blocked = starting != 0;
    if (starting == 0) {
        install(screen);
        _ = c.XSync(display.dpy, c.False);
    }
}

/// Takes all of these events that there are. It does not insist when somebody has
/// installed another one, or things like screen savers would not work.
pub fn changed(event: *c.XEvent) void {
    var concerned: ?*windows.Window = windows.wWindowFor(event.xcolormap.window);
    const screen: *screens.Screen = (concerned orelse return).screen_ptr;
    var reinstall = false;
    while (true) {
        if (concerned) |window| {
            const change = event.xcolormap;
            if (change.new != 0) {
                if (window == @as(?*windows.Window, @ptrCast(screen.cmap_window)) and window.cmap_window_no == 0)
                    screen.current_colormap = colormapOf(window.client_win) orelse screen.current_colormap;
                reinstall = true;
            } else if (change.state == c.ColormapInstalled and change.colormap == screen.current_colormap) {
                reinstall = false;
            }
        }
        if (!events.take(c.ColormapNotify, c.None, event)) break;
        concerned = windows.wWindowFor(event.xcolormap.window);
    }
    if (reinstall and screen.current_colormap != c.None and !screen.flags.colormap_stuff_blocked) install(screen);
}

fn colormapOf(window: c.Window) ?c.Colormap {
    var attributes: c.XWindowAttributes = undefined;
    if (window == c.None or c.XGetWindowAttributes(display.dpy, window, &attributes) == 0) return null;
    return if (attributes.colormap == c.None) null else attributes.colormap;
}

fn use(screen: *screens.Screen, colormap: ?c.Colormap) void {
    const wanted = colormap orelse c.XDefaultColormap(display.dpy, screen.screen);
    if (screen.current_colormap == wanted) return;
    screen.current_colormap = wanted;
    if (!screen.flags.colormap_stuff_blocked) install(screen);
}

fn install(screen: *const screens.Screen) void {
    _ = c.XInstallColormap(display.dpy, screen.current_colormap);
}
