//! The settings of an application: a file with its own ones, and WMGLOBAL with
//! those for all applications.

const std = @import("std");
const common = @import("common.zig");
const paths = @import("paths.zig");
const proplist = @import("proplist.zig");
const put = @import("proplist").put;
const PropList = proplist.PropList;
const gpa = common.gpa;
const io = common.io;
const oom = common.oom;
const tr = common.tr;

const WMGetApplicationName = @import("application.zig").WMGetApplicationName;
const WMPostNotificationName = @import("notification.zig").WMPostNotificationName;
extern "c" fn atexit(function: *const fn () callconv(.c) void) c_int;

export var WMUserDefaultsDidChangeNotification: [*:0]const u8 = "WMUserDefaultsDidChangeNotification";

const UserDefaults = struct {
    path: [:0]const u8,
    own: *PropList,
    /// Only of the standard database.
    global: ?*PropList = null,
    changed: bool = false,
    /// When the file was modified, in nanoseconds.
    modified: ?i96,
    save_on_exit: bool = true,
    next: ?*UserDefaults,

    var first: ?*UserDefaults = null;
    var standard: ?*UserDefaults = null;

    /// Takes over the path.
    fn open(path: [:0]const u8) *UserDefaults {
        const db = gpa.create(UserDefaults) catch oom();
        // The time is first, to notice when the file changes meanwhile
        const modified = modificationTime(path);
        db.* = .{ .path = path, .own = readDictionary(path) orelse empty(), .modified = modified, .next = first };
        if (first == null) _ = atexit(&w_save_defaults_changes);
        first = db;
        return db;
    }

    fn get(db: *const UserDefaults, name: [*:0]const u8) ?*PropList {
        const key: *PropList = .createString(std.mem.span(name));
        defer key.release();
        if (proplist.WMGetFromPLDictionary(db.own, key)) |value| return value;
        return proplist.WMGetFromPLDictionary(db.global orelse return null, key);
    }

    fn getString(db: *const UserDefaults, name: [*:0]const u8) ?[:0]u8 {
        const value = db.get(name) orelse return null;
        return if (value.value == .string) value.value.string else null;
    }

    fn set(db: *UserDefaults, name: [*:0]const u8, value: *PropList) void {
        put(&db.own.value.dictionary, .createString(std.mem.span(name)), value);
        db.changed = true;
    }

    fn save(db: *UserDefaults) void {
        _ = proplist.WMWritePropListToFile(db.own, db.path);
        db.changed = false;
        db.modified = modificationTime(db.path);
    }

    /// Our changes are added to those that others made in the file.
    fn synchronize(db: *UserDefaults) void {
        const modified = modificationTime(db.path);
        const newer = modified != null and (db.modified == null or modified.? > db.modified.?);
        const file = if (newer) readDictionary(db.path) else null;
        if (file) |dictionary| {
            if (db.changed) _ = proplist.WMMergePLDictionaries(dictionary, db.own, 0);
            db.own.release();
            db.own = dictionary;
        }
        if (db.changed) {
            db.save();
        } else {
            db.modified = modified;
        }
        if (file != null) WMPostNotificationName(WMUserDefaultsDidChangeNotification, db, null);
    }
};

fn empty() *PropList {
    return .create(.{ .dictionary = .empty });
}

fn modificationTime(path: []const u8) ?i96 {
    const stat = std.Io.Dir.cwd().statFile(io, path, .{}) catch return null;
    return stat.mtime.nanoseconds;
}

fn readDictionary(path: [*:0]const u8) ?*PropList {
    const plist = proplist.WMReadPropListFromFile(path) orelse return null;
    if (plist.value == .dictionary) return plist;
    plist.release();
    return null;
}

/// Runs when the application is released, or else when the program exits.
pub export fn w_save_defaults_changes() void {
    if (WMGetApplicationName() == null) return;
    var next = UserDefaults.first;
    while (next) |db| : (next = db.next) if (db.save_on_exit) db.synchronize();
}

export fn WMGetStandardUserDefaults() *UserDefaults {
    if (UserDefaults.standard) |db| return db;
    const name = WMGetApplicationName() orelse "";
    const db: *UserDefaults = .open(std.mem.span(paths.wdefaultspathfordomain(name)));
    const global = paths.wdefaultspathfordomain("WMGLOBAL");
    defer gpa.free(std.mem.span(global));
    db.global = readDictionary(global);
    // wmaker does that itself
    db.save_on_exit = !std.mem.eql(u8, std.mem.span(name), "WindowMaker");
    UserDefaults.standard = db;
    return db;
}

export fn WMGetDefaultsFromPath(c_path: [*:0]const u8) *UserDefaults {
    const path = std.mem.span(c_path);
    var next = UserDefaults.first;
    while (next) |db| : (next = db.next) {
        if (db != UserDefaults.standard and std.mem.eql(u8, db.path, path)) return db;
    }
    return .open(gpa.dupeSentinel(u8, path, 0) catch oom());
}

export fn WMSynchronizeUserDefaults(db: *UserDefaults) void {
    db.synchronize();
}

export fn WMSaveUserDefaults(db: *UserDefaults) void {
    db.save();
}

export fn WMGetUDObjectForKey(db: *UserDefaults, name: [*:0]const u8) ?*PropList {
    return db.get(name);
}

export fn WMSetUDObjectForKey(db: *UserDefaults, value: *PropList, name: [*:0]const u8) void {
    db.set(name, value.retain());
}

/// Returns a reference. Do not free it!
export fn WMGetUDStringForKey(db: *UserDefaults, name: [*:0]const u8) ?[*:0]u8 {
    return (db.getString(name) orelse return null).ptr;
}

export fn WMSetUDStringForKey(db: *UserDefaults, value: [*:0]const u8, name: [*:0]const u8) void {
    db.set(name, .createString(std.mem.span(value)));
}

/// Zero if it is not a number.
export fn WMGetUDIntegerForKey(db: *UserDefaults, name: [*:0]const u8) c_int {
    return integer(db.getString(name) orelse return 0);
}

export fn WMGetUDBoolForKey(db: *UserDefaults, name: [*:0]const u8) c_int {
    return @intFromBool(boolean(db.getString(name) orelse return 0));
}

export fn WMSetUDBoolForKey(db: *UserDefaults, value: c_int, name: [*:0]const u8) void {
    db.set(name, .createString(if (value != 0) "YES" else "NO"));
}

/// The number at the beginning, as in C: 0x10 is 16 and 010 is 8.
fn integer(string: [:0]const u8) c_int {
    return @truncate(std.c.strtol(@ptrCast(string.ptr), null, 0));
}

fn boolean(string: [:0]const u8) bool {
    return integer(string) != 0 or std.ascii.eqlIgnoreCase(string, "YES") or std.ascii.eqlIgnoreCase(string, "Y");
}

test "numbers and booleans" {
    const expectEqual = std.testing.expectEqual;
    try expectEqual(250, integer("250"));
    try expectEqual(-3, integer(" -3 px"));
    try expectEqual(16, integer("0x10"));
    try expectEqual(8, integer("010"));
    try expectEqual(0, integer("Sans"));
    for ([_][:0]const u8{ "YES", "yes", "Y", "1", "2x" }) |s| try expectEqual(true, boolean(s));
    for ([_][:0]const u8{ "NO", "", "0", "true?" }) |s| try expectEqual(false, boolean(s));
}
