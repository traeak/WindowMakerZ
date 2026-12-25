//! What the user wants for the windows of single programs: their attributes, icons
//! and first workspaces. It is in the file WMWindowAttributes.

const std = @import("std");
const common = @import("common.zig");
const plist = @import("plist.zig");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;

const PropList = c.WMPropList;

const Attribute = struct { key: [*:0]const u8, field: []const u8 };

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
        c.WMPLSetCaseSensitive(c.True);
        defer c.WMPLSetCaseSensitive(c.False);
        const all: ?*PropList = c.w_global.domain.window_attr.*.dictionary;
        var settings: Settings = .{ .entries = @splat(null) };
        if (instance != null and class != null) {
            const both = nameOf(instance, class);
            defer gpa.free(both);
            settings.entries[0] = get(all, both);
        }
        if (instance) |name| settings.entries[1] = get(all, name);
        if (class) |name| settings.entries[2] = get(all, name);
        if (with_everything) settings.entries[3] = get(all, everything);
        return settings;
    }

    fn value(settings: Settings, key: [*:0]const u8) ?*PropList {
        c.WMPLSetCaseSensitive(c.True);
        defer c.WMPLSetCaseSensitive(c.False);
        for (settings.entries) |entry| if (get(entry, key)) |found| return found;
        return null;
    }

    /// It belongs to the settings, so do not free it.
    fn text(settings: Settings, key: [*:0]const u8) ?[*:0]u8 {
        const found = settings.value(key) orelse return null;
        if (c.WMIsPLString(found) != 0) return c.WMGetFromPLString(found);
        common.warning(@src(), tr("Wrong option format for key \"%s\". Should be %s."), .{ key, "String" });
        return null;
    }
};

fn nameOf(instance: ?[*:0]const u8, class: ?[*:0]const u8) [:0]u8 {
    return std.fmt.allocPrintSentinel(gpa, "{s}.{s}", .{ instance.?, class.? }, 0) catch common.oom();
}

fn get(dictionary: ?*PropList, name: [*:0]const u8) ?*PropList {
    const key = c.WMCreatePLString(name);
    defer c.WMReleasePropList(key);
    return c.WMGetFromPLDictionary(dictionary orelse return null, key);
}

/// Puts the attributes into flags, and which ones there are into defined, if that is
/// not null. With use_default that is all of them.
export fn wDefaultFillAttributes(
    instance: ?[*:0]const u8,
    class: ?[*:0]const u8,
    flags: *c.WWindowAttributes,
    defined: ?*c.WWindowAttributes,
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
export fn wDefaultGetStartWorkspace(screen: *c.WScreen, instance: ?[*:0]const u8, class: ?[*:0]const u8) c_int {
    const name = Settings.of(instance, class, true).text("StartWorkspace") orelse return -1;
    return if (name[0] == 0) -1 else c.wGetWorkspaceNumber(screen, name);
}

// Icons

/// The name of the file as it is in the settings. Do not free it.
export fn wDefaultGetIconFile(instance: ?[*:0]const u8, class: ?[*:0]const u8, use_default: c.Bool) ?[*:0]u8 {
    // The crash dialog may ask before the settings are read
    if (c.w_global.domain.window_attr == null) return null;
    return Settings.of(instance, class, use_default != 0).text("Icon");
}

/// The path of the icon. If there is none, the program at command may bring one along.
export fn get_icon_filename(
    instance: ?[*:0]const u8,
    class: ?[*:0]const u8,
    command: ?[*:0]const u8,
    use_default: c.Bool,
) ?[*:0]u8 {
    if (find(wDefaultGetIconFile(instance, class, use_default))) |path| return path;
    if (command) |program| {
        c.wApplicationExtractDirPackIcon(program, instance, class);
        if (wDefaultGetIconFile(instance, class, c.False)) |file| {
            if (find(file)) |path| return path;
            common.warning(@src(), tr("icon \"%s\" doesn't exist, check your config files"), .{file});
        }
    }
    return if (use_default != 0) get_default_image_path() else null;
}

export fn get_default_image_path() ?[*:0]u8 {
    return find(wDefaultGetIconFile(null, null, c.True));
}

fn find(file: ?[*:0]u8) ?[*:0]u8 {
    return c.FindImage(c.wPreferences.icon_path, file orelse return null);
}

export fn get_rimage_from_file(screen: *c.WScreen, path: ?[*:0]const u8, max_size: c_int) ?*c.RImage {
    const file = path orelse return null;
    const image = c.RLoadImage(screen.rcontext, file, 0);
    if (image == null)
        common.warning(@src(), tr("error loading image file \"%s\": %s"), .{ file, c.RMessageForError(c.RErrorCode) });
    return c.wIconValidateIconSize(image, max_size);
}

export fn get_default_image(screen: *c.WScreen) ?*c.RImage {
    const path = get_default_image_path() orelse return null;
    defer c.wfree(path);
    return get_rimage_from_file(screen, path, c.wPreferences.icon_size) orelse {
        common.warning(@src(), tr("could not find default icon \"%s\""), .{path});
        return null;
    };
}

export fn get_icon_image(screen: *c.WScreen, instance: ?[*:0]const u8, class: ?[*:0]const u8, max_size: c_int) ?*c.RImage {
    const path = get_icon_filename(instance, class, null, c.True);
    defer c.wfree(path);
    return get_rimage_from_file(screen, path, max_size);
}

// Changing settings

/// Without a file the program has no icon of its own any more. The same goes for the
/// one that all windows have.
export fn wDefaultChangeIcon(instance: ?[*:0]const u8, class: ?[*:0]const u8, file: ?[*:0]const u8) void {
    const domain = c.w_global.domain.window_attr;
    if (domain.*.dictionary == null) domain.*.dictionary = c.WMCreatePLDictionary(null, null);
    const all = domain.*.dictionary.?;

    c.WMPLSetCaseSensitive(c.True);
    defer c.WMPLSetCaseSensitive(c.False);
    const both: ?[:0]u8 = if (instance != null and class != null) nameOf(instance, class) else null;
    defer if (both) |name| gpa.free(name);
    const program = c.WMCreatePLString(if (both) |name| name.ptr else instance orelse class orelse everything);
    defer c.WMReleasePropList(program);
    const key = c.WMCreatePLString("Icon");
    defer c.WMReleasePropList(key);

    const own = c.WMGetFromPLDictionary(all, program);
    if (file != null and !isDefaultIcon(all, file.?)) {
        const value = c.WMCreatePLString(file);
        defer c.WMReleasePropList(value);
        if (own != null) {
            c.WMPutInPLDictionary(own, key, value);
        } else {
            const new = c.WMCreatePLDictionary(key, value, @as(?*PropList, null));
            defer c.WMReleasePropList(new);
            c.WMPutInPLDictionary(all, program, new);
        }
    } else if (own != null) c.WMRemoveFromPLDictionary(own, key);
    save();
}

fn isDefaultIcon(all: *PropList, file: [*:0]const u8) bool {
    const icon = get(get(all, everything), "Icon") orelse return false;
    return c.WMIsPLString(icon) != 0 and std.mem.orderZ(u8, c.WMGetFromPLString(icon), file) == .eq;
}

/// Forgets all settings of a program.
export fn wDefaultPurgeInfo(instance: ?[*:0]const u8, class: ?[*:0]const u8) void {
    c.WMPLSetCaseSensitive(c.True);
    defer c.WMPLSetCaseSensitive(c.False);
    const name = nameOf(instance, class);
    defer gpa.free(name);
    const program = c.WMCreatePLString(name);
    defer c.WMReleasePropList(program);

    const all = c.w_global.domain.window_attr.*.dictionary;
    if (c.WMGetFromPLDictionary(all, program) == null) return;
    c.WMRemoveFromPLDictionary(all, program);
    save();
}

fn save() void {
    if (!c.wPreferences.flags.noupdates) plist.save(c.w_global.domain.window_attr);
}
