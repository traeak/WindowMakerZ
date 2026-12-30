//! What happens when the windows of programs appear, change and go away.

const std = @import("std");
const common = @import("common.zig");
const dispatch = @import("x11/dispatch.zig");
const leaders = @import("leaders.zig");
const fullscreen = @import("fullscreen.zig");
const hide = @import("hide.zig");
const requests = @import("requests.zig");
const client = @import("client.zig");
const cores = @import("x11/window.zig");
const events = @import("x11/events.zig");
const focus = @import("focus.zig");
const input = @import("x11/input.zig");
const maximize = @import("maximize.zig");
const miniaturize = @import("miniaturize.zig");
const shade = @import("shade.zig");
const x11_client = @import("x11/client.zig");
const xinerama = @import("xinerama.zig");
const applications = @import("application.zig");
const docklaunch = @import("docklaunch.zig");
const global = @import("global.zig");
const manage = @import("manage.zig");
const objects = @import("x11/objects.zig");
const screens = @import("screen.zig");
const startup = @import("startup.zig");
const unmanage = @import("unmanage.zig");
const windowplace = @import("windowplace.zig");
const windows = @import("window.zig");
const workspaces = @import("workspace.zig");
const c = common.c;

fn known(window: c.Window) ?*windows.Window {
    return windows.wWindowFor(window);
}

/// The program wants to show the window.
pub fn mapRequested(parent: c.Window, window: c.Window) void {
    if (known(window)) |managed| return showAgain(managed);

    const screen: *screens.Screen = startup.wScreenForRootWindow(parent).?;
    const maybe: ?*windows.Window = manage.wManageWindow(screen, window);
    // The dock may have started the program. That matters for programs that were docked by force
    if (screen.last_dock) |dock| {
        const leader = if (maybe) |managed| managed.main_window else c.None;
        docklaunch.wDockTrackWindowLaunch(dock, if (leader != c.None) leader else window);
    }

    const managed = maybe orelse return;
    client.wClientSetState(managed, c.NormalState, c.None);
    const flags = &managed.flags;
    // These have an effect only if the window is not in that state yet
    if (flags.maximized != 0) maximize.wMaximizeWindow(managed, flags.maximized, xinerama.wGetHeadForWindow(managed));
    if (flags.shaded) {
        flags.shaded = false;
        flags.skip_next_animation = true;
        shade.wShadeWindow(managed);
        // It handles other events, and so does the next one
        if (windows.wWindowIsThere(screen, managed) == 0) return;
    }
    if (flags.miniaturized) {
        flags.miniaturized = false;
        flags.skip_next_animation = true;
        miniaturize.wIconifyWindow(managed);
        if (windows.wWindowIsThere(screen, managed) == 0) return;
    }
    if (flags.fullscreen) {
        flags.fullscreen = false;
        fullscreen.enter(managed);
    }
    if (flags.hidden) {
        const application = objects.wApplicationOf(managed.main_window);
        flags.hidden = false;
        flags.skip_next_animation = true;
        if (application != null) hide.wHideApplication(application);
    }
}

fn showAgain(window: *windows.Window) void {
    if (window.flags.shaded) shade.wUnshadeWindow(window);
    if (window.flags.miniaturized) return miniaturize.wDeiconifyWindow(window);
    if (!window.flags.hidden) return;

    const leader = window.main_window;
    const application: *applications.Application = objects.wApplicationOf(leader) orelse return hide.showWindow(window);
    workspaces.wWorkspaceChange(window.screen_ptr, application.last_workspace);
    // It may have quit meanwhile
    hide.wUnhideApplication(objects.wApplicationOf(leader), c.False, c.False);
}

pub fn destroyed(parent: c.Window, window: c.Window) void {
    const maybe_screen: ?*screens.Screen = startup.wScreenForRootWindow(parent);
    if (known(window)) |managed| unmanage.wUnmanageWindow(managed, c.False, c.True);
    if (maybe_screen) |screen| forgetLeader(screen, window);

    const application: *applications.Application = objects.wApplicationOf(window) orelse return;
    if (window == application.main_window) {
        application.refcount = 0;
        var next: ?*windows.Window = application.main_window_desc.*.screen_ptr.*.focused_window;
        while (next) |member| : (next = member.prev) {
            if (member.main_window == window) member.main_window = c.None;
        }
    }
    applications.wApplicationDestroy(application);
}

/// The programs that share an icon have a leader that we made.
fn forgetLeader(screen: *screens.Screen, window: c.Window) void {
    for (leaders.all(screen)) |group| {
        if (group.origLeader != window) continue;
        if (group.retainCount > 0) {
            group.retainCount -= 1;
            if (group.retainCount == 0 and group.leader != c.None) {
                x11_client.wDestroyFakeLeader(group.leader);
                group.leader = c.None;
                events.wSendRequests();
            }
        }
        group.origLeader = c.None;
    }
}

pub fn mapped(window: c.Window) void {
    const managed = known(window) orelse return;
    if (managed.client_win != window) return;
    if (managed.flags.miniaturized) return miniaturize.wDeiconifyWindow(managed);
    input.wGrabServer();
    defer input.wUngrabServer();
    windowplace.wWindowMap(managed);
    client.wClientSetState(managed, c.NormalState, c.None);
}

/// Programs send this event themselves when they do not want us to manage the window
/// anymore, also if it is not visible.
pub fn unmapped(parent: c.Window, window: c.Window, sent: bool) void {
    const managed = known(window) orelse return;
    const screen: *const screens.Screen = managed.screen_ptr;
    const flags = &managed.flags;
    if (!(sent and parent == screen.root_win)) {
        if (managed.client_win != parent) return;
        // It should be visible, so we have seen this before
        if (!flags.mapped and !flags.miniaturized and !flags.hidden and
            managed.frame.*.workspace == screen.current_workspace) return;
    }

    input.wGrabServer();
    defer input.wUngrabServer();
    cores.wCoreUnmap(managed.frame.*.core);
    flags.mapped = false;
    switch (dispatch.wFateOf(managed.client_win)) {
        // It must not go back to the root window
        .taken => unmanage.wUnmanageWindow(managed, c.False, c.False),
        .withdrawn => {
            client.wClientSetState(managed, c.WithdrawnState, c.None);
            unmanage.wUnmanageWindow(managed, c.True, c.False);
        },
        else => {},
    }
}

pub fn propertyChanged(window: c.Window, property: c.Atom) void {
    for (0..@intCast(global.screen_count)) |i| {
        const screen: *screens.Screen = startup.wScreenWithNumber(@intCast(i)).?;
        if (screen.root_win == window) return requests.rootPropertyChanged(screen, property);
    }
    if (known(window)) |managed| {
        if (x11_client.wWindowExists(managed.client_win) == 0) return;
        client.wClientCheckProperty(managed, property);
    }
    if (objects.wApplicationOf(window)) |application| {
        client.wClientCheckProperty(application.main_window_desc, property);
    }
}

/// A program took the focus, or gave it to nobody.
pub fn focused(window: c.Window) void {
    if (known(window)) |managed| {
        if (!managed.flags.focused) focus.wSetFocusTo(managed.screen_ptr, if (managed.flags.mapped) managed else null);
    } else if (startup.wScreenForWindow(window)) |screen| focus.wSetFocusTo(screen, null);
}
