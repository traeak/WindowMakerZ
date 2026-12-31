//! Files that are dropped on an icon of the dock: XDND, version 3. The files go to
//! the drop command of the icon.
//!
//! The program that drags says what it has, then asks for each position whether we
//! would take it. After the drop we ask for the data, and say when we are done.

const std = @import("std");
const common = @import("../common.zig");
const display = @import("display.zig");
const docklaunch = @import("../docklaunch.zig");
const c = common.c;
const gpa = common.gpa;
const events = @import("events.zig");
const properties = @import("properties.zig");
const screens = @import("../screen.zig");
const startup = @import("../startup.zig");
const appicons = @import("../appicon.zig");
const icons = @import("../icon.zig");

const version = 3;

const Name = enum {
    XdndAware,
    XdndEnter,
    XdndLeave,
    XdndDrop,
    XdndPosition,
    XdndStatus,
    XdndActionCopy,
    XdndSelection,
    XdndFinished,
    XdndTypeList,
    /// Where the data goes
    _WINDOWMAKER_XDNDEXCHANGE,
    /// The only type that we can use
    @"text/uri-list",
};
var atoms: std.EnumArray(Name, c.Atom) = undefined;

/// What we are going to ask for, or None if the program has nothing for us.
var chosen: c.Atom = c.None;

/// At the start.
pub fn wPrepareDrops() void {
    for (std.enums.values(Name)) |name| atoms.set(name, c.XInternAtom(display.dpy, @tagName(name), c.False));
}

/// Lets programs drop something on the window.
pub fn wAllowDrops(window: c.Window) void {
    const number: c_long = version;
    _ = c.XChangeProperty(display.dpy, window, atoms.get(.XdndAware), c.XA_ATOM, 32, c.PropModeAppend, @ptrCast(&number), 1);
}

/// Whether the message was about something that is dragged.
pub fn wHandleDragMessage(message: *const events.Event) bool {
    const kind = message.message_type;
    const data = message.data.l;
    const source: c.Window = @bitCast(data[0]);
    if (kind == atoms.get(.XdndEnter)) {
        // Up to three types are in the message
        if (data[1] & 1 == 0) choose(data[2..5]) else chooseFromList(source);
    } else if (kind == atoms.get(.XdndDrop)) {
        if (chosen == c.None) {
            // It waits until it hears that we are done
            events.sendMessage(source, atoms.get(.XdndFinished), .{ @bitCast(message.window), 0, 0, 0, 0 });
        } else if (source == c.XGetSelectionOwner(display.dpy, atoms.get(.XdndSelection)))
            _ = c.XConvertSelection(display.dpy, atoms.get(.XdndSelection), chosen, atoms.get(._WINDOWMAKER_XDNDEXCHANGE), message.window, c.CurrentTime);
    } else if (kind == atoms.get(.XdndPosition)) {
        // We want to hear about each position, so there is no rectangle where the
        // answer stays the same
        const accept: c_long = if (chosen != c.None and accepts(message.window)) 1 else 0;
        events.sendMessage(source, atoms.get(.XdndStatus), .{ @bitCast(message.window), accept | 2, 0, 0, @bitCast(atoms.get(.XdndActionCopy)) });
    } else return kind == atoms.get(.XdndLeave);
    return true;
}

fn chooseFromList(source: c.Window) void {
    chosen = c.None;
    const types = properties.readNumbers(source, atoms.get(.XdndTypeList), c.XA_ATOM, 1, false) orelse {
        common.warning(@src(), common.tr("wXDNDGetTypeList failed = %ld"), .{atoms.get(.XdndTypeList)});
        return;
    };
    defer gpa.free(types);
    choose(types);
}

fn choose(types: []const c_long) void {
    const usable = atoms.get(.@"text/uri-list");
    chosen = if (std.mem.indexOfScalar(c_long, types, @bitCast(usable)) != null) usable else c.None;
}

fn accepts(window: c.Window) bool {
    const screen: *screens.Screen = startup.wScreenForWindow(window) orelse return false;
    const app: *const appicons.AppIcon = docklaunch.iconWith(screen, window) orelse return false;
    // The program in the icon may do it itself
    const icon: *const icons.Icon = app.icon;
    if (icon.icon_win != c.None) if (properties.readNumbers(icon.icon_win, atoms.get(.XdndAware), c.XA_ATOM, 1, false)) |versions| {
        gpa.free(versions);
        return false;
    };
    return app.dnd_command != null;
}

/// The data, or the news that there is none. Others ask for selections too.
pub fn receive(event: *const c.XSelectionEvent) void {
    if (event.selection != atoms.get(.XdndSelection)) return;
    const window = event.requestor;
    const source = c.XGetSelectionOwner(display.dpy, atoms.get(.XdndSelection));
    const text = properties.readText(window, atoms.get(._WINDOWMAKER_XDNDEXCHANGE), chosen, true);
    defer if (text) |bytes| gpa.free(bytes);
    events.sendMessage(source, atoms.get(.XdndFinished), .{ @bitCast(window), 0, 0, 0, 0 });

    const screen: *screens.Screen = startup.wScreenForWindow(window) orelse return;
    const files = quoteFiles(text orelse return) catch common.oom();
    defer gpa.free(files);
    if (files.len == 0) return;
    // For %d in the command
    screen.xdestring = files.ptr;
    docklaunch.receiveDrop(screen, window);
    screen.xdestring = null;
}

/// The files of a list of URIs, one on each line, as arguments of a command.
fn quoteFiles(list: []const u8) ![:0]u8 {
    var result: std.ArrayList(u8) = .empty;
    errdefer result.deinit(gpa);
    var name: std.ArrayList(u8) = .empty;
    defer name.deinit(gpa);
    var lines = std.mem.splitScalar(u8, std.mem.sliceTo(list, 0), '\n');
    while (lines.next()) |line| {
        const uri = std.mem.sliceTo(line, '\r');
        const prefix = "file://";
        if (!std.mem.startsWith(u8, uri, prefix)) continue;
        try result.appendSlice(gpa, " \"");
        name.clearRetainingCapacity();
        try appendDecoded(&name, uri[prefix.len..]);
        for (name.items) |character| {
            if (character == '"' or character == '\\') try result.append(gpa, '\\');
            try result.append(gpa, character);
        }
        try result.append(gpa, '"');
    }
    return result.toOwnedSliceSentinel(gpa, 0);
}

/// Stops to decode at the first mistake.
fn appendDecoded(result: *std.ArrayList(u8), encoded: []const u8) !void {
    var rest = encoded;
    while (std.mem.indexOfScalar(u8, rest, '%')) |start| {
        if (rest.len - start < 3) break;
        const byte = std.fmt.parseInt(u8, rest[start + 1 ..][0..2], 16) catch break;
        try result.appendSlice(gpa, rest[0..start]);
        // The end of a string in C
        if (byte == 0) return;
        try result.append(gpa, byte);
        rest = rest[start + 3 ..];
    }
    try result.appendSlice(gpa, rest);
}

test quoteFiles {
    const cases = [_][2][]const u8{
        .{ "", "" },
        .{ "file:///a", " \"/a\"" },
        .{ "file:///a%20b\r\nhttp://x\r\n\r\nfile:///%C3%A4\r\n", " \"/a b\" \"/\xc3\xa4\"" },
        .{ "file:///%41%zz%42\nfile://%4", " \"/A%zz%42\" \"%4\"" },
        .{ "file:///a%22b%5Cc%5C", " \"/a\\\"b\\\\c\\\\\"" },
        .{ "file:///a%00b\nfile:///c\x00file:///d", " \"/a\" \"/c\"" },
    };
    for (cases) |case| {
        const files = try quoteFiles(case[0]);
        defer gpa.free(files);
        try std.testing.expectEqualStrings(case[1], files);
    }
}
