//! What the keys write. An input method can take several of them for one
//! character, such as those of the compose key or of Japanese.

const std = @import("std");
const common = @import("../common.zig");
const display = @import("display.zig");
const events_zig = @import("events.zig");
const c = common.c;
const gpa = common.gpa;

var method: c.XIM = null;
var methods_seen: u32 = 0;

/// One for each window with text.
pub const Context = struct {
    ic: c.XIC = null,
    /// Contexts disappear together with their method.
    method_number: u32 = 0,

    pub fn init(window: c.Window) Context {
        open();
        if (method == null) return .{};
        const ic = c.XCreateIC(
            method,
            @as([*:0]const u8, c.XNInputStyle),
            @as(c_ulong, c.XIMPreeditNothing | c.XIMStatusNothing),
            @as([*:0]const u8, c.XNClientWindow),
            window,
            @as([*:0]const u8, c.XNFocusWindow),
            window,
            @as(?*anyopaque, null),
        );
        return .{ .ic = ic, .method_number = methods_seen };
    }

    fn get(context: Context) c.XIC {
        return if (method != null and context.method_number == methods_seen) context.ic else null;
    }

    pub fn deinit(context: *Context) void {
        if (context.get() != null) c.XDestroyIC(context.ic);
        context.ic = null;
    }

    /// The events that the method wants to see.
    pub fn events(context: Context) c_long {
        const ic = context.get();
        var mask: c_ulong = 0;
        if (ic != null) _ = c.XGetICValues(ic, @as([*:0]const u8, c.XNFilterEvents), &mask, @as(?*anyopaque, null));
        return @bitCast(mask);
    }

    pub fn setFocus(context: Context, has_keys: bool) void {
        const ic = context.get();
        if (ic == null) return;
        if (has_keys) c.XSetICFocus(ic) else c.XUnsetICFocus(ic);
    }

    /// The text is in the buffer, or somewhere else if it is too long for it;
    /// `free` has to be called with it.
    pub fn lookup(context: Context, event: *events_zig.Event, symbol: *c.KeySym, buffer: []u8) []const u8 {
        const ic = context.get();
        if (ic == null) {
            var latin: [32]u8 = undefined;
            const n = c.XLookupString(&event.x11.xkey, &latin, latin.len, symbol, null);
            return fromLatin1(latin[0..@intCast(@max(0, n))], buffer);
        }
        var status: c.Status = 0;
        const n = c.Xutf8LookupString(ic, &event.x11.xkey, buffer.ptr, @intCast(buffer.len), symbol, &status);
        if (status == c.XBufferOverflow) {
            const larger = gpa.alloc(u8, @intCast(n)) catch common.oom();
            const m = c.Xutf8LookupString(ic, &event.x11.xkey, larger.ptr, n, symbol, &status);
            return larger[0..@intCast(@max(0, @min(n, m)))];
        }
        // Text without a key comes from the method
        if (status != c.XLookupKeySym and status != c.XLookupBoth) symbol.* = c.NoSymbol;
        return if (status == c.XLookupChars or status == c.XLookupBoth) buffer[0..@intCast(@max(0, n))] else "";
    }

    pub fn free(text: []const u8, buffer: []const u8) void {
        if (text.len > buffer.len) gpa.free(text);
    }
};

fn open() void {
    if (method != null) return;
    method = c.XOpenIM(display.dpy, null, null, null);
    if (method == null) return;
    methods_seen += 1;
    var destroyed: c.XIMCallback = .{ .client_data = null, .callback = forget };
    _ = c.XSetIMValues(method, @as([*:0]const u8, c.XNDestroyCallback), &destroyed, @as(?*anyopaque, null));
}

/// The program behind it is gone, and all contexts with it.
fn forget(_: c.XIM, _: c.XPointer, _: c.XPointer) callconv(.c) void {
    method = null;
}

/// As much as there is space for.
pub fn fromLatin1(latin: []const u8, buffer: []u8) []const u8 {
    var n: usize = 0;
    for (latin) |byte| {
        if (n + 2 > buffer.len) break;
        n += std.unicode.utf8Encode(byte, buffer[n..]) catch unreachable;
    }
    return buffer[0..n];
}

/// Of the same buffer: it cannot become longer.
pub fn toLatin1(text: []const u8, buffer: []u8) []const u8 {
    var n: usize = 0;
    var view = std.unicode.Utf8View.init(text) catch return "";
    var characters = view.iterator();
    while (characters.nextCodepoint()) |character| : (n += 1) buffer[n] = if (character < 256) @intCast(character) else '?';
    return buffer[0..n];
}
