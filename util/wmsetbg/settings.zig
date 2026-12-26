//! What wmsetbg reads and changes in the settings of the window manager.

const std = @import("std");
const common = @import("../common.zig");
const c = common.c;
const gpa = common.gpa;

const PropList = c.WMPropList;

/// Of the user, or of all users. Release it.
fn valueOf(domain: [*:0]const u8, name: [*:0]const u8) ?*PropList {
    const own = c.wdefaultspathfordomain(domain);
    defer c.wfree(own);
    const settings: ?*PropList = c.WMReadPropListFromFile(own);
    if (settings == null) common.warning(@src(), "could not open domain file %s", .{own});
    if (takeFrom(settings, name)) |value| return value;

    const shared = c.wglobaldefaultspathfordomain(domain);
    defer c.wfree(shared);
    return takeFrom(c.WMReadPropListFromFile(shared), name);
}

/// Releases the settings.
fn takeFrom(maybe: ?*PropList, name: [*:0]const u8) ?*PropList {
    const settings = maybe orelse return null;
    defer c.WMReleasePropList(settings);
    if (c.WMIsPLDictionary(settings) == 0) return null;
    const key = c.WMCreatePLString(name);
    defer c.WMReleasePropList(key);
    const value: *PropList = c.WMGetFromPLDictionary(settings, key) orelse return null;
    return c.WMRetainPropList(value);
}

/// The folders with pictures, with colons between them.
pub fn imageDirs(domain: [*:0]const u8) [:0]const u8 {
    var dirs: std.ArrayList(u8) = .empty;
    if (valueOf(domain, "PixmapPath")) |list| {
        defer c.WMReleasePropList(list);
        for (0..@intCast(if (c.WMIsPLArray(list) != 0) c.WMGetPropListItemCount(list) else 0)) |i| {
            const dir = c.WMGetFromPLArray(list, @intCast(i));
            if (c.WMIsPLString(dir) == 0) continue;
            if (dirs.items.len > 0) dirs.append(gpa, ':') catch common.oom();
            dirs.appendSlice(gpa, std.mem.span(c.WMGetFromPLString(dir))) catch common.oom();
        }
    }
    return dirs.toOwnedSliceSentinel(gpa, 0) catch common.oom();
}

pub fn wantsSmooth(domain: [*:0]const u8) bool {
    const value = valueOf(domain, "SmoothWorkspaceBack") orelse return false;
    defer c.WMReleasePropList(value);
    return c.WMIsPLString(value) != 0 and std.ascii.eqlIgnoreCase(std.mem.span(c.WMGetFromPLString(value)), "YES");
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
        const value: *PropList = c.WMCreatePropListFromDescription(texture) orelse
            return common.warning(@src(), "could not parse texture %s", .{texture});
        defer c.WMReleasePropList(value);

        const list = change.backgrounds();
        defer c.WMReleasePropList(list);
        if (workspace < c.WMGetPropListItemCount(list)) {
            c.WMDeleteFromPLArray(list, workspace);
            c.WMInsertInPLArray(list, workspace, value);
        } else {
            const none = c.WMCreatePLArray(null);
            defer c.WMReleasePropList(none);
            while (c.WMGetPropListItemCount(list) < workspace) c.WMAddToPLArray(list, none);
            c.WMAddToPLArray(list, value);
        }

        const text = c.WMGetPropListDescription(list, c.False);
        defer c.wfree(text);
        change.write("WorkspaceSpecificBack", text);
    }

    fn backgrounds(change: Change) *PropList {
        if (valueOf(change.domain, "WorkspaceSpecificBack")) |list| {
            if (c.WMIsPLArray(list) != 0) return list;
            c.WMReleasePropList(list);
        }
        return c.WMCreatePLArray(null).?;
    }
};

extern "c" fn execvp(file: [*:0]const u8, arguments: [*:null]const ?[*:0]const u8) c_int;
