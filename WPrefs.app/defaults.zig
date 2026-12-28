//! What the user has set for the programs with widgets, in WMGLOBAL and in the file of WPrefs.

const std = @import("std");
const common = @import("common.zig");
const PropList = @import("base").proplist.PropList;
const settingsfile = @import("settingsfile.zig");
const c = common.c;
const gpa = common.gpa;
const SettingsFile = settingsfile.SettingsFile;

/// Of WPrefs itself. It is saved when WPrefs ends.
pub var own: SettingsFile = undefined;
/// Those of all programs.
pub var global: SettingsFile = undefined;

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

extern "c" fn atexit(function: *const fn () callconv(.c) void) c_int;

/// Only once, before the names of settings can have other capitals.
pub fn read() void {
    own.load("WPrefs") catch {};
    global.load("WMGLOBAL") catch {};
    _ = atexit(saveOwn);

    // An empty name says as much as none, and a size below zero is none
    if (string("SystemFont")) |name| if (name.len > 0) {
        system_font = copy(name);
    };
    if (string("BoldSystemFont")) |name| if (name.len > 0) {
        bold_system_font = copy(name);
    };
    if (string("FloppyPath")) |path| disk_path = copy(path);
    if (number("DefaultFontSize")) |size| if (size > 0) {
        font_size = size;
    };
    if (number("DoubleClickTime")) |delay| double_click_delay = @bitCast(delay);
    if (string("AntialiasedText") != null) antialiased_text = boolean("AntialiasedText");
}

/// There may be other ways to end than the button.
fn saveOwn() callconv(.c) void {
    if (own.changes.count() > 0) own.save() catch {};
}

/// Valid until it changes.
pub fn object(name: [:0]const u8) ?*PropList {
    return own.contents.get(name) orelse global.contents.get(name);
}

/// It may be empty. Valid until it changes.
fn string(name: [:0]const u8) ?[:0]const u8 {
    return (object(name) orelse return null).text();
}

fn copy(text: [:0]const u8) [:0]const u8 {
    return gpa.dupeSentinel(u8, text, 0) catch common.oom();
}

fn number(name: [:0]const u8) ?c_int {
    const value = numberIn(string(name) orelse return null);
    return if (value == 0) null else value;
}

pub fn boolean(name: [:0]const u8) bool {
    const text = string(name) orelse return false;
    return numberIn(text) != 0 or std.ascii.eqlIgnoreCase(text, "YES") or std.ascii.eqlIgnoreCase(text, "Y");
}

pub fn setBoolean(name: [:0]const u8, value: bool) void {
    own.setText(name, if (value) "YES" else "NO");
}

/// The one at the beginning, as in C: 0x10 is 16 and 010 is 8.
fn numberIn(text: [:0]const u8) c_int {
    return @truncate(c.strtol(text, null, 0));
}
