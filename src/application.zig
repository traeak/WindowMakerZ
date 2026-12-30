//! The programs that are running. All windows that name the same main window belong to one.
//! It has an icon, maybe a menu, and lives as long as one of its windows.

const std = @import("std");
const common = @import("common.zig");
const timers = @import("timers.zig");
const usermenu = @import("usermenu.zig");
const appmenu = @import("appmenu.zig");
const icons = @import("icon.zig");
const objects = @import("x11/objects.zig");
const properties = @import("x11/properties.zig");
const x11_client = @import("x11/client.zig");
const appicons = @import("appicon.zig");
const docklaunch = @import("docklaunch.zig");
const menus = @import("menu.zig");
const screens = @import("screen.zig");
const unmanage = @import("unmanage.zig");
const wdefaults = @import("wdefaults.zig");
const windows = @import("window.zig");
const c = common.c;
const gpa = common.gpa;

pub const Application = extern struct {
    /// Of the leader of the group.
    main_window: c.Window = 0,
    main_window_desc: [*c]windows.Window = null,
    menu: [*c]menus.Menu = null,
    app_icon: [*c]appicons.AppIcon = null,
    refcount: c_int = 0,
    /// The window that had the focus before the program was hidden.
    last_focused: [*c]windows.Window = null,
    /// Where it was used last.
    last_workspace: c_int = 0,
    urgent_bounce_timer: timers.Timer = 0,
    flags: extern struct {
        skip_next_animation: bool = false,
        hidden: bool = false,
        emulated: bool = false,
        bouncing: bool = false,
    } = .{},
};

/// A description of the main window, also if we do not manage that window. It has the
/// attributes of the whole program.
fn describeMainWindow(screen: *screens.Screen, window: c.Window) ?*windows.Window {
    if (x11_client.wListenToLeader(window) == 0) return null;
    const main: *windows.Window = windows.wWindowCreate();
    main.screen_ptr = screen;
    main.client_win = window;
    main.main_window = window;
    main.wm_hints = properties.wGetHints(window);
    _ = properties.PropGetWMClass(window, &main.wm_class, &main.wm_instance);
    wdefaults.wDefaultFillAttributes(main.wm_instance, main.wm_class, &main.user_flags, &main.defined_user_flags, c.True);
    return main;
}

/// The program of a new window. NULL if the window names no main window that exists.
pub fn wApplicationCreate(window: *windows.Window) ?*Application {
    const screen: *screens.Screen = window.screen_ptr;
    const main_window = window.main_window;
    if (main_window == c.None or main_window == screen.root_win) return null;
    if (x11_client.wWindowExists(main_window) == 0) return null;

    if (objects.wApplicationOf(main_window)) |known| {
        known.refcount += 1;
        if (known.app_icon) |icon| {
            if (icon.*.docked and icon.*.relaunching and known.main_window_desc.*.fake_group != null) docklaunch.wDockFinishLaunch(icon);
        }
        return known;
    }

    const description = describeMainWindow(screen, main_window) orelse return null;
    description.fake_group = window.fake_group;
    description.net_icon_image = c.RRetainImage(window.net_icon_image);
    if (windows.wWindowFor(main_window)) |leader| leader.main_window = main_window;

    const application = gpa.create(Application) catch common.oom();
    application.* = std.mem.zeroInit(Application, .{
        .refcount = 1,
        .main_window = main_window,
        .main_window_desc = description,
        .menu = appmenu.wAppMenuGet(screen, main_window),
    });
    if (@hasDecl(c, "USER_MENU")) {
        if (application.menu == null) application.menu = usermenu.wUserMenuGet(screen, description);
        appmenu.wAppMenuMap(application.menu, window);
    }
    application.flags.hidden = common.hasAttribute(description, "start_hidden");
    application.flags.emulated = common.hasAttribute(description, "emulate_appicon");

    objects.wApplicationAdd(main_window, application);
    appicons.create_appicon_for_application(application, window);
    return application;
}

/// One of its windows is gone. The program itself is, too, if it was the last one.
pub fn wApplicationDestroy(maybe: ?*Application) void {
    const application = maybe orelse return;
    application.refcount -= 1;
    if (application.refcount > 0) return;

    timers.stop(&application.urgent_bounce_timer);
    if (application.flags.bouncing) {
        // The icon still moves. When it stops, this is called again
        application.refcount = 1;
        return;
    }

    objects.wApplicationRemove(application.main_window);
    appmenu.wAppMenuDestroy(application.menu);
    appicons.removeAppIconFor(application);

    const description: *windows.Window = application.main_window_desc;
    const managed: ?*windows.Window = windows.wWindowFor(description.client_win);
    unmanage.wWindowDestroy(description);
    // That also forgot the window that we manage, because it is the same for X
    if (managed) |window| objects.wObjectAdd(window.client_win, &window.client_descriptor);
    gpa.destroy(application);
}

pub fn wApplicationActivate(application: *Application) void {
    if (application.app_icon) |icon| icons.wIconSetHighlited(icon.*.icon, c.True);
}

pub fn wApplicationDeactivate(application: *Application) void {
    if (application.app_icon) |icon| icons.wIconSetHighlited(icon.*.icon, c.False);
}
