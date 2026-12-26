//! The window that a program names as the leader of its windows. Programs that have no
//! good one share a leader of ours, if they should have only one icon together.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;

fn processOf(window: c.Window) c.pid_t {
    const process = c.wNETWMGetPidForWindow(window);
    return if (process <= 0 and @hasDecl(c, "USE_XRES")) c.wClientPid(window) else process;
}

/// The session and the icons need some properties that not all programs set.
pub fn completeProperties(window: *const c.WWindow) void {
    const client = window.client_win;
    const hints = c.wGetHints(client);
    defer c.wfree(hints);

    var words: [*c][*c]u8 = null;
    var count: c_int = 0;
    const process = processOf(client);
    const command: ?Command = if (process > 0 and c.GetCommandForPid(process, &words, &count) != 0)
        .{ .words = words, .count = count }
    else
        null;
    defer if (command != null) c.wfree(@ptrCast(words));
    if (command) |known| known.give(client);

    for ([_]c.Window{ window.client_leader, window.group_id }) |leader| {
        if (leader == c.None) continue;
        const class = c.wGetText(leader, c.XA_WM_CLASS, c.XA_STRING, null);
        if (class != null) c.wfree(class) else c.wSetClass(leader, window.wm_instance, window.wm_class);

        const own_hints = c.wGetHints(leader);
        if (own_hints != null) c.wfree(own_hints) else if (hints != null) lead(leader, hints);

        if (command) |known| known.give(leader);
        // Tells us when it is destroyed
        _ = c.wListenToLeader(leader);
    }
}

const Command = struct {
    words: [*c][*c]u8,
    count: c_int,

    /// Unless it has one.
    fn give(command: Command, window: c.Window) void {
        const known = c.GetCommandForWindow(window);
        if (known != null) c.wfree(known) else c.wSetCommand(window, command.words, command.count);
    }
};

/// It leads itself.
fn lead(leader: c.Window, hints: *c.XWMHints) void {
    hints.window_group = leader;
    hints.flags |= c.WindowGroupHint;
    c.wSetHints(leader, hints);
}

/// All windows of the same class get the same leader. Without a class, that of the window
/// itself counts.
pub fn share(window: *c.WWindow) void {
    const screen: *c.WScreen = window.screen_ptr;
    var class: [*c]u8 = null;
    var instance: [*c]u8 = null;
    _ = c.PropGetWMClass(window.main_window, &class, &instance);
    defer c.wfree(class);
    defer c.wfree(instance);
    if (class == null or class[0] == 0) {
        c.wfree(class);
        const has_own = window.wm_class != null and window.wm_class[0] != 0;
        class = c.wstrdup(if (has_own) window.wm_class else "default");
    }

    const name: [*:0]u8 = c.StrConcatDot(instance, class);
    const group = find(screen, name) orelse {
        const new = gpa.create(c.WFakeGroupLeader) catch common.oom();
        new.* = .{
            .identifier = name,
            .leader = create(screen, window.main_window, instance, class),
            .origLeader = c.None,
            .retainCount = 0,
        };
        c.WMAddToArray(screen.fakeGroupLeaders, new);
        return join(new, window);
    };
    c.wfree(name);
    if (group.retainCount == 0) group.leader = create(screen, window.main_window, instance, class);
    join(group, window);
}

fn find(screen: *const c.WScreen, name: [*:0]const u8) ?*c.WFakeGroupLeader {
    const groups = screen.fakeGroupLeaders;
    for (0..@intCast(c.WMGetArrayItemCount(groups))) |i| {
        const group: *c.WFakeGroupLeader = @ptrCast(@alignCast(c.WMGetFromArray(groups, @intCast(i))));
        if (std.mem.orderZ(u8, group.identifier, name) == .eq) return group;
    }
    return null;
}

fn join(group: *c.WFakeGroupLeader, window: *c.WWindow) void {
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
fn create(screen: *const c.WScreen, original: c.Window, instance: [*c]u8, class: [*c]u8) c.Window {
    const leader = c.wCreateFakeLeader(screen);
    c.wSetClass(leader, instance, class);

    var none = std.mem.zeroes(c.XWMHints);
    const hints = c.wGetHints(original);
    defer c.wfree(hints);
    lead(leader, if (hints != null) hints else &none);

    var words: [*c][*c]u8 = null;
    var count: c_int = 0;
    if (c.wGetCommand(original, &words, &count) != 0 and count > 0) {
        c.wSetCommand(leader, words, count);
        c.wFreeStrings(words);
    }
    return leader;
}

pub fn leave(window: *c.WWindow) void {
    const group: *c.WFakeGroupLeader = window.fake_group orelse return;
    if (group.retainCount <= 0) return;
    group.retainCount -= 1;
    if (group.retainCount != 0 or group.leader == c.None) return;
    c.wDestroyFakeLeader(group.leader);
    group.leader = c.None;
    group.origLeader = c.None;
    c.wSendRequests();
}
