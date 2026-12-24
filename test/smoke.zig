//! Drives a window manager as an ordinary X client inside a private Xvfb and
//! checks what it does to our windows. Knows nothing about the implementation,
//! so the same binary can compare the C and the Zig versions:
//!
//!     wmaker-smoke <path to wmaker> <scratch directory>
//!
//! Xvfb is taken from $XVFB, or else from $PATH. The window manager gets its
//! own home below the scratch directory and never sees the real one.

const std = @import("std");
const c = @import("c");
const Io = std.Io;

const screen_w = 1024;
const screen_h = 768;
const timeout_ms = 5000;

const icccm_normal = 1;
const icccm_iconic = 3;

const wm_state =
    \\{
    \\  Dock = { Applications = (); Position = "-64,0"; Lowered = No; };
    \\  Workspaces = ( { Name = "Main"; }, { Name = "Second"; } );
    \\}
;

var io: Io = undefined;
var conn: *c.xcb_connection_t = undefined;
var root: c.xcb_window_t = 0;
var wmaker: []const u8 = "";
var home: []const u8 = "";
var env: std.process.Environ.Map = undefined;
var wm_pid: c.pid_t = 0;
var wm_reaped = false;
var delete_requested: c.xcb_window_t = 0;

const Rect = struct { x: i32, y: i32, w: i32, h: i32 };

fn check(ok: bool, comptime what: []const u8) !void {
    if (ok) return;
    std.debug.print("  failed: {s}\n", .{what});
    return error.CheckFailed;
}

fn wmAlive() bool {
    if (wm_reaped) return false;
    var status: c_int = 0;
    if (c.waitpid(wm_pid, &status, c.WNOHANG) == wm_pid) {
        wm_reaped = true;
        std.debug.print("  window manager exited, wait status 0x{x}\n", .{status});
    }
    return !wm_reaped;
}

fn sleepMs(ms: i64) void {
    io.sleep(.fromMilliseconds(ms), .awake) catch {};
}

/// Reads all pending events; we are only interested in WM_DELETE_WINDOW.
fn drain() void {
    while (c.xcb_poll_for_event(conn)) |ev| {
        defer c.free(ev);
        if (ev.*.response_type & 0x7f != c.XCB_CLIENT_MESSAGE) continue;
        const msg: *const c.xcb_client_message_event_t = @ptrCast(@alignCast(ev));
        if (msg.data.data32[0] == atom("WM_DELETE_WINDOW")) delete_requested = msg.window;
    }
}

/// Polls until predicate(args) holds.
fn waitFor(comptime what: []const u8, predicate: anytype, args: anytype) !void {
    var waited: i64 = 0;
    while (waited < timeout_ms) : (waited += 20) {
        _ = c.xcb_flush(conn);
        drain();
        if (@call(.auto, predicate, args)) return;
        try check(wmAlive(), what ++ " (window manager died)");
        sleepMs(20);
    }
    std.debug.print("  timeout: {s}\n", .{what});
    return error.Timeout;
}

fn atom(name: []const u8) c.xcb_atom_t {
    const reply = c.xcb_intern_atom_reply(conn, c.xcb_intern_atom(conn, 0, @intCast(name.len), name.ptr), null) orelse return 0;
    defer c.free(reply);
    return reply.*.atom;
}

/// Reads a property of 32 bit items into buf.
fn property(win: c.xcb_window_t, name: []const u8, buf: []u32) []u32 {
    const cookie = c.xcb_get_property(conn, 0, win, atom(name), c.XCB_ATOM_ANY, 0, @intCast(buf.len));
    const reply = c.xcb_get_property_reply(conn, cookie, null) orelse return buf[0..0];
    defer c.free(reply);
    if (reply.*.format != 32) return buf[0..0];
    const n = @min(reply.*.value_len, buf.len);
    const value: [*]const u32 = @ptrCast(@alignCast(c.xcb_get_property_value(reply).?));
    @memcpy(buf[0..n], value[0..n]);
    return buf[0..n];
}

fn textIs(win: c.xcb_window_t, name: []const u8, text: []const u8) bool {
    const reply = c.xcb_get_property_reply(conn, c.xcb_get_property(conn, 0, win, atom(name), c.XCB_ATOM_ANY, 0, 1024), null) orelse return false;
    defer c.free(reply);
    if (reply.*.format != 8) return false;
    const value: [*]const u8 = @ptrCast(c.xcb_get_property_value(reply).?);
    return std.mem.eql(u8, value[0..reply.*.value_len], text);
}

fn firstIs(win: c.xcb_window_t, name: []const u8, value: u32) bool {
    var buf: [1]u32 = undefined;
    const got = property(win, name, &buf);
    return got.len == 1 and got[0] == value;
}

fn contains(win: c.xcb_window_t, name: []const u8, value: u32) bool {
    var buf: [256]u32 = undefined;
    return std.mem.indexOfScalar(u32, property(win, name, &buf), value) != null;
}

fn hasState(win: c.xcb_window_t, state: []const u8, wanted: bool) bool {
    return contains(win, "_NET_WM_STATE", atom(state)) == wanted;
}

fn viewable(win: c.xcb_window_t, wanted: bool) bool {
    const reply = c.xcb_get_window_attributes_reply(conn, c.xcb_get_window_attributes(conn, win), null) orelse return false;
    defer c.free(reply);
    return (reply.*.map_state == c.XCB_MAP_STATE_VIEWABLE) == wanted;
}

fn parent(win: c.xcb_window_t) c.xcb_window_t {
    const reply = c.xcb_query_tree_reply(conn, c.xcb_query_tree(conn, win), null) orelse return 0;
    defer c.free(reply);
    return reply.*.parent;
}

/// The child of the root window that win lives in.
fn frame(win: c.xcb_window_t) c.xcb_window_t {
    var w = win;
    while (true) {
        const p = parent(w);
        if (p == root or p == 0) return w;
        w = p;
    }
}

/// Size of the window, and the position of its outer corner on the screen.
fn rect(win: c.xcb_window_t) Rect {
    const none: Rect = .{ .x = -1, .y = -1, .w = -1, .h = -1 };
    const geo = c.xcb_get_geometry_reply(conn, c.xcb_get_geometry(conn, win), null) orelse return none;
    defer c.free(geo);
    const pos = c.xcb_translate_coordinates_reply(conn, c.xcb_translate_coordinates(conn, win, root, 0, 0), null) orelse return none;
    defer c.free(pos);
    // Coordinates are relative to the inside of the border
    const border: i32 = geo.*.border_width;
    return .{ .x = pos.*.dst_x - border, .y = pos.*.dst_y - border, .w = geo.*.width, .h = geo.*.height };
}

fn rectIs(win: c.xcb_window_t, wanted: Rect) bool {
    return std.meta.eql(rect(win), wanted);
}

fn sizeIs(win: c.xcb_window_t, w: i32, h: i32) bool {
    const r = rect(win);
    return r.w == w and r.h == h;
}

/// Sends a client message to the root window, as pagers do.
fn message(win: c.xcb_window_t, name: []const u8, data: [5]u32) void {
    var ev = std.mem.zeroes(c.xcb_client_message_event_t);
    ev.response_type = c.XCB_CLIENT_MESSAGE;
    ev.format = 32;
    ev.window = win;
    ev.type = atom(name);
    ev.data.data32 = data;
    const mask = c.XCB_EVENT_MASK_SUBSTRUCTURE_REDIRECT | c.XCB_EVENT_MASK_SUBSTRUCTURE_NOTIFY;
    _ = c.xcb_send_event(conn, 0, root, mask, @ptrCast(&ev));
}

fn setState(win: c.xcb_window_t, on: bool, first: []const u8, second: ?[]const u8) void {
    message(win, "_NET_WM_STATE", .{ @intFromBool(on), atom(first), if (second) |s| atom(s) else 0, 2, 0 });
}

fn setText(win: c.xcb_window_t, prop: c.xcb_atom_t, text: []const u8) void {
    _ = c.xcb_change_property(conn, c.XCB_PROP_MODE_REPLACE, win, prop, c.XCB_ATOM_STRING, 8, @intCast(text.len), text.ptr);
}

fn createWindow(w: u16, h: u16) c.xcb_window_t {
    const win = c.xcb_generate_id(conn);
    const setup_root = c.xcb_setup_roots_iterator(c.xcb_get_setup(conn)).data;
    const values = [_]u32{ setup_root.*.white_pixel, c.XCB_EVENT_MASK_STRUCTURE_NOTIFY };
    _ = c.xcb_create_window(conn, c.XCB_COPY_FROM_PARENT, win, root, 0, 0, w, h, 0, c.XCB_WINDOW_CLASS_INPUT_OUTPUT, setup_root.*.root_visual, c.XCB_CW_BACK_PIXEL | c.XCB_CW_EVENT_MASK, &values);
    setText(win, c.XCB_ATOM_WM_NAME, "smoke");
    setText(win, c.XCB_ATOM_WM_CLASS, "smoke\x00Smoke\x00");
    const protocols = [_]u32{atom("WM_DELETE_WINDOW")};
    _ = c.xcb_change_property(conn, c.XCB_PROP_MODE_REPLACE, win, atom("WM_PROTOCOLS"), c.XCB_ATOM_ATOM, 32, 1, &protocols);
    return win;
}

fn managed(win: c.xcb_window_t) bool {
    return firstIs(win, "WM_STATE", icccm_normal) and frame(win) != win and viewable(win, true) and contains(root, "_NET_CLIENT_LIST", win);
}

fn unmanaged(win: c.xcb_window_t) bool {
    return !contains(root, "_NET_CLIENT_LIST", win);
}

fn fakeInput(kind: u8, detail: u8, x: i32, y: i32) void {
    _ = c.xcb_test_fake_input(conn, kind, detail, c.XCB_CURRENT_TIME, root, @intCast(x), @intCast(y), 0);
    _ = c.xcb_flush(conn);
    sleepMs(20);
}

/// First keycode bound to Mod1, the default modifier of Window Maker.
fn mod1Keycode() u8 {
    const reply = c.xcb_get_modifier_mapping_reply(conn, c.xcb_get_modifier_mapping(conn), null) orelse return 0;
    defer c.free(reply);
    const per: usize = reply.*.keycodes_per_modifier;
    const codes = c.xcb_get_modifier_mapping_keycodes(reply);
    for (codes[c.XCB_MAP_INDEX_1 * per ..][0..per]) |code| if (code != 0) return code;
    return 0;
}

// The tests run in order and share the first window.

var main_win: c.xcb_window_t = 0;

fn wmReady() bool {
    var buf: [1]u32 = undefined;
    const got = property(root, "_NET_SUPPORTING_WM_CHECK", &buf);
    return got.len == 1 and firstIs(got[0], "_NET_SUPPORTING_WM_CHECK", got[0]);
}

fn testStartup() !void {
    try waitFor("_NET_SUPPORTING_WM_CHECK is set", wmReady, .{});
    try waitFor("both workspaces of WMState exist", firstIs, .{ root, "_NET_NUMBER_OF_DESKTOPS", 2 });
}

fn testMap() !void {
    main_win = createWindow(200, 150);
    _ = c.xcb_map_window(conn, main_win);
    try waitFor("window is framed and listed", managed, .{main_win});
    try check(sizeIs(main_win, 200, 150), "client keeps its size");
}

/// The home has the files where version 0.96 had them.
fn testMigration() !void {
    var dir = try Io.Dir.cwd().openDir(io, home, .{});
    defer dir.close(io);
    for ([_][]const u8{
        ".config/windowmaker/WindowMaker.json",
        ".config/windowmaker/Themes",
        ".local/state/windowmaker/WMState.json",
        "GNUstep/Defaults/WindowMaker",
    }) |path| dir.access(io, path, .{}) catch |err| {
        std.debug.print("  {s}: {t}\n", .{ path, err });
        return err;
    };
}

/// A change to the file has an effect on the windows that exist.
fn testReload() !void {
    const Border = struct {
        fn is(width: u16) bool {
            const reply = c.xcb_get_geometry_reply(conn, c.xcb_get_geometry(conn, frame(main_win)), null) orelse return false;
            defer c.free(reply);
            return reply.*.border_width == width;
        }
    };
    try waitFor("window has the default border", Border.is, .{1});
    // The second change comes at once, and may be in the same second
    try setBorder("5");
    try waitFor("window has the new border", Border.is, .{5});
    try setBorder("3");
    try waitFor("window has the last border", Border.is, .{3});
    // Signals must not keep it from noticing the next change
    _ = c.kill(wm_pid, c.SIGUSR2);
    sleepMs(100);
    _ = c.kill(wm_pid, c.SIGUSR2);
    try setBorder("2");
    try waitFor("window has the border set after the signals", Border.is, .{2});
    // Not behind the back of a drag, but right after it
    const r = rect(main_win);
    const key = mod1Keycode();
    fakeInput(c.XCB_MOTION_NOTIFY, 0, r.x + 100, r.y + 100);
    fakeInput(c.XCB_KEY_PRESS, key, 0, 0);
    fakeInput(c.XCB_BUTTON_PRESS, 1, 0, 0);
    fakeInput(c.XCB_MOTION_NOTIFY, 0, r.x + 120, r.y + 100);
    try setBorder("4");
    sleepMs(300);
    try check(Border.is(2), "the border stays during a drag");
    fakeInput(c.XCB_MOTION_NOTIFY, 0, r.x + 100, r.y + 100);
    fakeInput(c.XCB_BUTTON_RELEASE, 1, 0, 0);
    fakeInput(c.XCB_KEY_RELEASE, key, 0, 0);
    try waitFor("window has the border set during the drag", Border.is, .{4});
}

fn setBorder(width: []const u8) !void {
    var buf: [Io.Dir.max_path_bytes]u8 = undefined;
    const wdwrite = try std.fmt.bufPrint(&buf, "{s}/wdwrite", .{std.fs.path.dirname(wmaker) orelse "."});
    var child = try std.process.spawn(io, .{ .argv = &.{ wdwrite, "WindowMaker", "FrameBorderWidth", width }, .environ_map = &env });
    const term = try child.wait(io);
    try check(term == .exited and term.exited == 0, "wdwrite works");
}

/// The same process starts wmaker again. Nothing may happen to our windows.
fn testRestart() !void {
    // It may get the same window again, so that comparing them does not help
    const marker: u32 = 1;
    _ = c.xcb_change_property(conn, c.XCB_PROP_MODE_REPLACE, root, atom("_NET_SUPPORTING_WM_CHECK"), c.XCB_ATOM_WINDOW, 32, 1, &marker);
    _ = c.xcb_flush(conn);
    _ = c.kill(wm_pid, c.SIGUSR1);
    try waitFor("window manager started again", wmReady, .{});
    try waitFor("window is managed again", managed, .{main_win});
}

fn testConfigure() !void {
    const values = [_]u32{ 300, 200, 320, 240 };
    _ = c.xcb_configure_window(conn, main_win, c.XCB_CONFIG_WINDOW_X | c.XCB_CONFIG_WINDOW_Y | c.XCB_CONFIG_WINDOW_WIDTH | c.XCB_CONFIG_WINDOW_HEIGHT, &values);
    try waitFor("client resized itself", sizeIs, .{ main_win, 320, 240 });
    const f = rect(frame(main_win));
    const r = rect(main_win);
    try check(f.x == 300 and f.y == 200, "frame is where the client asked");
    try check(r.y > f.y and f.h > r.h, "there is a titlebar");
}

fn testDrag() !void {
    const before = rect(main_win);
    const key = mod1Keycode();
    try check(key != 0, "a key is bound to Mod1");
    const x = before.x + 100;
    const y = before.y + 100;
    fakeInput(c.XCB_MOTION_NOTIFY, 0, x, y);
    fakeInput(c.XCB_KEY_PRESS, key, 0, 0);
    fakeInput(c.XCB_BUTTON_PRESS, 1, 0, 0);
    var i: i32 = 1;
    while (i <= 10) : (i += 1) fakeInput(c.XCB_MOTION_NOTIFY, 0, x + 6 * i, y + 4 * i);
    fakeInput(c.XCB_BUTTON_RELEASE, 1, 0, 0);
    fakeInput(c.XCB_KEY_RELEASE, key, 0, 0);
    try waitFor("window followed the pointer", rectIs, .{ main_win, Rect{ .x = before.x + 60, .y = before.y + 40, .w = before.w, .h = before.h } });
}

fn testShade() !void {
    const before = rect(frame(main_win));
    setState(main_win, true, "_NET_WM_STATE_SHADED", null);
    try waitFor("window is shaded", hasState, .{ main_win, "_NET_WM_STATE_SHADED", true });
    const Shorter = struct {
        fn shorter(than: i32) bool {
            return rect(frame(main_win)).h < than;
        }
    };
    try waitFor("frame rolled up", Shorter.shorter, .{40});
    setState(main_win, false, "_NET_WM_STATE_SHADED", null);
    try waitFor("frame unrolled", rectIs, .{ frame(main_win), before });
}

fn testMaximize() !void {
    const before = rect(main_win);
    setState(main_win, true, "_NET_WM_STATE_MAXIMIZED_VERT", "_NET_WM_STATE_MAXIMIZED_HORZ");
    try waitFor("window is maximized", hasState, .{ main_win, "_NET_WM_STATE_MAXIMIZED_VERT", true });
    const Large = struct {
        fn large() bool {
            const r = rect(main_win);
            return r.w > screen_w * 3 / 4 and r.h > screen_h * 3 / 4;
        }
    };
    try waitFor("window fills the work area", Large.large, .{});
    setState(main_win, false, "_NET_WM_STATE_MAXIMIZED_VERT", "_NET_WM_STATE_MAXIMIZED_HORZ");
    try waitFor("geometry is restored", rectIs, .{ main_win, before });
}

fn testFullscreen() !void {
    const before = rect(main_win);
    setState(main_win, true, "_NET_WM_STATE_FULLSCREEN", null);
    try waitFor("client covers the screen", rectIs, .{ main_win, Rect{ .x = 0, .y = 0, .w = screen_w, .h = screen_h } });
    setState(main_win, false, "_NET_WM_STATE_FULLSCREEN", null);
    try waitFor("geometry is restored", rectIs, .{ main_win, before });
}

fn testMiniaturize() !void {
    message(main_win, "WM_CHANGE_STATE", .{ icccm_iconic, 0, 0, 0, 0 });
    try waitFor("WM_STATE is iconic", firstIs, .{ main_win, "WM_STATE", icccm_iconic });
    try waitFor("client is hidden", viewable, .{ main_win, false });
    message(main_win, "_NET_ACTIVE_WINDOW", .{ 2, 0, 0, 0, 0 });
    try waitFor("window is back", managed, .{main_win});
}

fn testWorkspaces() !void {
    message(root, "_NET_CURRENT_DESKTOP", .{ 1, 0, 0, 0, 0 });
    try waitFor("second workspace is current", firstIs, .{ root, "_NET_CURRENT_DESKTOP", 1 });
    try waitFor("window stays behind", viewable, .{ main_win, false });
    message(root, "_NET_CURRENT_DESKTOP", .{ 0, 0, 0, 0, 0 });
    try waitFor("first workspace is current", firstIs, .{ root, "_NET_CURRENT_DESKTOP", 0 });
    try waitFor("window is visible again", viewable, .{ main_win, true });

    // As a pager does it. That the blanks go shows that the window manager took the names
    const names = "  Mail  \x00Web\x00";
    _ = c.xcb_change_property(conn, c.XCB_PROP_MODE_REPLACE, root, atom("_NET_DESKTOP_NAMES"), atom("UTF8_STRING"), 8, names.len, names);
    try waitFor("workspaces have new names", textIs, .{ root, "_NET_DESKTOP_NAMES", "Mail\x00Web\x00" });
}

fn testFocus() !void {
    const other = createWindow(100, 100);
    _ = c.xcb_map_window(conn, other);
    try waitFor("second window is framed", managed, .{other});
    message(other, "_NET_ACTIVE_WINDOW", .{ 2, 0, 0, 0, 0 });
    try waitFor("second window is active", firstIs, .{ root, "_NET_ACTIVE_WINDOW", other });
    message(main_win, "_NET_ACTIVE_WINDOW", .{ 2, 0, 0, 0, 0 });
    try waitFor("first window is active", firstIs, .{ root, "_NET_ACTIVE_WINDOW", main_win });
    _ = c.xcb_destroy_window(conn, other);
    try waitFor("destroyed window is forgotten", unmanaged, .{other});
}

/// Windows that vanish while being managed: every request can fail.
fn testRaces() !void {
    var last: c.xcb_window_t = 0;
    for (0..50) |i| {
        last = createWindow(80, 60);
        _ = c.xcb_map_window(conn, last);
        _ = c.xcb_flush(conn);
        if (i % 3 != 0) sleepMs(@intCast(i % 7));
        _ = c.xcb_destroy_window(conn, last);
    }
    const probe = createWindow(90, 70);
    _ = c.xcb_map_window(conn, probe);
    try waitFor("windows are still managed", managed, .{probe});
    try waitFor("vanished window is forgotten", unmanaged, .{last});
    _ = c.xcb_destroy_window(conn, probe);
    try waitFor("probe is forgotten", unmanaged, .{probe});
}

fn testClose() !void {
    message(main_win, "_NET_CLOSE_WINDOW", .{ 0, 2, 0, 0, 0 });
    const Asked = struct {
        fn asked() bool {
            return delete_requested == main_win;
        }
    };
    try waitFor("WM_DELETE_WINDOW arrives", Asked.asked, .{});
    _ = c.xcb_destroy_window(conn, main_win);
    try waitFor("closed window is forgotten", unmanaged, .{main_win});
}

/// Asks it to leave while it moves a window and has a lot to do.
fn testExit() !void {
    const win = createWindow(200, 150);
    _ = c.xcb_map_window(conn, win);
    try waitFor("window is managed", managed, .{win});
    var buf: [Io.Dir.max_path_bytes]u8 = undefined;
    const state = try std.fmt.bufPrint(&buf, "{s}/.local/state/windowmaker/WMState.json", .{home});
    Io.Dir.cwd().deleteFile(io, state) catch {};

    const r = rect(win);
    fakeInput(c.XCB_MOTION_NOTIFY, 0, r.x + 50, r.y + 50);
    fakeInput(c.XCB_KEY_PRESS, mod1Keycode(), 0, 0);
    fakeInput(c.XCB_BUTTON_PRESS, 1, 0, 0);
    for (0..200) |i| {
        _ = c.xcb_test_fake_input(conn, c.XCB_MOTION_NOTIFY, 0, c.XCB_CURRENT_TIME, root, @intCast(r.x + 50 + @as(i32, @intCast(i % 90))), @intCast(r.y + 60), 0);
        setText(win, c.XCB_ATOM_WM_NAME, if (i % 2 == 0) "a" else "b");
        if (i == 150) {
            _ = c.xcb_flush(conn);
            _ = c.kill(wm_pid, c.SIGTERM);
        }
    }
    _ = c.xcb_flush(conn);

    var status: c_int = 0;
    var waited: i64 = 0;
    while (c.waitpid(wm_pid, &status, c.WNOHANG) != wm_pid) : (waited += 20) {
        if (waited >= timeout_ms) return check(false, "window manager exits on SIGTERM");
        sleepMs(20);
    }
    wm_reaped = true;
    // Low byte is the signal; the rest is the exit status
    if (status != 0) std.debug.print("  wait status 0x{x}\n", .{status});
    try check(status == 0, "exit status is 0");
    try check(parent(win) == root and viewable(win, true), "it gave the window back");
    try check(if (Io.Dir.cwd().access(io, state, .{})) true else |_| false, "it saved its state");
}

const tests = .{
    .{ "startup", testStartup },
    .{ "migration", testMigration },
    .{ "map", testMap },
    .{ "configure request", testConfigure },
    .{ "pointer drag", testDrag },
    .{ "shade", testShade },
    .{ "maximize", testMaximize },
    .{ "fullscreen", testFullscreen },
    .{ "miniaturize", testMiniaturize },
    .{ "reload", testReload },
    .{ "workspaces", testWorkspaces },
    .{ "focus", testFocus },
    .{ "vanishing windows", testRaces },
    .{ "restart", testRestart },
    .{ "close", testClose },
    .{ "exit", testExit },
};

pub fn main(init: std.process.Init) !void {
    io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 3) std.process.fatal("usage: {s} <wmaker> <scratch directory>", .{args[0]});
    wmaker = args[1];
    home = try std.fs.path.join(arena, &.{ args[2], "wmaker-smoke-home" });

    const cwd = Io.Dir.cwd();
    try cwd.deleteTree(io, home);
    try cwd.createDirPath(io, try std.fs.path.join(arena, &.{ home, "GNUstep/Library/WindowMaker/Themes" }));
    const defaults = try std.fs.path.join(arena, &.{ home, "GNUstep/Defaults" });
    try cwd.createDirPath(io, defaults);
    try cwd.writeFile(io, .{ .sub_path = try std.fs.path.join(arena, &.{ defaults, "WMState" }), .data = wm_state });
    // Without this file wmaker runs wmaker.inst
    try cwd.writeFile(io, .{ .sub_path = try std.fs.path.join(arena, &.{ defaults, "WindowMaker" }), .data = "{}\n" });

    // Xvfb picks a free display and tells us its number
    const xvfb = init.environ_map.get("XVFB") orelse "Xvfb";
    var server = std.process.spawn(io, .{
        .argv = &.{ xvfb, "-displayfd", "1", "-screen", "0", std.fmt.comptimePrint("{d}x{d}x24", .{ screen_w, screen_h }), "-nolisten", "tcp", "-noreset" },
        .stdout = .pipe,
        .stderr = .ignore,
    }) catch |err| std.process.fatal("cannot run {s}: {t} (install Xvfb or set XVFB)", .{ xvfb, err });
    defer server.kill(io);

    var buf: [32]u8 = undefined;
    var reader = server.stdout.?.reader(io, &buf);
    const number = reader.interface.takeDelimiterExclusive('\n') catch std.process.fatal("Xvfb did not start", .{});
    const display = try std.fmt.allocPrintSentinel(arena, ":{s}", .{number}, 0);

    conn = c.xcb_connect(display, null).?;
    if (c.xcb_connection_has_error(conn) != 0) std.process.fatal("cannot connect to {s}", .{display});
    root = c.xcb_setup_roots_iterator(c.xcb_get_setup(conn)).data.*.root;

    env = .init(arena);
    try env.put("HOME", home);
    try env.put("DISPLAY", display);
    try env.put("LC_ALL", "C");
    try env.put("PATH", try std.fmt.allocPrint(arena, "{s}:{s}", .{
        std.fs.path.dirname(wmaker) orelse ".",
        init.environ_map.get("PATH") orelse "/usr/bin:/bin",
    }));
    // --for-real skips the monitor process, which would restart after a crash
    const wm = try std.process.spawn(io, .{ .argv = &.{ wmaker, "--for-real" }, .environ_map = &env, .cwd = .{ .path = home } });
    wm_pid = wm.id.?;
    defer if (!wm_reaped) {
        _ = c.kill(wm_pid, c.SIGKILL);
        _ = c.waitpid(wm_pid, null, 0);
    };

    inline for (tests) |t| {
        t[1]() catch |err| {
            std.debug.print("FAIL {s}: {t}\n", .{ t[0], err });
            return error.SmokeTestFailed;
        };
        std.debug.print("ok   {s}\n", .{t[0]});
    }
}
