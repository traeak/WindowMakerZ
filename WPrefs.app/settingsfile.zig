//! A file with settings, which other programs may change while WPrefs runs.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;
const proplist = @import("base").proplist;
const PropList = proplist.PropList;

pub const ReadError = error{ Unreadable, Damaged };

/// While it is set, new values are only noted: they are what the widgets show before the user has changed
/// anything.
pub var is_noting = false;

/// Whether they do not differ, not even in capitals. Each may be missing.
pub fn isSame(a: ?*const PropList, b: ?*const PropList) bool {
    return (a orelse return b == null).isIdentical(b orelse return false);
}

const Change = union(enum) {
    /// It has a reference to it.
    value: *PropList,
    /// Takes the setting out of the file if it is "None".
    not_none,

    fn deinit(change: Change) void {
        if (change == .value) change.value.release();
    }

    fn isSameAs(change: Change, other: Change) bool {
        return switch (change) {
            .value => |value| other == .value and isSame(value, other.value),
            .not_none => other == .not_none,
        };
    }

    fn apply(change: Change, contents: *PropList, name: [:0]const u8) void {
        switch (change) {
            .value => |value| contents.set(name, value),
            .not_none => {
                const old = (contents.get(name) orelse return).text() orelse return;
                if (std.ascii.eqlIgnoreCase(old, "None")) contents.unset(name);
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
        if (shown.value) |value| value.release();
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
        file.contents.release();
        file.contents = new;
    }

    /// The value stays the caller's.
    pub fn set(file: *SettingsFile, name: [:0]const u8, value: *PropList) void {
        file.add(name, .{ .value = value.retain() });
    }

    pub fn setText(file: *SettingsFile, name: [:0]const u8, text: []const u8) void {
        file.add(name, .{ .value = .createString(text) });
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
        const value = file.contents.get(name);
        entry.value_ptr.* = .{ .change = change, .value = if (value) |own| own.retain() else null };
    }

    /// Keeps what others have changed in the file, except for the settings that the user has changed here.
    pub fn save(file: *SettingsFile) error{NotSaved}!void {
        const new = read(file.path) catch file.contents.copy();
        var i = file.changes.count();
        while (i > 0) {
            i -= 1;
            if (!file.isOutdated(file.changes.keys()[i], file.changes.values()[i], new)) continue;
            file.changes.values()[i].deinit();
            file.changes.orderedRemoveAt(i);
        }
        for (file.changes.keys(), file.changes.values()) |name, change| change.apply(new, sentinel(name));
        if (file.system) |system| removeSame(new, system);
        if (!proplist.saveFile(new, file.path)) {
            new.release();
            return error.NotSaved;
        }
        file.contents.release();
        file.contents = new;
        file.state = .of(file.path);
        for (file.changes.keys(), file.changes.values()) |name, change| file.note(sentinel(name), change);
        file.changes.clearRetainingCapacity();
    }

    /// Whether somebody else has changed a setting, but not the user here.
    fn isOutdated(file: *const SettingsFile, name: []const u8, change: Change, new: *PropList) bool {
        const shown = file.shown.get(name) orelse return false;
        return change.isSameAs(shown.change) and !isSame(shown.value, new.get(sentinel(name)));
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

pub fn read(path: [:0]const u8) ReadError!*PropList {
    const contents = proplist.readFile(path) orelse return error.Unreadable;
    if (contents.value == .dictionary) return contents;
    contents.release();
    return error.Damaged;
}

pub fn empty() *PropList {
    return .create(.{ .dictionary = .empty });
}

/// Takes the settings out that are the same for everybody.
fn removeSame(contents: *PropList, system: *const PropList) void {
    for (system.value.dictionary.keys(), system.value.dictionary.values()) |key, value| {
        const own = contents.value.dictionary.get(key) orelse continue;
        if (own.eql(value)) proplist.remove(&contents.value.dictionary, key);
    }
}
