//! The window that a program names as the leader of its windows. Programs that have no
//! good one share a leader of ours, if they should have only one icon together.

const std = @import("std");
const common = @import("common.zig");
const events = @import("x11/events.zig");
const names = @import("names.zig");
const processes = @import("processes.zig");
const properties = @import("x11/properties.zig");
const screens = @import("screen.zig");
const windowhints = @import("windowhints.zig");
const windows = @import("window.zig");
const x11_client = @import("x11/client.zig");
const c = common.c;
const gpa = common.gpa;
pub const List = std.ArrayList(*Group);

/// A leader of ours for windows that have no good one.
pub const Group = extern struct {
    identifier: [*c]u8,
    leader: c.Window,
    origLeader: c.Window,
    retainCount: c_int,
};

pub fn init(screen: *screens.Screen) void {
    const list = gpa.create(List) catch common.oom();
    list.* = .empty;
    screen.leaders = @ptrCast(list);
}

pub fn deinit(screen: *screens.Screen) void {
    const list = listOf(screen);
    list.deinit(gpa);
    gpa.destroy(list);
}

fn listOf(screen: *const screens.Screen) *List {
    return @ptrCast(@alignCast(screen.leaders));
}

/// Also those that no window needs at the moment.
pub fn all(screen: *const screens.Screen) []const *Group {
    return listOf(screen).items;
}

fn processOf(window: c.Window) c.pid_t {
    const process = windowhints.wNETWMGetPidForWindow(window);
    return if (process <= 0 and @hasDecl(c, "USE_XRES")) x11_client.wClientPid(window) else process;
}

/// The session and the icons need some properties that not all programs set.
pub fn completeProperties(window: *const windows.Window) void {
    const client = window.client_win;
    const hints = properties.wGetHints(client);
    defer common.free(hints);

    const process = processOf(client);
    const command = if (process > 0) processes.commandOf(process) else null;
    defer if (command) |known| known.free();
    if (command) |known| give(known, client);

    for ([_]c.Window{ window.client_leader, window.group_id }) |leader| {
        if (leader == c.None) continue;
        const class = properties.wGetText(leader, c.XA_WM_CLASS, c.XA_STRING, null);
        if (class != null) common.free(class) else properties.wSetClass(leader, window.wm_instance, window.wm_class);

        const own_hints = properties.wGetHints(leader);
        if (own_hints != null) common.free(own_hints) else if (hints) |known| lead(leader, known);

        if (command) |known| give(known, leader);
        // Tells us when it is destroyed
        _ = x11_client.wListenToLeader(leader);
    }
}

/// Unless it has one.
fn give(command: processes.Command, window: c.Window) void {
    const known = names.GetCommandForWindow(window);
    if (known != null) common.free(known) else properties.wSetCommand(window, @ptrCast(command.words.ptr), common.cast(c_int, command.words.len));
}

/// It leads itself.
fn lead(leader: c.Window, hints: *c.XWMHints) void {
    hints.window_group = leader;
    hints.flags |= c.WindowGroupHint;
    properties.wSetHints(leader, hints);
}

/// All windows of the same class get the same leader. Without a class, that of the window
/// itself counts.
pub fn share(window: *windows.Window) void {
    const screen: *screens.Screen = window.screen_ptr;
    var class: [*c]u8 = null;
    var instance: [*c]u8 = null;
    _ = properties.PropGetWMClass(window.main_window, &class, &instance);
    defer common.free(class);
    defer common.free(instance);
    if (class == null or class[0] == 0) {
        common.free(class);
        const has_own = window.wm_class != null and window.wm_class[0] != 0;
        class = common.copyText(if (has_own) window.wm_class else "default");
    }

    const name: [*:0]u8 = names.StrConcatDot(instance, class);
    const group = find(screen, name) orelse {
        const new = gpa.create(Group) catch common.oom();
        new.* = .{
            .identifier = name,
            .leader = create(screen, window.main_window, instance, class),
            .origLeader = c.None,
            .retainCount = 0,
        };
        listOf(screen).append(gpa, new) catch common.oom();
        return join(new, window);
    };
    common.free(name);
    if (group.retainCount == 0) group.leader = create(screen, window.main_window, instance, class);
    join(group, window);
}

fn find(screen: *const screens.Screen, name: [*:0]const u8) ?*Group {
    for (all(screen)) |group| {
        if (std.mem.orderZ(u8, group.identifier, name) == .eq) return group;
    }
    return null;
}

fn join(group: *Group, window: *windows.Window) void {
    group.retainCount += 1;
    const main = window.main_window;
    if (group.origLeader == c.None and main != c.None and main != window.client_win and main != group.leader) {
        group.retainCount += 1;
        group.origLeader = main;
    }
    window.fake_group = group;
    window.main_window = group.leader;
}

/// A window that nobody sees, with the properties of the original leader.
fn create(screen: *const screens.Screen, original: c.Window, instance: [*c]u8, class: [*c]u8) c.Window {
    const leader = x11_client.wCreateFakeLeader(screen);
    properties.wSetClass(leader, instance, class);

    var none = std.mem.zeroes(c.XWMHints);
    const hints = properties.wGetHints(original);
    defer common.free(hints);
    lead(leader, hints orelse &none);

    var words: [*c][*c]u8 = null;
    var count: c_int = 0;
    if (properties.wGetCommand(original, &words, &count) != 0 and count > 0) {
        properties.wSetCommand(leader, words, count);
        properties.wFreeStrings(words);
    }
    return leader;
}

pub fn leave(window: *windows.Window) void {
    const group: *Group = window.fake_group orelse return;
    if (group.retainCount <= 0) return;
    group.retainCount -= 1;
    if (group.retainCount != 0 or group.leader == c.None) return;
    x11_client.wDestroyFakeLeader(group.leader);
    group.leader = c.None;
    group.origLeader = c.None;
    events.wSendRequests();
}
