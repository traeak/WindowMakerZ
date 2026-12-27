//! What the keys write. An input method can take several of them for one character.

const std = @import("std");
const common = @import("common.zig");
const ui = @import("ui");
const c = common.c;
const gpa = common.gpa;

var method: c.XIM = null;
var methods_seen: u32 = 0;

/// One for each section.
pub const Context = struct {
    ic: c.XIC,
    /// Contexts disappear together with their method.
    method_number: u32,

    pub fn init(display: *c.Display, window: c.Window) Context {
        open(display);
        const ic = if (method == null) null else c.XCreateIC(
            method,
            @as([*:0]const u8, c.XNInputStyle),
            @as(c_ulong, c.XIMPreeditNothing | c.XIMStatusNothing),
            @as([*:0]const u8, c.XNClientWindow),
            window,
            @as([*:0]const u8, c.XNFocusWindow),
            window,
            @as(?*anyopaque, null),
        );
        if (ic != null) c.XSetICFocus(ic);
        return .{ .ic = ic, .method_number = methods_seen };
    }

    fn get(context: Context) c.XIC {
        return if (method != null and context.method_number == methods_seen) context.ic else null;
    }

    pub fn deinit(context: Context) void {
        const ic = context.get();
        if (ic != null) c.XDestroyIC(ic);
    }

    pub fn setFocus(context: Context, has_keys: bool) void {
        const ic = context.get();
        if (ic == null) return;
        if (has_keys) c.XSetICFocus(ic) else c.XUnsetICFocus(ic);
    }

    /// The text is in the buffer, or somewhere else if it is too long for it; `free` has to be
    /// called with it.
    pub fn lookup(context: Context, event: *c.XKeyEvent, buffer: []u8) ui.Key {
        var symbol: c.KeySym = c.NoSymbol;
        const text = context.textOf(event, &symbol, buffer);
        const plain = c.XLookupKeysym(event, 0);
        return .{
            .symbol = switch (symbol) {
                c.XK_Return, c.XK_KP_Enter => .enter,
                c.XK_Escape => .escape,
                c.XK_Tab, c.XK_ISO_Left_Tab => .tab,
                c.XK_Left, c.XK_KP_Left => .left,
                c.XK_Right, c.XK_KP_Right => .right,
                c.XK_Up, c.XK_KP_Up => .up,
                c.XK_Down, c.XK_KP_Down => .down,
                c.XK_Home, c.XK_KP_Home => .home,
                c.XK_End, c.XK_KP_End => .end,
                c.XK_Page_Up, c.XK_KP_Page_Up => .page_up,
                c.XK_Page_Down, c.XK_KP_Page_Down => .page_down,
                c.XK_BackSpace => .backspace,
                c.XK_Delete, c.XK_KP_Delete => .delete,
                else => .other,
            },
            .shift = event.state & c.ShiftMask != 0,
            .control = event.state & c.ControlMask != 0,
            .letter = if (plain >= 'a' and plain <= 'z') @intCast(plain) else null,
            .text = text,
            .time = @truncate(event.time),
        };
    }

    fn textOf(context: Context, event: *c.XKeyEvent, symbol: *c.KeySym, buffer: []u8) []const u8 {
        const ic = context.get();
        if (ic == null) {
            var latin: [32]u8 = undefined;
            const n = c.XLookupString(event, &latin, latin.len, symbol, null);
            return fromLatin1(latin[0..@intCast(@max(0, n))], buffer);
        }
        var status: c.Status = 0;
        const n = c.Xutf8LookupString(ic, event, buffer.ptr, @intCast(buffer.len), symbol, &status);
        if (status == c.XBufferOverflow) {
            const larger = gpa.alloc(u8, @intCast(n)) catch common.oom();
            const m = c.Xutf8LookupString(ic, event, larger.ptr, n, symbol, &status);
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

fn open(display: *c.Display) void {
    if (method != null) return;
    method = c.XOpenIM(display, null, null, null);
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
