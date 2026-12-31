//! The properties of windows: what programs tell about their windows, and what we
//! tell them. A property that has the wrong type or is too short counts as missing.
//!
//! Numbers, atoms and windows are `long` for Xlib, however many bits they have
//! on the way to the server. Free what the functions return with free().

const std = @import("std");
const common = @import("../common.zig");
const display = @import("display.zig");
const ewmh = @import("../ewmh.zig");
const global = @import("../global.zig");
const gnustep = @import("../gnustep.zig");
const screens = @import("../screen.zig");
const c = common.c;
const gpa = common.gpa;
const cast = common.cast;

/// The protocols that both the client and we understand.
pub const Protocols = struct {
    TAKE_FOCUS: bool = false,
    DELETE_WINDOW: bool = false,
    SAVE_YOURSELF: bool = false,
    /// Of GNUstep.
    MINIATURIZE_WINDOW: bool = false,
    /// Tells when it has drawn the new size.
    SYNC_REQUEST: bool = false,
    /// Shows that it does not hang.
    PING: bool = false,
};

const Property = struct {
    kind: c.Atom,
    value: union(enum) {
        text: [:0]u8,
        numbers: []c_long,
        /// 16 bits. Nothing that we need has them.
        other,
    },

    fn free(property: Property) void {
        switch (property.value) {
            .text => |text| gpa.free(text),
            .numbers => |numbers| gpa.free(numbers),
            .other => {},
        }
    }
};

/// The most that Xlib asks for, in units of 32 bits.
const everything = std.math.maxInt(c_int) / 4;

/// What we want to know about every new window.
const names_of_new_windows = [_][*:0]const u8{
    "WM_STATE",              "WM_NAME",               "WM_CLASS",
    "WM_HINTS",              "WM_NORMAL_HINTS",       "WM_PROTOCOLS",
    "WM_TRANSIENT_FOR",      "WM_CLIENT_LEADER",      "WM_COLORMAP_WINDOWS",
    "WM_COMMAND",            "_NET_WM_NAME",          "_NET_WM_PID",
    "_NET_WM_DESKTOP",       "_NET_WM_STATE",         "_NET_WM_WINDOW_TYPE",
    "_NET_WM_STRUT",         "_NET_WM_STRUT_PARTIAL", "_NET_WM_HANDLED_ICONS",
    "_NET_WM_ICON",          "_NET_WM_ICON_GEOMETRY", "_NET_WM_WINDOW_OPACITY",
    "_MOTIF_WM_HINTS",       "_GNUSTEP_WM_ATTR",      "_WINDOWMAKER_STATE",
    "_WINDOWMAKER_MARK_KEY", "_WINDOWMAKER_MENU",
};

/// The properties of one window, asked for all at once. Xlib can only ask for one and
/// wait, so this is done with xcb, over the same connection. It is only right as long
/// as no other program can change them: see wUngrabServer().
const Batch = struct {
    window: c.Window,
    names: [names_of_new_windows.len]c.Atom,
    questions: [names_of_new_windows.len]c.xcb_get_property_cookie_t,
    answers: [names_of_new_windows.len]Answer = @splat(.waiting),

    const Answer = union(enum) {
        waiting,
        /// We changed it since then
        outdated,
        missing,
        found: *c.xcb_get_property_reply_t,
    };

    fn indexOf(self: *const Batch, window: c.Window, name: c.Atom) ?usize {
        if (window != self.window) return null;
        return std.mem.findScalar(c.Atom, &self.names, name);
    }

    fn answer(self: *Batch, index: usize) Answer {
        if (self.answers[index] == .waiting) {
            // Without the error, if there is one, it would be handed to Xlib
            var failure: ?*c.xcb_generic_error_t = null;
            const reply: ?*c.xcb_get_property_reply_t = c.xcb_get_property_reply(c.XGetXCBConnection(display.dpy), self.questions[index], @ptrCast(&failure));
            if (failure) |f| std.c.free(f);
            self.answers[index] = if (reply) |found| .{ .found = found } else .missing;
        }
        return self.answers[index];
    }
};

var batch: ?Batch = null;

/// Xlib forgets some of them again, and would ask the server at every window.
var atoms_of_new_windows: ?[names_of_new_windows.len]c.Atom = null;

fn atomsOfNewWindows() [names_of_new_windows.len]c.Atom {
    if (atoms_of_new_windows == null) {
        var atoms: [names_of_new_windows.len]c.Atom = undefined;
        wAtoms(&names_of_new_windows, names_of_new_windows.len, &atoms);
        atoms_of_new_windows = atoms;
    }
    return atoms_of_new_windows.?;
}

/// Ask for all that we want to know about a new window. Nobody else may change it until
/// wForgetProperties(), so the server has to be grabbed.
pub fn wAskForProperties(window: c.Window) void {
    wForgetProperties();
    batch = .{ .window = window, .names = atomsOfNewWindows(), .questions = undefined };
    const new = &batch.?;
    const connection = c.XGetXCBConnection(display.dpy);
    for (new.names, &new.questions) |name, *question| {
        question.* = c.xcb_get_property(connection, 0, @intCast(window), @intCast(name), c.XCB_ATOM_ANY, 0, everything);
    }
}

pub fn wForgetProperties() void {
    const old = if (batch) |*b| b else return;
    for (0..old.answers.len) |i| {
        switch (old.answers[i]) {
            .waiting => c.xcb_discard_reply(c.XGetXCBConnection(display.dpy), old.questions[i].sequence),
            .found => |reply| std.c.free(reply),
            .outdated, .missing => {},
        }
    }
    batch = null;
}

/// We are about to change it ourselves.
fn changed(window: c.Window, name: c.Atom) void {
    const current = if (batch) |*b| b else return;
    const index = current.indexOf(window, name) orelse return;
    const answer = current.answer(index);
    if (answer == .found) std.c.free(answer.found);
    current.answers[index] = .outdated;
}

/// With `take`, the property is gone afterwards.
fn read(window: c.Window, name: c.Atom, wanted: c.Atom, take: bool) ?Property {
    if (batch) |*current| if (current.indexOf(window, name)) |index| {
        switch (current.answer(index)) {
            .waiting => unreachable,
            .outdated => {},
            .missing => return null,
            .found => |reply| {
                const property = decode(reply, wanted) orelse return null;
                if (take) wDeleteProperty(window, name);
                return property;
            },
        }
    };
    return readNow(window, name, wanted, take);
}

fn decode(reply: *const c.xcb_get_property_reply_t, wanted: c.Atom) ?Property {
    if (reply.type == c.None or (wanted != c.AnyPropertyType and wanted != reply.type)) return null;
    const count: usize = reply.value_len;
    const bytes: [*]const u8 = @ptrCast(c.xcb_get_property_value(reply));
    return .{
        .kind = reply.type,
        .value = switch (reply.format) {
            8 => .{ .text = gpa.dupeSentinel(u8, bytes[0..count], 0) catch common.oom() },
            32 => numbers: {
                const numbers = gpa.alloc(c_long, count) catch common.oom();
                // With their sign, like Xlib
                for (numbers, 0..) |*number, i| number.* = std.mem.readInt(i32, bytes[i * 4 ..][0..4], @import("builtin").cpu.arch.endian());
                break :numbers .{ .numbers = numbers };
            },
            else => .other,
        },
    };
}

fn readNow(window: c.Window, name: c.Atom, wanted: c.Atom, take: bool) ?Property {
    var kind: c.Atom = undefined;
    var format: c_int = undefined;
    var count: c_ulong = undefined;
    var rest: c_ulong = undefined;
    var data: ?[*]u8 = null;
    if (c.XGetWindowProperty(
        display.dpy,
        window,
        name,
        0,
        everything,
        @intFromBool(take),
        wanted,
        &kind,
        &format,
        &count,
        &rest,
        @ptrCast(&data),
    ) != c.Success) return null;
    defer if (data) |bytes| {
        _ = c.XFree(bytes);
    };
    if (kind == c.None or (wanted != c.AnyPropertyType and wanted != kind)) return null;
    const bytes = data orelse return null;
    return .{ .kind = kind, .value = switch (format) {
        8 => .{ .text = gpa.dupeSentinel(u8, bytes[0..count], 0) catch common.oom() },
        32 => .{ .numbers = gpa.dupe(c_long, @as([*]const c_long, @ptrCast(@alignCast(bytes)))[0..count]) catch common.oom() },
        else => .other,
    } };
}

pub fn readNumbers(window: c.Window, name: c.Atom, kind: c.Atom, min: usize, take: bool) ?[]c_long {
    const property = read(window, name, kind, take) orelse return null;
    if (property.value == .numbers and property.value.numbers.len >= min) return property.value.numbers;
    property.free();
    return null;
}

pub fn readText(window: c.Window, name: c.Atom, kind: c.Atom, take: bool) ?[:0]u8 {
    const property = read(window, name, kind, take) orelse return null;
    if (property.value == .text) return property.value.text;
    property.free();
    return null;
}

fn giveNumbers(numbers: ?[]c_long, count: ?*c_int) ?[*]c_long {
    const found = numbers orelse return null;
    if (count) |p| p.* = cast(c_int, found.len);
    if (found.len == 0) {
        // There is no memory behind an empty slice, but the caller frees what it gets
        const memory = gpa.create(c_long) catch common.oom();
        memory.* = 0;
        return @ptrCast(memory);
    }
    return found.ptr;
}

fn giveText(text: ?[:0]u8, length: ?*c_int) ?[*:0]u8 {
    const found = text orelse return null;
    if (length) |p| p.* = cast(c_int, found.len);
    return found.ptr;
}

/// NULL if there are less than `min`. `count` may be NULL.
pub fn wGetNumbers(window: c.Window, name: c.Atom, kind: c.Atom, min: c_int, count: ?*c_int) ?[*]c_long {
    return giveNumbers(readNumbers(window, name, kind, cast(usize, min), false), count);
}

/// The same, and the property is gone afterwards.
pub fn wTakeNumbers(window: c.Window, name: c.Atom, kind: c.Atom, min: c_int, count: ?*c_int) ?[*]c_long {
    return giveNumbers(readNumbers(window, name, kind, cast(usize, min), true), count);
}

/// There is a null byte after the end. `length` may be NULL.
pub fn wGetText(window: c.Window, name: c.Atom, kind: c.Atom, length: ?*c_int) ?[*:0]u8 {
    return giveText(readText(window, name, kind, false), length);
}

pub fn wTakeText(window: c.Window, name: c.Atom, kind: c.Atom, length: ?*c_int) ?[*:0]u8 {
    return giveText(readText(window, name, kind, true), length);
}

pub fn wHasProperty(window: c.Window, name: c.Atom) bool {
    const property = read(window, name, c.AnyPropertyType, false) orelse return false;
    property.free();
    return true;
}

/// They are `long`, Atom or Window.
pub fn wSetNumbers(window: c.Window, name: c.Atom, kind: c.Atom, numbers: ?*const anyopaque, count: c_int) void {
    changed(window, name);
    _ = c.XChangeProperty(display.dpy, window, name, kind, 32, c.PropModeReplace, @ptrCast(numbers), count);
}

pub fn wSetNumber(window: c.Window, name: c.Atom, kind: c.Atom, number: c_long) void {
    wSetNumbers(window, name, kind, &number, 1);
}

pub fn wSetText(window: c.Window, name: c.Atom, kind: c.Atom, text: ?*const anyopaque, length: c_int) void {
    changed(window, name);
    _ = c.XChangeProperty(display.dpy, window, name, kind, 8, c.PropModeReplace, @ptrCast(text), length);
}

pub fn wDeleteProperty(window: c.Window, name: c.Atom) void {
    changed(window, name);
    _ = c.XDeleteProperty(display.dpy, window, name);
}

pub fn wAtom(name: [*:0]const u8) c.Atom {
    return c.XInternAtom(display.dpy, name, c.False);
}

pub fn wAtoms(names: [*]const [*:0]const u8, count: c_int, atoms: [*]c.Atom) void {
    _ = c.XInternAtoms(display.dpy, @ptrCast(@constCast(names)), count, c.False, atoms);
}

/// A list of strings, each with a null byte at the end. Null instead of an empty one.
fn readStrings(window: c.Window, name: c.Atom, drop_last: bool) ?[]const [*:0]u8 {
    const text = readText(window, name, c.XA_STRING, false) orelse return null;
    defer gpa.free(text);
    var length = text.len;
    if (drop_last and length > 0 and text[length - 1] == 0) length -= 1;
    var property: c.XTextProperty = .{ .value = text.ptr, .encoding = c.XA_STRING, .format = 8, .nitems = length };
    var list: ?[*][*:0]u8 = null;
    var count: c_int = 0;
    if (c.XTextPropertyToStringList(&property, @ptrCast(&list), &count) == 0) return null;
    const strings = list orelse return null;
    if (count > 0) return strings[0..@intCast(count)];
    c.XFreeStringList(@ptrCast(strings));
    return null;
}

/// Free the list with wFreeStrings(). It has at least one string.
pub fn wGetStrings(window: c.Window, name: c.Atom) ?[]const [*:0]u8 {
    return readStrings(window, name, false);
}

pub fn wFreeStrings(list: []const [*:0]u8) void {
    c.XFreeStringList(@ptrCast(@constCast(list.ptr)));
}

/// The command and its arguments, like wGetStrings().
pub fn wGetCommand(window: c.Window) ?[]const [*:0]u8 {
    return readStrings(window, c.XA_WM_COMMAND, true);
}

pub fn wSetCommand(window: c.Window, words: []const [*:0]const u8) void {
    changed(window, c.XA_WM_COMMAND);
    _ = c.XSetCommand(display.dpy, window, @ptrCast(@constCast(words.ptr)), cast(c_int, words.len));
}

/// The title of a window as it was before _NET_WM_NAME, or NULL.
pub fn wGetName(window: c.Window) ?[*:0]u8 {
    return readName(window, c.XA_WM_NAME);
}

/// NULL if it is empty, too.
pub fn wGetIconName(window: c.Window) ?[*:0]u8 {
    const name = readName(window, c.XA_WM_ICON_NAME) orelse return null;
    if (name[0] != 0) return name;
    common.free(name);
    return null;
}

fn readName(window: c.Window, name: c.Atom) ?[*:0]u8 {
    const property = read(window, name, c.AnyPropertyType, false) orelse return null;
    if (property.value != .text) {
        property.free();
        return null;
    }
    const text = property.value.text;
    if (property.kind == c.XA_STRING) {
        // It should be Latin-1, but many programs send UTF-8
        if (std.unicode.utf8ValidateSlice(text)) return text.ptr;
        defer gpa.free(text);
        return fromLatin1(text).ptr;
    }
    // It may be in COMPOUND_TEXT
    var value: c.XTextProperty = .{ .value = text.ptr, .encoding = property.kind, .format = 8, .nitems = std.mem.len(text.ptr) };
    var list: ?[*]?[*:0]u8 = null;
    var count: c_int = 0;
    if (c.XmbTextPropertyToTextList(display.dpy, &value, @ptrCast(&list), &count) < c.Success) return text.ptr;
    const strings = list orelse return text.ptr;
    defer c.XFreeStringList(@ptrCast(strings));
    if (count < 1) return text.ptr;
    const first = strings[0] orelse return text.ptr;
    defer gpa.free(text);
    return common.copyText(first);
}

fn fromLatin1(text: []const u8) [:0]u8 {
    const result = gpa.allocSentinel(u8, text.len * 2, 0) catch common.oom();
    var length: usize = 0;
    for (text) |byte| {
        length += std.unicode.utf8Encode(byte, result[length..]) catch unreachable;
    }
    result[length] = 0;
    return result[0..length :0];
}

/// The names of the program that a window belongs to.
pub const Class = struct {
    instance: [*:0]u8,
    class: [*:0]u8,
    /// Or else both are "default".
    is_known: bool,

    pub fn free(name: Class) void {
        common.free(name.instance);
        common.free(name.class);
    }
};

/// Free it in any case.
pub fn PropGetWMClass(window: c.Window) Class {
    const text = readText(window, c.XA_WM_CLASS, c.XA_STRING, false) orelse {
        return .{ .instance = common.copyText("default"), .class = common.copyText("default"), .is_known = false };
    };
    defer gpa.free(text);
    const first = std.mem.span(text.ptr);
    const second: [*:0]const u8 = if (first.len < text.len) text.ptr + first.len + 1 else "";
    return .{ .instance = common.copyText(first.ptr), .class = common.copyText(second), .is_known = true };
}

pub fn wSetClass(window: c.Window, instance: ?[*:0]const u8, class: ?[*:0]const u8) void {
    changed(window, c.XA_WM_CLASS);
    var hint: c.XClassHint = .{ .res_name = @constCast(instance), .res_class = @constCast(class) };
    _ = c.XSetClassHint(display.dpy, window, &hint);
}

/// WM_HINTS, or NULL.
pub fn wGetHints(window: c.Window) ?*c.XWMHints {
    const numbers = readNumbers(window, c.XA_WM_HINTS, c.XA_WM_HINTS, 8, false) orelse return null;
    defer gpa.free(numbers);
    const hints = gpa.create(c.XWMHints) catch common.oom();
    hints.* = .{
        .flags = numbers[0],
        .input = @intFromBool(numbers[1] != 0),
        .initial_state = @truncate(numbers[2]),
        .icon_pixmap = @bitCast(numbers[3]),
        .icon_window = @bitCast(numbers[4]),
        .icon_x = @truncate(numbers[5]),
        .icon_y = @truncate(numbers[6]),
        .icon_mask = @bitCast(numbers[7]),
        // Very old programs do not send it
        .window_group = if (numbers.len > 8) @bitCast(numbers[8]) else c.None,
    };
    return hints;
}

pub fn wSetHints(window: c.Window, hints: *c.XWMHints) void {
    changed(window, c.XA_WM_HINTS);
    _ = c.XSetWMHints(display.dpy, window, hints);
}

/// WM_NORMAL_HINTS. `old` tells if they are from before the ICCCM, with other rules
/// for the position and the size.
pub fn PropGetNormalHints(window: c.Window, hints: *c.XSizeHints, old: *bool) bool {
    const numbers = readNumbers(window, c.XA_WM_NORMAL_HINTS, c.XA_WM_SIZE_HINTS, 15, false) orelse return false;
    defer gpa.free(numbers);
    const complete = numbers.len >= 18;
    var known: c_long = c.USPosition | c.USSize | c.PPosition | c.PSize | c.PMinSize | c.PMaxSize | c.PResizeInc | c.PAspect;
    if (complete) known |= c.PBaseSize | c.PWinGravity;
    hints.flags = numbers[0] & known;
    hints.x = @truncate(numbers[1]);
    hints.y = @truncate(numbers[2]);
    hints.width = @truncate(numbers[3]);
    hints.height = @truncate(numbers[4]);
    hints.min_width = @truncate(numbers[5]);
    hints.min_height = @truncate(numbers[6]);
    hints.max_width = @truncate(numbers[7]);
    hints.max_height = @truncate(numbers[8]);
    hints.width_inc = @truncate(numbers[9]);
    hints.height_inc = @truncate(numbers[10]);
    hints.min_aspect.x = @truncate(numbers[11]);
    hints.min_aspect.y = @truncate(numbers[12]);
    hints.max_aspect.x = @truncate(numbers[13]);
    hints.max_aspect.y = @truncate(numbers[14]);
    if (complete) {
        hints.base_width = @truncate(numbers[15]);
        hints.base_height = @truncate(numbers[16]);
        hints.win_gravity = @truncate(numbers[17]);
    }
    old.* = !complete;
    return true;
}

pub fn setTransientFor(window: c.Window, owner: c.Window) void {
    changed(window, c.XA_WM_TRANSIENT_FOR);
    _ = c.XSetTransientForHint(display.dpy, window, owner);
}

/// Those that programs should use for their icons.
pub fn wSetIconSizes(root: c.Window, smallest: c_int, largest: c_int) void {
    var sizes: c.XIconSize = .{
        .min_width = smallest,
        .min_height = smallest,
        .max_width = largest,
        .max_height = largest,
        .width_inc = 1,
        .height_inc = 1,
    };
    _ = c.XSetIconSizes(display.dpy, root, &sizes, 1);
}

/// False if there is none.
pub fn wGetTransientFor(window: c.Window, owner: *c.Window) bool {
    owner.* = readWindow(window, c.XA_WM_TRANSIENT_FOR) orelse return false;
    return true;
}

pub fn PropGetClientLeader(window: c.Window) c.Window {
    return readWindow(window, global.atom.wm.client_leader) orelse c.None;
}

fn readWindow(window: c.Window, name: c.Atom) ?c.Window {
    const numbers = readNumbers(window, name, c.XA_WINDOW, 1, false) orelse return null;
    defer gpa.free(numbers);
    return @bitCast(numbers[0]);
}

pub fn PropGetProtocols(window: c.Window, protocols: *Protocols) void {
    protocols.* = .{};
    const numbers = readNumbers(window, global.atom.wm.protocols, c.XA_ATOM, 0, false) orelse return;
    defer gpa.free(numbers);
    const atoms = &global.atom;
    for (numbers) |number| {
        const protocol: c.Atom = @bitCast(number);
        if (protocol == atoms.wm.take_focus) {
            protocols.TAKE_FOCUS = true;
        } else if (protocol == atoms.wm.delete_window) {
            protocols.DELETE_WINDOW = true;
        } else if (protocol == atoms.wm.save_yourself) {
            protocols.SAVE_YOURSELF = true;
        } else if (protocol == atoms.gnustep.wm_miniaturize_window) {
            protocols.MINIATURIZE_WINDOW = true;
        } else if (protocol == ewmh.atom(.wm_sync_request)) {
            protocols.SYNC_REQUEST = true;
        } else if (protocol == ewmh.atom(.wm_ping)) {
            protocols.PING = true;
        }
    }
}

pub fn PropGetGNUstepWMAttr(window: c.Window) ?*gnustep.Attributes {
    const name = global.atom.gnustep.wm_attr;
    const numbers = readNumbers(window, name, name, 9, false) orelse return null;
    defer gpa.free(numbers);
    const attributes = gpa.create(gnustep.Attributes) catch common.oom();
    attributes.* = .{
        .flags = bits(numbers[0]),
        .window_style = bits(numbers[1]),
        .window_level = bits(numbers[2]),
        .reserved = bits(numbers[3]),
        .miniaturize_pixmap = @bitCast(numbers[4]),
        .close_pixmap = @bitCast(numbers[5]),
        .miniaturize_mask = @bitCast(numbers[6]),
        .close_mask = @bitCast(numbers[7]),
        .extra_flags = bits(numbers[8]),
    };
    return attributes;
}

fn bits(number: c_long) c.CARD32 {
    return @truncate(@as(c_ulong, @bitCast(number)));
}

/// WM_STATE, or -1.
pub fn PropGetWindowState(window: c.Window) c_int {
    const name = global.atom.wm.state;
    const numbers = readNumbers(window, name, name, 1, false) orelse return -1;
    defer gpa.free(numbers);
    return @truncate(numbers[0]);
}

/// What we understand, for programs that ask.
pub fn PropSetWMakerProtocols(root: c.Window) void {
    const atoms = &global.atom.wmaker;
    const protocols = [_]c.Atom{ atoms.menu, atoms.wm_function, atoms.noticeboard };
    wSetNumbers(root, atoms.wm_protocols, c.XA_ATOM, &protocols, protocols.len);
}

pub fn PropCleanUp(root: c.Window) void {
    wDeleteProperty(root, global.atom.wmaker.wm_protocols);
    wDeleteProperty(root, global.atom.wmaker.noticeboard);
    wDeleteProperty(root, c.XA_WM_ICON_SIZE);
}

/// The background of an icon, for programs that draw their own: the width and the
/// height with 16 bits each, the high byte first, and then R, G, B and A.
pub fn PropSetIconTileHint(screen: *const screens.Screen, image: *const c.RImage) void {
    if (screen.info_window == c.None) return;
    const width: usize = @intCast(image.width);
    const height: usize = @intCast(image.height);
    const data = gpa.alloc(u8, 4 + width * height * 4) catch common.oom();
    defer gpa.free(data);
    std.mem.writeInt(u16, data[0..2], @truncate(width), .big);
    std.mem.writeInt(u16, data[2..4], @truncate(height), .big);
    const pixels = data[4..];
    if (image.format == c.RRGBAFormat) {
        @memcpy(pixels, image.data[0..pixels.len]);
    } else {
        for (0..width * height) |i| {
            pixels[i * 4 ..][0..3].* = image.data[i * 3 ..][0..3].*;
            pixels[i * 4 + 3] = 255;
        }
    }
    wSetText(screen.info_window, global.atom.wmaker.icon_tile, wAtom("_RGBA_IMAGE"), data.ptr, cast(c_int, data.len));
}
