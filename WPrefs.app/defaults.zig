//! What the user has set for the programs with widgets, in WMGLOBAL and in the file of WPrefs.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;

/// Fonts by their names.
pub var system_font: [:0]const u8 = "sans serif";
pub var bold_system_font: [:0]const u8 = "sans serif:bold";
/// For fonts whose name has none, in pixels.
pub var font_size: c_int = 12;
pub var antialiased_text = true;
/// In milliseconds. The user may change it while WPrefs runs.
pub var double_click_delay: c_uint = 250;
/// Where a disk appears.
pub var disk_path: [:0]const u8 = "/floppy";

/// Only once, before the names of settings can have other capitals.
pub fn read() void {
    const settings = c.WMGetStandardUserDefaults() orelse return;
    if (string(settings, "SystemFont")) |name| system_font = name;
    if (string(settings, "BoldSystemFont")) |name| bold_system_font = name;
    if (string(settings, "FloppyPath")) |path| disk_path = path;
    if (number(settings, "DefaultFontSize")) |size| font_size = size;
    if (number(settings, "DoubleClickTime")) |delay| double_click_delay = @bitCast(delay);
    if (c.WMGetUDStringForKey(settings, "AntialiasedText") != null)
        antialiased_text = c.WMGetUDBoolForKey(settings, "AntialiasedText") != 0;
}

/// It may be empty.
fn string(settings: *c.WMUserDefaults, name: [*:0]const u8) ?[:0]const u8 {
    const value: [*:0]const u8 = c.WMGetUDStringForKey(settings, name) orelse return null;
    return gpa.dupeSentinel(u8, std.mem.span(value), 0) catch common.oom();
}

fn number(settings: *c.WMUserDefaults, name: [*:0]const u8) ?c_int {
    const value = c.WMGetUDIntegerForKey(settings, name);
    return if (value == 0) null else value;
}
