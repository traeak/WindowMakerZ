//! A file with settings, which other programs may change while WPrefs runs.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;
const PropList = c.WMPropList;

pub const ReadError = error{ Unreadable, Damaged };

/// While it is set, new values are only noted: they are what the widgets show before the user has changed
/// anything.
pub var is_noting = false;

/// Whether they do not differ, not even in capitals. Each may be missing.
pub fn isSame(a: ?*PropList, b: ?*PropList) bool {
    if (a == null or b == null) return a == b;
    c.WMPLSetCaseSensitive(c.True);
    defer c.WMPLSetCaseSensitive(c.False);
    return c.WMIsPropListEqualTo(a, b) != 0;
}

const Change = union(enum) {
    /// It has a reference to it.
    value: *PropList,
    /// Takes the setting out of the file if it is "None".
    not_none,

    fn deinit(change: Change) void {
        if (change == .value) c.WMReleasePropList(change.value);
    }

    fn isSameAs(change: Change, other: Change) bool {
        return switch (change) {
            .value => |value| other == .value and isSame(value, other.value),
            .not_none => other == .not_none,
        };
    }

    fn apply(change: Change, contents: *PropList, name: [:0]const u8) void {
        switch (change) {
            .value => |value| put(contents, name, value),
            .not_none => {
                const old = textOf(get(contents, name)) orelse return;
                if (std.ascii.eqlIgnoreCase(old, "None")) remove(contents, name);
            },
        }
    }
};

/// What the widgets show, as it would be saved, and the value in the file that belongs to it.
const Shown = struct {
    change: Change,
    value: ?*PropList,

    fn deinit(shown: Shown) void {
        shown.change.deinit();
        if (shown.value) |value| c.WMReleasePropList(value);
    }
};

/// The names of settings have to stay valid.
pub const SettingsFile = struct {
    path: [:0]const u8,
    contents: *PropList,
    /// Settings for everybody. They are not saved if they are the same.
    system: ?*PropList = null,
    state: State,
    /// For the next time the file is saved.
    changes: std.StringArrayHashMapUnmanaged(Change) = .empty,
    shown: std.StringHashMapUnmanaged(Shown) = .empty,

    /// For the domain with this name. If there is an error, there are no settings.
    pub fn load(file: *SettingsFile, domain: [*:0]const u8) ReadError!void {
        file.* = .{ .path = std.mem.span(@as([*:0]const u8, c.wdefaultspathfordomain(domain))), .contents = undefined, .state = undefined };
        // It is first, to notice when the file changes meanwhile
        file.state = .of(file.path);
        file.contents = read(file.path) catch |err| {
            file.contents = empty();
            return err;
        };
    }

    /// Looks whether somebody has changed the file. Values from before are not valid anymore.
    pub fn refresh(file: *SettingsFile) void {
        const state: State = .of(file.path);
        if (std.meta.eql(state, file.state)) return;
        file.state = state;
        const new = read(file.path) catch return;
        c.WMReleasePropList(file.contents);
        file.contents = new;
    }

    /// The value stays the caller's.
    pub fn set(file: *SettingsFile, name: [:0]const u8, value: *PropList) void {
        file.add(name, .{ .value = c.WMRetainPropList(value).? });
    }

    pub fn setText(file: *SettingsFile, name: [:0]const u8, text: [*:0]const u8) void {
        file.add(name, .{ .value = c.WMCreatePLString(text).? });
    }

    pub fn removeNone(file: *SettingsFile, name: [:0]const u8) void {
        file.add(name, .not_none);
    }

    fn add(file: *SettingsFile, name: [:0]const u8, change: Change) void {
        if (is_noting) return file.note(name, change);
        const entry = file.changes.getOrPut(gpa, name) catch common.oom();
        if (entry.found_existing) entry.value_ptr.deinit();
        entry.value_ptr.* = change;
    }

    fn note(file: *SettingsFile, name: [:0]const u8, change: Change) void {
        const entry = file.shown.getOrPut(gpa, name) catch common.oom();
        if (entry.found_existing) entry.value_ptr.deinit();
        const value = get(file.contents, name);
        entry.value_ptr.* = .{ .change = change, .value = if (value) |own| c.WMRetainPropList(own) else null };
    }

    /// Keeps what others have changed in the file, except for the settings that the user has changed here.
    pub fn save(file: *SettingsFile) error{NotSaved}!void {
        const new = read(file.path) catch c.WMDeepCopyPropList(file.contents).?;
        var i = file.changes.count();
        while (i > 0) {
            i -= 1;
            if (!file.isOutdated(file.changes.keys()[i], file.changes.values()[i], new)) continue;
            file.changes.values()[i].deinit();
            file.changes.orderedRemoveAt(i);
        }
        for (file.changes.keys(), file.changes.values()) |name, change| change.apply(new, sentinel(name));
        if (file.system) |system| removeSame(new, system);
        if (c.WMWritePropListToFile(new, file.path) == 0) {
            c.WMReleasePropList(new);
            return error.NotSaved;
        }
        c.WMReleasePropList(file.contents);
        file.contents = new;
        file.state = .of(file.path);
        for (file.changes.keys(), file.changes.values()) |name, change| file.note(sentinel(name), change);
        file.changes.clearRetainingCapacity();
    }

    /// Whether somebody else has changed a setting, but not the user here.
    fn isOutdated(file: *const SettingsFile, name: []const u8, change: Change, new: *PropList) bool {
        const shown = file.shown.get(name) orelse return false;
        return change.isSameAs(shown.change) and !isSame(shown.value, get(new, sentinel(name)));
    }
};

/// The names had one before they were in a map.
fn sentinel(name: []const u8) [:0]const u8 {
    return name.ptr[0..name.len :0];
}

/// Tells whether a file has changed.
const State = struct {
    is_there: bool = false,
    number: u64 = 0,
    size: i64 = 0,
    seconds: i64 = 0,
    nanoseconds: i64 = 0,

    fn of(path: [:0]const u8) State {
        var info: c.struct_stat = undefined;
        if (c.stat(path, &info) != 0) return .{};
        return .{ .is_there = true, .number = info.st_ino, .size = info.st_size, .seconds = info.st_mtim.tv_sec, .nanoseconds = info.st_mtim.tv_nsec };
    }
};

pub fn read(path: [*:0]const u8) ReadError!*PropList {
    const contents: *PropList = c.WMReadPropListFromFile(path) orelse return error.Unreadable;
    if (c.WMIsPLDictionary(contents) != 0) return contents;
    c.WMReleasePropList(contents);
    return error.Damaged;
}

pub fn empty() *PropList {
    return c.WMCreatePLDictionary(@as(?*PropList, null), @as(?*PropList, null)).?;
}

/// Valid until it changes.
pub fn get(contents: *PropList, name: [*:0]const u8) ?*PropList {
    const key = c.WMCreatePLString(name);
    defer c.WMReleasePropList(key);
    return c.WMGetFromPLDictionary(contents, key);
}

/// Null if it is something else. Valid until it changes.
pub fn textOf(value: ?*PropList) ?[:0]const u8 {
    if (c.WMIsPLString(value) == 0) return null;
    return std.mem.span(@as([*:0]const u8, c.WMGetFromPLString(value)));
}

fn put(contents: *PropList, name: [*:0]const u8, value: *PropList) void {
    const key = c.WMCreatePLString(name);
    defer c.WMReleasePropList(key);
    c.WMPutInPLDictionary(contents, key, value);
}

fn remove(contents: *PropList, name: [*:0]const u8) void {
    const key = c.WMCreatePLString(name);
    defer c.WMReleasePropList(key);
    c.WMRemoveFromPLDictionary(contents, key);
}

fn removeSame(contents: *PropList, system: *PropList) void {
    const names = c.WMGetPLDictionaryKeys(system);
    defer c.WMReleasePropList(names);
    for (0..@intCast(c.WMGetPropListItemCount(names))) |i| {
        const name = c.WMGetFromPLArray(names, @intCast(i));
        const value = c.WMGetFromPLDictionary(contents, name) orelse continue;
        if (c.WMIsPropListEqualTo(value, c.WMGetFromPLDictionary(system, name)) != 0) c.WMRemoveFromPLDictionary(contents, name);
    }
}
