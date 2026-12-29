//! What windows and programs are called, and the commands that started them.

const std = @import("std");
const base = @import("base");
const common = @import("common.zig");
const classname = @import("classname.zig");
const properties = @import("x11/properties.zig");
const PropList = base.proplist.PropList;
const c = common.c;
const gpa = common.gpa;

/// NULL if there is neither. For free().
export fn EscapeWM_CLASS(instance: ?[*:0]const u8, class: ?[*:0]const u8) ?[*:0]u8 {
    if (instance == null and class == null) return null;
    return (classname.join(gpa, sliceOf(instance), sliceOf(class)) catch common.oom()).ptr;
}

pub const WindowName = struct {
    instance: ?[*:0]u8 = null,
    class: ?[*:0]u8 = null,

    pub fn isEmpty(name: WindowName) bool {
        return name.instance == null and name.class == null;
    }

    pub fn free(name: WindowName) void {
        common.free(name.instance);
        common.free(name.class);
    }
};

/// `where` is for the message if there is no name.
pub fn parseWindowName(value: *const PropList, where: [*:0]const u8) WindowName {
    const text = value.text() orelse "";
    if (text.len == 0) {
        common.warning(@src(), common.tr("bad window name value in %s state info"), .{where});
        return .{};
    }
    const parts = classname.split(gpa, text) catch common.oom();
    return .{
        .instance = if (parts.instance) |part| part.ptr else null,
        .class = if (parts.class) |part| part.ptr else null,
    };
}

fn sliceOf(text: ?[*:0]const u8) ?[]const u8 {
    return std.mem.span(text orelse return null);
}

/// To compare programs, but not to split it again.
export fn StrConcatDot(instance: ?[*:0]const u8, class: ?[*:0]const u8) [*:0]u8 {
    return (std.fmt.allocPrintSentinel(gpa, "{s}.{s}", .{ sliceOf(instance) orelse "", sliceOf(class) orelse "" }, 0) catch common.oom()).ptr;
}

/// Also if both are NULL.
export fn WMStrEqual(a: ?[*:0]const u8, b: ?[*:0]const u8) c_int {
    const one = a orelse return @intFromBool(b == null);
    return @intFromBool(std.mem.orderZ(u8, one, b orelse return 0) == .eq);
}

/// NULL if the window does not say it, or not which program. For free().
export fn GetCommandForWindow(window: c.Window) ?[*:0]u8 {
    var words: [*c][*c]u8 = null;
    var count: c_int = 0;
    if (properties.wGetCommand(window, &words, &count) == 0 or words == null) return null;
    defer properties.wFreeStrings(words);
    if (count <= 0) return null;
    const list = gpa.alloc([]const u8, @intCast(count)) catch common.oom();
    defer gpa.free(list);
    for (list, words) |*word, text| word.* = sliceOf(text) orelse "";
    return if (list[0].len > 0) base.words.join(list).ptr else null;
}
