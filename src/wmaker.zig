//! The parts of the window manager that are in Zig.

pub const main = @import("main.zig").main;

comptime {
    _ = @import("appicon.zig");
    _ = @import("application.zig");
    _ = @import("dock.zig");
    _ = @import("docklaunch.zig");
    _ = @import("dockslots.zig");
    _ = @import("dockstate.zig");
    _ = @import("drawers.zig");
    _ = @import("framepaint.zig");
    _ = @import("framewin.zig");
    _ = @import("icon.zig");
    _ = @import("iconpaint.zig");
    _ = @import("keytree.zig");
    _ = @import("menu.zig");
    _ = @import("menupaint.zig");
    _ = @import("pixmap.zig");
    _ = @import("screen.zig");
    _ = @import("screenshot.zig");
    _ = @import("shortcuts.zig");
    _ = @import("startup.zig");
    _ = @import("superfluous.zig");
    _ = @import("texture.zig");
    _ = @import("wdefaults.zig");
    _ = @import("attributes.zig");
    _ = @import("manage.zig");
    _ = @import("savedstates.zig");
    _ = @import("unmanage.zig");
    _ = @import("window.zig");
    _ = @import("windowfocus.zig");
    _ = @import("windowframe.zig");
    _ = @import("windowplace.zig");
    _ = @import("workspace.zig");
    _ = @import("workspacename.zig");
    _ = @import("x11/client.zig");
    _ = @import("x11/dispatch.zig");
    _ = @import("x11/display.zig");
    _ = @import("x11/events.zig");
    _ = @import("x11/objects.zig");
    _ = @import("x11/window.zig");
}
