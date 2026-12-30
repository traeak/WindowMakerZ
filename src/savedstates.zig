//! What is known about windows before they appear: from the last session, or from before
//! a restart.

const std = @import("std");
const common = @import("common.zig");
const cores = @import("x11/window.zig");
const global = @import("global.zig");
const names = @import("names.zig");
const properties = @import("x11/properties.zig");
const window_zig = @import("window.zig");
const windowlist = @import("windowlist.zig");
const c = common.c;
const gpa = common.gpa;

/// What is kept of a window.
pub const State = extern struct {
    workspace: c_int = 0,
    miniaturized: c_int = 0,
    maximized: c_int = 0,
    shaded: c_int = 0,
    hidden: c_int = 0,
    /// The original geometry, if it is maximized.
    x: c_int = 0,
    y: c_int = 0,
    w: c_uint = 0,
    h: c_uint = 0,
    /// One bit for each number.
    window_shortcuts: c_uint = 0,
    mark_key: [*c]u8 = null,
};

/// For the windows of one program that was started again.
pub const Saved = struct {
    /// Null if that was not known.
    instance: ?[*:0]u8,
    class: ?[*:0]u8,
    command: ?[*:0]u8,
    process: c.pid_t,
    state: *State,
    next: ?*Saved,

    fn destroy(saved: *Saved) void {
        common.free(saved.instance);
        common.free(saved.class);
        common.free(saved.command);
        common.free(saved.state.mark_key);
        common.free(saved.state);
        gpa.destroy(saved);
    }
};

/// The newest one first.
var first: ?*Saved = null;

/// Copies the texts and takes the state, which free() can free.
pub fn wWindowAddSavedState(instance: ?[*:0]const u8, class: ?[*:0]const u8, command: ?[*:0]const u8, process: c.pid_t, state: *State) void {
    const saved = gpa.create(Saved) catch common.oom();
    saved.* = .{
        .instance = copy(instance),
        .class = copy(class),
        .command = copy(command),
        .process = process,
        .state = state,
        .next = first,
    };
    first = saved;
}

fn copy(text: ?[*:0]const u8) ?[*:0]u8 {
    return if (text) |known| common.copyText(known) else null;
}

/// The one for a window with this command and this class, or null.
pub fn find(window: c.Window) ?*Saved {
    if (first == null) return null;
    const command = names.GetCommandForWindow(window) orelse return null;
    defer common.free(command);
    var class: [*c]u8 = null;
    var instance: [*c]u8 = null;
    const has_class = properties.PropGetWMClass(window, &class, &instance) != 0;
    defer common.free(class);
    defer common.free(instance);
    if (!has_class) return null;

    var next = first;
    while (next) |saved| : (next = saved.next) {
        // The leader may have another class
        if (saved.instance != null and names.WMStrEqual(instance, saved.instance) == 0) continue;
        if (saved.class != null and names.WMStrEqual(class, saved.class) == 0) continue;
        if (names.WMStrEqual(command, saved.command) != 0) return saved;
    }
    return null;
}

pub fn remove(unwanted: *Saved) void {
    var link = &first;
    while (link.*) |saved| : (link = &saved.next) {
        if (saved != unwanted) continue;
        link.* = saved.next;
        return saved.destroy();
    }
}

/// The program has ended.
pub fn forgetProcess(process: c.pid_t) void {
    var next = first;
    while (next) |saved| : (next = saved.next) {
        if (saved.process == process) return remove(saved);
    }
}

// Properties, for a restart of the window manager

/// Free the mark with free().
pub fn beforeRestart(window: c.Window) ?State {
    const atoms = &global.atom.wmaker;
    const data = properties.wTakeNumbers(window, atoms.state, atoms.state, 10, null) orelse return null;
    defer common.free(data);
    var state: State = .{
        .workspace = @truncate(data[0]),
        .miniaturized = @truncate(data[1]),
        .shaded = @truncate(data[2]),
        .hidden = @truncate(data[3]),
        .maximized = @truncate(data[4]),
        .x = @truncate(data[5]),
        .y = @truncate(data[6]),
        .w = @truncate(@as(c_ulong, @bitCast(data[7]))),
        .h = @truncate(@as(c_ulong, @bitCast(data[8]))),
        .window_shortcuts = @truncate(@as(c_ulong, @bitCast(data[9]))),
        .mark_key = properties.wTakeText(window, atoms.mark_key, c.XA_STRING, null),
    };
    if (state.mark_key != null and state.mark_key[0] == 0) {
        common.free(state.mark_key);
        state.mark_key = null;
    }
    return state;
}

pub fn wWindowSaveState(window: *const window_zig.Window) void {
    const atoms = &global.atom.wmaker;
    const flags = &window.flags;
    const core: *const cores.Core = window.frame.?.core;
    const old = &window.old_geometry;
    const own_size = flags.maximized == 0;
    var shortcuts: c_long = 0;
    for (window.screen_ptr.*.shortcutWindows, 0..) |windows, i| {
        if (windowlist.has(windows, window)) shortcuts |= @as(c_long, 1) << @intCast(i);
    }
    const data = [10]c_long{
        window.frame.?.workspace,
        @intFromBool(flags.miniaturized),
        @intFromBool(flags.shaded),
        @intFromBool(flags.hidden),
        flags.maximized,
        if (own_size) window.frame_x else old.x,
        if (own_size) window.frame_y else old.y,
        if (own_size) core.width else old.width,
        if (own_size) core.height else old.height,
        shortcuts,
    };
    properties.wSetNumbers(window.client_win, atoms.state, atoms.state, &data, data.len);

    const mark: ?[*:0]const u8 = window.mark_key_label;
    if (mark) |label| {
        properties.wSetText(window.client_win, atoms.mark_key, c.XA_STRING, label, @intCast(std.mem.len(label)));
    } else {
        properties.wDeleteProperty(window.client_win, atoms.mark_key);
    }
}
