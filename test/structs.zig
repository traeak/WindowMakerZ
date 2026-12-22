//! Zig cannot translate C structs that have bitfields: they become opaque, and
//! so does everything that contains them. This guards the structs of the window
//! manager that both languages have to share.

const std = @import("std");
const c = @import("c");

test "core structs are not opaque" {
    inline for (.{
        "WScreen",        "WWindow",          "WWindowAttributes", "WProtocols",
        "WFrameWindow",   "WCoreWindow",      "WIcon",             "WAppIcon",
        "WApplication",   "WDock",            "WMenu",             "WMenuEntry",
        "WPixmap",        "WWorkspace",       "WWindowState",      "WSavedState",
        "WObjDescriptor", "AppSettingsPanel",
    }) |name| {
        if (@typeInfo(@field(c, name)) == .@"opaque") {
            std.debug.print("{s} is opaque\n", .{name});
            return error.OpaqueStruct;
        }
    }
}

test "flags can be used from Zig" {
    var window = std.mem.zeroes(c.WWindow);
    window.flags.shaded = true;
    window.flags.maximized = c.MAX_VERTICAL | c.MAX_KEYBOARD;
    window.user_flags.no_titlebar = true;
    try std.testing.expect(window.flags.shaded and !window.flags.hidden);
    try std.testing.expectEqual(c.MAX_KEYBOARD, window.flags.maximized & c.MAX_KEYBOARD);
}

// The C compiler and translate-c have to agree about the layout
extern const wm_test_sizes: [4]usize;

test "C and Zig agree about the layout" {
    try std.testing.expectEqual([4]usize{
        @sizeOf(c.WWindow),
        @offsetOf(c.WWindow, "flags"),
        @sizeOf(c.WScreen),
        @offsetOf(c.WScreen, "flags"),
    }, wm_test_sizes);
}
