//! What is known about windows before they appear: from the last session, or from before
//! a restart.

const std = @import("std");
const common = @import("common.zig");
const cores = @import("x11/window.zig");
const Directions = @import("directions.zig").Directions;
const global = @import("global.zig");
const names = @import("names.zig");
const properties = @import("x11/properties.zig");
const Window = @import("window.zig").Window;
const windowlist = @import("windowlist.zig");
const c = common.c;
const gpa = common.gpa;

/// What is kept of a window.
pub const State = struct {
    /// Negative if that is not known.
    workspace: c_int = -1,
    miniaturized: bool = false,
    shaded: bool = false,
    hidden: bool = false,
    /// Null if that is not known.
    maximized: ?Directions = null,
    /// The original one, if it is maximized. Null if that is not known.
    place: ?Window.Place = null,
    /// One bit for each number.
    window_shortcuts: c_uint = 0,
    mark_key: ?[*:0]u8 = null,

    pub fn free(state: State) void {
        common.free(state.mark_key);
    }
};

/// For the windows of one program that was started again.
pub const Saved = struct {
    /// Null if that was not known.
    instance: ?[*:0]u8,
    class: ?[*:0]u8,
    command: ?[*:0]u8,
    process: c.pid_t,
    state: State,
    next: ?*Saved,

    /// The leader may have another class.
    fn isOf(saved: *const Saved, instance: ?[*:0]const u8, class: ?[*:0]const u8) bool {
        if (saved.instance != null and !names.WMStrEqual(instance, saved.instance)) return false;
        return saved.class == null or names.WMStrEqual(class, saved.class);
    }

    fn destroy(saved: *Saved) void {
        common.free(saved.instance);
        common.free(saved.class);
        common.free(saved.command);
        saved.state.free();
        gpa.destroy(saved);
    }
};

/// The newest one first.
var first: ?*Saved = null;

/// Copies the texts and takes the state.
pub fn wWindowAddSavedState(instance: ?[*:0]const u8, class: ?[*:0]const u8, command: ?[*:0]const u8, process: c.pid_t, state: State) void {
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

/// The one for a window of this class, or null. `leader` has its command. The process is 0
/// if it is not known.
pub fn find(leader: c.Window, process: c.pid_t) ?*Saved {
    if (first == null) return null;
    const name = properties.PropGetWMClass(leader);
    defer name.free();
    if (!name.is_known) return null;

    // Some programs change the command that they tell us: xterm writes /usr/bin/xterm for
    // /bin/xterm
    var next = first;
    while (next) |saved| : (next = saved.next) {
        if (process > 0 and saved.process == process and saved.isOf(name.instance, name.class)) return saved;
    }

    // The process that we started may have started another one
    const command = names.GetCommandForWindow(leader) orelse return null;
    defer common.free(command);
    next = first;
    while (next) |saved| : (next = saved.next) {
        if (saved.isOf(name.instance, name.class) and names.WMStrEqual(command, saved.command)) return saved;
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

/// The workspace is gone, and those behind it have other numbers now.
pub fn renumber(gone: c_int) void {
    var next = first;
    while (next) |saved| : (next = saved.next) {
        const number = &saved.state.workspace;
        if (number.* == gone) number.* = -1 else if (number.* > gone) number.* -= 1;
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

/// For free().
pub fn beforeRestart(window: c.Window) ?State {
    const atoms = &global.atom.wmaker;
    const data = properties.wTakeNumbers(window, atoms.state, atoms.state, 10, null) orelse return null;
    defer common.free(data);
    var state: State = .{
        .workspace = @truncate(data[0]),
        .miniaturized = isSet(data[1]),
        .shaded = isSet(data[2]),
        .hidden = isSet(data[3]),
        .maximized = .fromNumber(@truncate(data[4])),
        .place = .{
            .x = @truncate(data[5]),
            .y = @truncate(data[6]),
            .width = @truncate(@as(c_ulong, @bitCast(data[7]))),
            .height = @truncate(@as(c_ulong, @bitCast(data[8]))),
        },
        .window_shortcuts = @truncate(@as(c_ulong, @bitCast(data[9]))),
        .mark_key = properties.wTakeText(window, atoms.mark_key, c.XA_STRING, null),
    };
    if (state.mark_key) |label| if (label[0] == 0) {
        common.free(label);
        state.mark_key = null;
    };
    return state;
}

/// Only 32 bits of a number count.
fn isSet(number: c_long) bool {
    return @as(c_int, @truncate(number)) != 0;
}

pub fn wWindowSaveState(window: *const Window) void {
    const atoms = &global.atom.wmaker;
    const flags = &window.flags;
    const core: *const cores.Core = window.frame.?.core;
    const old = &window.old_geometry;
    const own_size = !flags.maximized.any();
    var shortcuts: c_long = 0;
    for (window.screen_ptr.shortcutWindows, 0..) |windows, i| {
        if (windowlist.has(windows, window)) shortcuts |= @as(c_long, 1) << @intCast(i);
    }
    const data = [10]c_long{
        window.frame.?.workspace,
        @intFromBool(flags.miniaturized),
        @intFromBool(flags.shaded),
        @intFromBool(flags.hidden),
        flags.maximized.toNumber(),
        if (own_size) window.frame_x else old.x,
        if (own_size) window.frame_y else old.y,
        if (own_size) core.width else old.width,
        if (own_size) core.height else old.height,
        shortcuts,
    };
    properties.wSetNumbers(window.client_win, atoms.state, atoms.state, &data, data.len);

    if (window.mark_key_label) |label| {
        properties.wSetText(window.client_win, atoms.mark_key, c.XA_STRING, label, @intCast(std.mem.len(label)));
    } else {
        properties.wDeleteProperty(window.client_win, atoms.mark_key);
    }
}
