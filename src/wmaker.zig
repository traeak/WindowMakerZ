//! The parts of the window manager that are in Zig.

/// Still in main.c.
pub extern fn main(argc: c_int, argv: [*:null]?[*:0]u8) c_int;

comptime {
    _ = @import("aboutpanels.zig");
    _ = @import("appicon.zig");
    _ = @import("application.zig");
    _ = @import("appmenu.zig");
    _ = @import("balloon.zig");
    _ = @import("balloonpaint.zig");
    _ = @import("crashdialog.zig");
    _ = @import("cycling.zig");
    _ = @import("dialogs.zig");
    _ = @import("dialogwindow.zig");
    _ = @import("docksettings.zig");
    _ = @import("framepaint.zig");
    _ = @import("framewin.zig");
    _ = @import("geometryview.zig");
    _ = @import("icon.zig");
    _ = @import("iconchooser.zig");
    _ = @import("inspector.zig");
    _ = @import("iconpaint.zig");
    _ = @import("keytree.zig");
    _ = @import("loop.zig");
    _ = @import("menu.zig");
    _ = @import("menupaint.zig");
    _ = @import("monitor.zig");
    _ = @import("motif.zig");
    _ = @import("pixmap.zig");
    _ = @import("placement.zig");
    _ = @import("randr.zig");
    _ = @import("xinerama.zig");
    _ = @import("session.zig");
    _ = @import("shutdown.zig");
    _ = @import("stacking.zig");
    _ = @import("startup.zig");
    _ = @import("superfluous.zig");
    _ = @import("switchmenu.zig");
    _ = @import("switchpanel.zig");
    _ = @import("texture.zig");
    _ = @import("wdefaults.zig");
    _ = @import("winmenu.zig");
    _ = @import("rootmenu.zig");
    _ = @import("workspace.zig");
    _ = @import("workspacemap.zig");
    _ = @import("workspacename.zig");
    _ = @import("x11/client.zig");
    _ = @import("x11/colormap.zig");
    _ = @import("x11/colors.zig");
    _ = @import("x11/cursors.zig");
    _ = @import("x11/dispatch.zig");
    _ = @import("x11/display.zig");
    _ = @import("x11/errors.zig");
    _ = @import("x11/events.zig");
    _ = @import("x11/explosion.zig");
    _ = @import("x11/input.zig");
    _ = @import("x11/keyboard.zig");
    _ = @import("x11/manager.zig");
    _ = @import("x11/monitors.zig");
    _ = @import("x11/objects.zig");
    _ = @import("x11/outline.zig");
    _ = @import("x11/properties.zig");
    _ = @import("x11/selection.zig");
    _ = @import("x11/window.zig");
    if (@hasDecl(@import("common.zig").c, "USE_DOCK_XDND")) _ = @import("x11/dragdrop.zig");
    if (@hasDecl(@import("common.zig").c, "USER_MENU")) _ = @import("usermenu.zig");
}
