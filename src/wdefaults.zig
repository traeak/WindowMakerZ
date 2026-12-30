//! What the user wants for the windows of single programs: their attributes, icons
//! and first workspaces. It is in the file WMWindowAttributes.

const std = @import("std");
const common = @import("common.zig");
const icons = @import("icon.zig");
const imagefile = @import("imagefile.zig");
const plist = @import("plist.zig");
const appicons = @import("appicon.zig");
const attributes_zig = @import("attributes.zig");
const global = @import("global.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const workspaces = @import("workspace.zig");
const proplist = @import("base").proplist;
const PropList = proplist.PropList;
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;

const Attribute = struct { key: [:0]const u8, field: []const u8 };

const attributes = [_]Attribute{
    .{ .key = "NoTitlebar", .field = "no_titlebar" },
    .{ .key = "NoResizebar", .field = "no_resizebar" },
    .{ .key = "NoMiniaturizeButton", .field = "no_miniaturize_button" },
    .{ .key = "NoMiniaturizable", .field = "no_miniaturizable" },
    .{ .key = "NoCloseButton", .field = "no_close_button" },
    .{ .key = "NoBorder", .field = "no_border" },
    .{ .key = "NoHideOthers", .field = "no_hide_others" },
    .{ .key = "NoMouseBindings", .field = "no_bind_mouse" },
    .{ .key = "NoKeyBindings", .field = "no_bind_keys" },
    .{ .key = "NoAppIcon", .field = "no_appicon" },
    .{ .key = "SharedAppIcon", .field = "shared_appicon" },
    .{ .key = "KeepOnTop", .field = "floating" },
    .{ .key = "KeepOnBottom", .field = "sunken" },
    .{ .key = "Omnipresent", .field = "omnipresent" },
    .{ .key = "SkipWindowList", .field = "skip_window_list" },
    .{ .key = "SkipSwitchPanel", .field = "skip_switchpanel" },
    .{ .key = "KeepInsideScreen", .field = "dont_move_off" },
    .{ .key = "Unfocusable", .field = "no_focusable" },
    .{ .key = "AlwaysUserIcon", .field = "always_user_icon" },
    .{ .key = "StartMiniaturized", .field = "start_miniaturized" },
    .{ .key = "StartHidden", .field = "start_hidden" },
    .{ .key = "StartMaximized", .field = "start_maximized" },
    .{ .key = "DontSaveSession", .field = "dont_save_session" },
    .{ .key = "EmulateAppIcon", .field = "emulate_appicon" },
    .{ .key = "FocusAcrossWorkspace", .field = "focus_across_wksp" },
    .{ .key = "FullMaximize", .field = "full_maximize" },
    .{ .key = "IgnoreDecorationChanges", .field = "ignore_decoration_changes" },
} ++ if (@hasDecl(c, "XKB_BUTTON_HINT")) [_]Attribute{
    .{ .key = "NoLanguageButton", .field = "no_language_button" },
} else [_]Attribute{};

/// Those for all windows.
const everything = "*";

// Finding settings

/// The settings that can be for a window. The first that has a value counts.
const Settings = struct {
    entries: [4]?*PropList,

    /// The names of programs must have the same case.
    fn of(instance: ?[*:0]const u8, class: ?[*:0]const u8, with_everything: bool) Settings {
        proplist.case_sensitive = true;
        defer proplist.case_sensitive = false;
        const all = plist.of(global.domain.window_attr.*.dictionary);
        var settings: Settings = .{ .entries = @splat(null) };
        if (instance != null and class != null) {
            const both = nameOf(instance, class);
            defer gpa.free(both);
            settings.entries[0] = get(all, both);
        }
        if (instance) |name| settings.entries[1] = get(all, std.mem.span(name));
        if (class) |name| settings.entries[2] = get(all, std.mem.span(name));
        if (with_everything) settings.entries[3] = get(all, everything);
        return settings;
    }

    fn value(settings: Settings, key: [:0]const u8) ?*PropList {
        proplist.case_sensitive = true;
        defer proplist.case_sensitive = false;
        for (settings.entries) |entry| if (get(entry, key)) |found| return found;
        return null;
    }

    /// It belongs to the settings, so do not free it.
    fn text(settings: Settings, key: [:0]const u8) ?[:0]const u8 {
        const found = settings.value(key) orelse return null;
        if (found.text()) |string| return string;
        common.warning(@src(), tr("Wrong option format for key \"%s\". Should be %s."), .{ key.ptr, "String" });
        return null;
    }
};

fn nameOf(instance: ?[*:0]const u8, class: ?[*:0]const u8) [:0]u8 {
    return std.fmt.allocPrintSentinel(gpa, "{s}.{s}", .{ instance.?, class.? }, 0) catch common.oom();
}

fn get(dictionary: ?*PropList, name: [:0]const u8) ?*PropList {
    return (dictionary orelse return null).get(name);
}

/// Puts the attributes into flags, and which ones there are into defined, if that is
/// not null. With use_default that is all of them.
pub fn wDefaultFillAttributes(
    instance: ?[*:0]const u8,
    class: ?[*:0]const u8,
    flags: *attributes_zig.Attributes,
    defined: ?*attributes_zig.Attributes,
    use_default: c.Bool,
) void {
    const settings: Settings = .of(instance, class, use_default != 0);
    inline for (attributes) |attribute| {
        const value = settings.value(attribute.key);
        if (value != null or use_default != 0) {
            @field(flags, attribute.field) = value != null and plist.isTrue(value);
            if (defined) |mask| @field(mask, attribute.field) = true;
        }
    }
}

/// Returns -1 if the user has not chosen one. There may be no such workspace.
pub fn wDefaultGetStartWorkspace(screen: *screens.Screen, instance: ?[*:0]const u8, class: ?[*:0]const u8) c_int {
    const name = Settings.of(instance, class, true).text("StartWorkspace") orelse return -1;
    return if (name.len == 0) -1 else workspaces.wGetWorkspaceNumber(screen, name);
}

// Icons

/// The name of the file as it is in the settings. Do not free it.
pub fn wDefaultGetIconFile(instance: ?[*:0]const u8, class: ?[*:0]const u8, use_default: c.Bool) ?[*:0]u8 {
    // The crash dialog may ask before the settings are read
    if (global.domain.window_attr == null) return null;
    const file = Settings.of(instance, class, use_default != 0).text("Icon") orelse return null;
    return @constCast(file.ptr);
}

/// The path of the icon. If there is none, the program at command may bring one along.
pub fn get_icon_filename(
    instance: ?[*:0]const u8,
    class: ?[*:0]const u8,
    command: ?[*:0]const u8,
    use_default: c.Bool,
) ?[*:0]u8 {
    if (find(wDefaultGetIconFile(instance, class, use_default))) |path| return path;
    if (command) |program| {
        appicons.wApplicationExtractDirPackIcon(program, instance, class);
        if (wDefaultGetIconFile(instance, class, c.False)) |file| {
            if (find(file)) |path| return path;
            common.warning(@src(), tr("icon \"%s\" doesn't exist, check your config files"), .{file});
        }
    }
    return if (use_default != 0) get_default_image_path() else null;
}

fn get_default_image_path() ?[*:0]u8 {
    return find(wDefaultGetIconFile(null, null, c.True));
}

fn find(file: ?[*:0]u8) ?[*:0]u8 {
    return imagefile.FindImage(preferences.icon_path, file orelse return null);
}

pub fn get_rimage_from_file(screen: *screens.Screen, path: ?[*:0]const u8, max_size: c_int) ?*c.RImage {
    const file = path orelse return null;
    const image = c.RLoadImage(screen.rcontext, file, 0);
    if (image == null)
        common.warning(@src(), tr("error loading image file \"%s\": %s"), .{ file, c.RMessageForError(c.RErrorCode) });
    return icons.wIconValidateIconSize(image, max_size);
}

pub fn get_default_image(screen: *screens.Screen) ?*c.RImage {
    const path = get_default_image_path() orelse return null;
    defer common.free(path);
    return get_rimage_from_file(screen, path, preferences.icon_size) orelse {
        common.warning(@src(), tr("could not find default icon \"%s\""), .{path});
        return null;
    };
}

pub fn get_icon_image(screen: *screens.Screen, instance: ?[*:0]const u8, class: ?[*:0]const u8, max_size: c_int) ?*c.RImage {
    const path = get_icon_filename(instance, class, null, c.True);
    defer common.free(path);
    return get_rimage_from_file(screen, path, max_size);
}

// Changing settings

/// Without a file the program has no icon of its own any more. The same goes for the
/// one that all windows have.
pub fn wDefaultChangeIcon(instance: ?[*:0]const u8, class: ?[*:0]const u8, file: ?[*:0]const u8) void {
    proplist.case_sensitive = true;
    defer proplist.case_sensitive = false;
    const all = plist.of(global.domain.window_attr.*.dictionary).?;
    const both: ?[:0]u8 = if (instance != null and class != null) nameOf(instance, class) else null;
    defer if (both) |name| gpa.free(name);
    const program = both orelse std.mem.span(instance orelse class orelse everything);

    const own = all.get(program);
    if (file != null and !isDefaultIcon(all, std.mem.span(file.?))) {
        const value: *PropList = .createString(std.mem.span(file.?));
        defer value.release();
        if (own) |settings| {
            settings.set("Icon", value);
        } else {
            const new: *PropList = .create(.{ .dictionary = .empty });
            defer new.release();
            new.set("Icon", value);
            all.set(program, new);
        }
    } else if (own) |settings| settings.unset("Icon");
    save();
}

fn isDefaultIcon(all: *const PropList, file: []const u8) bool {
    const icon = get(all.get(everything), "Icon") orelse return false;
    return std.mem.eql(u8, icon.text() orelse return false, file);
}

/// Forgets all settings of a program.
pub fn wDefaultPurgeInfo(instance: ?[*:0]const u8, class: ?[*:0]const u8) void {
    proplist.case_sensitive = true;
    defer proplist.case_sensitive = false;
    const name = nameOf(instance, class);
    defer gpa.free(name);

    const all = plist.of(global.domain.window_attr.*.dictionary).?;
    if (all.get(name) == null) return;
    all.unset(name);
    save();
}

fn save() void {
    if (!preferences.flags.noupdates) plist.save(global.domain.window_attr);
}
