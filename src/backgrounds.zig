//! Speaks to wmsetbg, which shows the backgrounds if the workspaces have different ones.

const std = @import("std");
const common = @import("common.zig");
const loop = @import("loop.zig");
const main = @import("main.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const workspaces = @import("workspace.zig");
const workspacesets = @import("workspacesets.zig");
const xinerama = @import("xinerama.zig");
const cast = common.cast;
const tr = common.tr;
const c = common.c;
const gpa = common.gpa;

/// Starts a wmsetbg that sets the background of the current workspace.
pub fn start_bg_helper(screen: *screens.Screen) bool {
    var ends: [2]c_int = undefined;
    if (std.c.pipe(&ends) < 0) {
        failed("pipe()");
        return false;
    }
    const pid = std.c.fork();
    if (pid < 0) {
        failed("fork()");
        for (ends) |end| _ = std.c.close(end);
        return false;
    }
    if (pid == 0) {
        _ = std.c.close(ends[1]);
        become(screen, ends[0]);
    }
    _ = std.c.close(ends[0]);
    if (std.c.fcntl(ends[1], std.c.F.SETFD, @as(c_int, std.c.FD_CLOEXEC)) < 0)
        common.warning(@src(), tr("could not set close-on-exec flag for bg_helper's communication file handle (%s)"), .{reason()});

    screen.helper_fd = ends[1];
    screen.helper_pid = pid;
    screen.flags.backimage_helper_launched = true;
    loop.wAddDeathHandler(pid, ended, screen);
    return true;
}

fn become(screen: *screens.Screen, input: c_int) noreturn {
    main.SetupEnvironment(screen);
    _ = std.c.close(std.c.STDIN_FILENO);
    if (std.c.dup2(input, std.c.STDIN_FILENO) < 0) {
        failed("dup2()");
        c.exit(1);
    }
    _ = std.c.close(input);

    const dither = if (preferences.no_dithering) "-m" else "-d";
    const arguments: [:null]const ?[*:0]const u8 = if (preferences.smooth_workspace_back)
        &.{ "wmsetbg", "-helper", "-S", dither }
    else
        &.{ "wmsetbg", "-helper", dither };
    _ = execvp("wmsetbg", arguments);
    common.err(@src(), tr("could not execute \"%s\": %s"), .{ "wmsetbg", reason() });
    c.exit(1);
}

extern "c" fn execvp(file: [*:0]const u8, arguments: [*:null]const ?[*:0]const u8) c_int;

fn failed(function: [*:0]const u8) void {
    common.err(@src(), tr("%s failed, can't set workspace specific background image (%s)"), .{ function, reason() });
}

fn reason() [*:0]const u8 {
    return c.strerror(std.c._errno().*);
}

/// Shows the background of the visible workspace, on each monitor if there are several.
pub fn show(screen: *screens.Screen) void {
    if (!screen.flags.backimage_helper_launched) return;
    tellMonitors(screen);
    if (!workspacesets.areSeveral(screen)) return SendHelperMessage(screen, 'C', workspaces.active(screen) + 1, null);

    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    for (0..xinerama.known(screen).len) |head| {
        text.print(gpa, "{d} ", .{workspacesets.ofHead(screen, @intCast(head)).current + 1}) catch common.oom();
    }
    text.append(gpa, 0) catch common.oom();
    SendHelperMessage(screen, 'V', -1, @ptrCast(text.items.ptr));
}

/// The helper only knows the monitors that were there when it started.
pub fn tellMonitors(screen: *screens.Screen) void {
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    text.print(gpa, "{d} {d}", .{ screen.scr_width, screen.scr_height }) catch common.oom();
    for (xinerama.known(screen)) |monitor| {
        text.print(gpa, " {d} {d} {d} {d}", .{ monitor.pos.x, monitor.pos.y, monitor.size.width, monitor.size.height }) catch common.oom();
    }
    text.append(gpa, 0) catch common.oom();
    SendHelperMessage(screen, 'M', -1, @ptrCast(text.items.ptr));
}

/// It ends when it has done everything it was told before. Another one can start at once.
pub fn stop_bg_helper(screen: *screens.Screen) void {
    if (!screen.flags.backimage_helper_launched) return;
    SendHelperMessage(screen, 'K', 0, null);
    forget(screen);
}

fn ended(pid: c.pid_t, _: c_uint, data: ?*anyopaque) callconv(.c) void {
    const screen: *screens.Screen = @ptrCast(@alignCast(data));
    // It may be one that was told to stop
    if (pid == screen.helper_pid) forget(screen);
}

fn forget(screen: *screens.Screen) void {
    _ = std.c.close(screen.helper_fd);
    screen.helper_fd = 0;
    screen.helper_pid = 0;
    screen.flags.backimage_helper_launched = false;
}

/// The kinds are explained in util/wmsetbg/helper.zig. A workspace below 0 is not sent.
pub fn SendHelperMessage(screen: *screens.Screen, kind: u8, workspace: c_int, text: ?[*:0]const u8) void {
    if (!screen.flags.backimage_helper_launched) return;
    const parameter = if (text) |string| std.mem.span(string) else "";
    const length = 1 + (if (workspace >= 0) digits else 0) + parameter.len;
    if (length > 9999) {
        common.warning(@src(), tr("message to background image helper is too long"), .{});
        return;
    }

    var message: std.ArrayList(u8) = .empty;
    defer message.deinit(gpa);
    write(&message, length);
    message.append(gpa, kind) catch common.oom();
    if (workspace >= 0) write(&message, cast(usize, workspace));
    message.appendSlice(gpa, parameter) catch common.oom();
    if (std.c.write(screen.helper_fd, message.items.ptr, message.items.len) < 0)
        common.err(@src(), tr("could not send message to background image helper"), .{});
}

const digits: usize = 4;

/// What comes after the fourth digit is lost. There are not so many workspaces.
fn write(message: *std.ArrayList(u8), number: usize) void {
    const start = message.items.len;
    message.print(gpa, "{d: >4}", .{number}) catch common.oom();
    message.shrinkRetainingCapacity(start + digits);
}
