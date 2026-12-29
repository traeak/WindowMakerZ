//! What wmsetbg reads and changes in the settings of the window manager.

const std = @import("std");
const common = @import("../common.zig");
const paths = @import("base").paths;
const plist = @import("../plist.zig");
const c = common.c;
const gpa = common.gpa;

const PropList = plist.PropList;

/// Of the user, or of all users. Release it.
fn valueOf(domain: [*:0]const u8, name: [:0]const u8) ?*PropList {
    const own = paths.ofDomain(std.mem.span(domain));
    defer gpa.free(own);
    const settings = plist.read(own);
    if (settings == null) common.warning(@src(), "could not open domain file %s", .{own.ptr});
    if (takeFrom(settings, name)) |value| return value;

    const shared = paths.ofGlobalDomain(std.mem.span(domain));
    defer gpa.free(shared);
    return takeFrom(plist.read(shared), name);
}

/// Releases the settings.
fn takeFrom(maybe: ?*PropList, name: [:0]const u8) ?*PropList {
    const settings = maybe orelse return null;
    defer settings.release();
    return (settings.get(name) orelse return null).retain();
}

/// The folders with pictures, with colons between them.
pub fn imageDirs(domain: [*:0]const u8) [:0]const u8 {
    var dirs: std.ArrayList(u8) = .empty;
    if (valueOf(domain, "PixmapPath")) |list| {
        defer list.release();
        for (list.items() orelse &.{}) |dir| {
            const path = dir.text() orelse continue;
            if (dirs.items.len > 0) dirs.append(gpa, ':') catch common.oom();
            dirs.appendSlice(gpa, path) catch common.oom();
        }
    }
    return dirs.toOwnedSliceSentinel(gpa, 0) catch common.oom();
}

pub fn wantsSmooth(domain: [*:0]const u8) bool {
    const value = valueOf(domain, "SmoothWorkspaceBack") orelse return false;
    defer value.release();
    return std.ascii.eqlIgnoreCase(value.text() orelse return false, "YES");
}

pub const Change = struct {
    domain: [*:0]const u8,
    smooth: bool,

    /// Only returns if it fails: wdwrite does the rest in our place. The window manager notices
    /// the change and shows the background.
    fn write(change: Change, name: [*:0]const u8, value: [*:0]const u8) void {
        const command = std.fmt.allocPrintSentinel(gpa, "wdwrite {s} SmoothWorkspaceBack {s}", .{
            change.domain,
            if (change.smooth) "YES" else "NO",
        }, 0) catch common.oom();
        defer gpa.free(command);
        if (c.system(command) == -1) common.err(@src(), "error executing system(\"%s\")", .{command.ptr});

        const program = "wdwrite";
        _ = execvp(program, &.{ program, change.domain, name, value });
        common.warning(@src(), "warning could not run \"%s\"", .{program});
    }

    pub fn forAll(change: Change, texture: [*:0]const u8) void {
        change.write("WorkspaceBack", texture);
    }

    /// The first workspace is 0.
    pub fn forWorkspace(change: Change, texture: [*:0]const u8, workspace: c_int) void {
        const value = plist.parse(texture) orelse
            return common.warning(@src(), "could not parse texture %s", .{texture});

        const list = change.backgrounds();
        defer list.release();
        const index: usize = @intCast(workspace);
        if (index < list.items().?.len) {
            plist.replace(list, index, value);
        } else {
            while (list.items().?.len < index) list.add(plist.newList(&.{}));
            list.add(value);
        }

        const text = list.describe(false);
        defer gpa.free(text);
        change.write("WorkspaceSpecificBack", text);
    }

    fn backgrounds(change: Change) *PropList {
        if (valueOf(change.domain, "WorkspaceSpecificBack")) |list| {
            if (list.value == .array) return list;
            list.release();
        }
        return plist.newList(&.{});
    }
};

extern "c" fn execvp(file: [*:0]const u8, arguments: [*:null]const ?[*:0]const u8) c_int;
