//! One setting of the file WindowMaker, and the kinds of values that it can have.

const std = @import("std");
const common = @import("common.zig");
const plist = @import("plist.zig");
const textures = @import("settingtextures.zig");
const tr = common.tr;
const c = common.c;
const gpa = common.gpa;
const Plist = c.WMPropList;

pub const Setting = struct {
    key: [:0]const u8,
    /// As it would be in a file of the old format. It has to be right.
    default: [:0]const u8,
    /// Returns nothing if neither the value nor the default can be used.
    apply: *const fn (Context, *Plist) ?Refresh,
    /// Its number in wKeyBindings, if it is a shortcut.
    shortcut: ?usize = null,
};

/// What has to be drawn again.
pub const Refresh = packed struct(u16) {
    window_textures: bool = false,
    window_title_color: bool = false,
    window_font: bool = false,
    menu_texture: bool = false,
    menu_font: bool = false,
    menu_color: bool = false,
    menu_title_texture: bool = false,
    menu_title_font: bool = false,
    menu_title_color: bool = false,
    icon_tile: bool = false,
    icon_font: bool = false,
    icon_title_color: bool = false,
    icon_title_back: bool = false,
    workspace_menu: bool = false,
    _: u2 = 0,

    pub fn with(one: Refresh, other: Refresh) Refresh {
        return @bitCast(@as(u16, @bitCast(one)) | @as(u16, @bitCast(other)));
    }
};

/// Whose value is read, and for which screen. There is none yet for the settings that stay until a restart.
pub const Context = struct {
    screen: ?*c.WScreen,
    setting: *const Setting,
    default: *Plist,

    /// The value, or the default if it is no text.
    pub fn text(context: Context, value: *Plist, kind: [*:0]const u8) [*:0]const u8 {
        if (plist.textOf(value)) |string| return string;
        context.wrongFormat(kind);
        context.useDefault();
        return plist.textOf(context.default).?;
    }

    fn wrongFormat(context: Context, kind: [*:0]const u8) void {
        common.warning(@src(), tr("Wrong option format for key \"%s\". Should be %s."), .{ context.setting.key.ptr, kind });
    }

    fn useDefault(context: Context) void {
        common.warning(@src(), tr("using default \"%s\" instead"), .{context.setting.default.ptr});
    }

    /// The same without the quotation marks.
    fn useDefaultText(context: Context) [*:0]const u8 {
        const default = plist.textOf(context.default).?;
        common.warning(@src(), tr("using default \"%s\" instead"), .{default});
        return default;
    }
};

/// `read` makes something of the value, `use` is called with that, and with the screen if it takes two arguments.
pub fn make(comptime key: [:0]const u8, comptime default: [:0]const u8, comptime read: anytype, comptime use: anytype) Setting {
    return .{ .key = key, .default = default, .apply = struct {
        fn apply(context: Context, value: *Plist) ?Refresh {
            const result = read(context, value) orelse return null;
            return if (@typeInfo(@TypeOf(use)).@"fn".param_types.len == 1) use(result) else use(context.screen.?, result);
        }
    }.apply };
}

/// Tries the default after the value.
fn orDefault(comptime attempt: anytype) @TypeOf(attempt) {
    return struct {
        fn read(context: Context, value: *Plist) @typeInfo(@TypeOf(attempt)).@"fn".return_type.? {
            if (attempt(context, value)) |result| return result;
            context.useDefault();
            return attempt(context, context.default);
        }
    }.read;
}

// Where the values go

/// Keeps the value in wPreferences.
pub fn In(comptime field: []const u8) type {
    return struct {
        pub fn use(value: anytype) Refresh {
            const place = &@field(c.wPreferences, field);
            place.* = switch (@TypeOf(value)) {
                bool => @intFromBool(value),
                c_int, i8 => @bitCast(value),
                else => value,
            };
            return .{};
        }
    };
}

/// The same, and then does something.
pub fn InThen(comptime field: []const u8, comptime then: fn (*c.WScreen) Refresh) type {
    return struct {
        pub fn use(screen: *c.WScreen, value: anytype) Refresh {
            return In(field).use(value).with(then(screen));
        }
    };
}

/// Like In, for texts that are only used here.
pub fn OwnedIn(comptime field: []const u8) type {
    return struct {
        pub fn use(value: [:0]u8) Refresh {
            const place = &@field(c.wPreferences, field);
            if (place.* != null) c.wfree(place.*);
            place.* = value.ptr;
            return .{};
        }
    };
}

// Kinds of values

pub fn flag(context: Context, value: *Plist) ?bool {
    const string = context.text(value, "Boolean");
    if (truth(string)) |is_true| return is_true;
    common.warning(@src(), tr("can't convert \"%s\" to boolean for key \"%s\""), .{ string, context.setting.key.ptr });
    return truth(context.useDefaultText());
}

fn truth(string: [*:0]const u8) ?bool {
    const word = std.mem.span(string);
    const eql = std.ascii.eqlIgnoreCase;
    if (eql(word, "y") or eql(word, "yes")) return true;
    if (eql(word, "n") or eql(word, "no")) return false;
    return (integer(string) orelse return null) != 0;
}

/// It can be octal or hexadecimal, and there can be something behind it.
fn integer(string: [*:0]const u8) ?c_int {
    var result: c_int = undefined;
    return if (c.sscanf(string, "%i", &result) == 1) result else null;
}

pub fn number(context: Context, value: *Plist) ?c_int {
    const string = context.text(value, "Integer");
    if (integer(string)) |result| return result;
    common.warning(@src(), tr("can't convert \"%s\" to integer for key \"%s\""), .{ string, context.setting.key.ptr });
    return integer(context.useDefaultText());
}

pub fn text(context: Context, value: *Plist) ?[:0]u8 {
    return gpa.dupeSentinel(u8, std.mem.span(context.text(value, "String")), 0) catch common.oom();
}

/// Not more than a third of the screen.
pub const coordinates = orDefault(struct {
    fn attempt(context: Context, value: *Plist) ?c.WCoord {
        const key = context.setting.key.ptr;
        if (c.WMIsPLArray(value) == 0) {
            context.wrongFormat("Coordinate");
            return null;
        }
        if (c.WMGetPropListItemCount(value) != 2) {
            common.warning(@src(), tr("Incorrect number of elements in array for key \"%s\"."), .{key});
            return null;
        }
        var texts: [2][*:0]const u8 = undefined;
        for (&texts, 0..) |*string, i| string.* = textAt(value, i) orelse {
            common.warning(@src(), tr("Wrong value for key \"%s\". Should be Coordinate."), .{key});
            return null;
        };
        const x = integer(texts[0]);
        const y = integer(texts[1]);
        if (x == null or y == null) {
            common.warning(@src(), tr("can't convert array to integers for \"%s\"."), .{key});
            return null;
        }
        const screen = context.screen.?;
        return .{ .x = inFirstThird(x.?, screen.scr_width), .y = inFirstThird(y.?, screen.scr_height) };
    }
}.attempt);

fn inFirstThird(position: c_int, length: c_int) c_int {
    return @max(0, @min(position, @divTrunc(length, 3)));
}

/// The element of an array, if it is a text.
pub fn textAt(array: *Plist, index: usize) ?[*:0]const u8 {
    return plist.textOf(c.WMGetFromPLArray(array, @intCast(index)));
}

/// What comes after something that is no text is not used.
pub const paths = orDefault(struct {
    fn attempt(context: Context, value: *Plist) ?[:0]u8 {
        const kind = "an array of paths";
        if (c.WMIsPLArray(value) == 0) {
            context.wrongFormat(kind);
            return null;
        }
        var all: std.ArrayList(u8) = .empty;
        defer all.deinit(gpa);
        var i: usize = 0;
        while (textAt(value, i)) |path| : (i += 1) {
            if (i > 0) all.append(gpa, ':') catch common.oom();
            all.appendSlice(gpa, std.mem.span(path)) catch common.oom();
        }
        if (i == 0) {
            context.wrongFormat(kind);
            return null;
        }
        return all.toOwnedSliceSentinel(gpa, 0) catch common.oom();
    }
}.attempt);

pub const Name = struct {
    name: [:0]const u8,
    value: comptime_int,
    /// Another name for a value that already has one.
    is_alias: bool = false,
};

/// One of the names, in capitals or not.
pub fn choice(comptime key: [:0]const u8, comptime default: [:0]const u8, comptime names: []const Name, comptime use: anytype) Setting {
    const values = struct {
        const all = blk: {
            var result: [:0]const u8 = "";
            for (names) |name| {
                if (!name.is_alias) result = result ++ (if (result.len > 0) ", " else "") ++ "\"" ++ name.name ++ "\"";
            }
            break :blk result;
        };

        const usual = blk: {
            @setEvalBranchQuota(20_000);
            break :blk valueOf(default) orelse @compileError(key ++ " cannot be " ++ default);
        };

        fn valueOf(string: []const u8) ?i8 {
            inline for (names) |name| if (std.ascii.eqlIgnoreCase(name.name, string)) return name.value;
            return null;
        }

        fn read(context: Context, value: *Plist) ?i8 {
            const string = plist.textOf(value);
            if (string) |name| if (valueOf(std.mem.span(name))) |result| return result;
            common.warning(
                @src(),
                tr("wrong option value for key \"%s\"; got \"%s\", should be one of %s."),
                .{ key.ptr, string orelse "(unknown)", all.ptr },
            );
            context.useDefault();
            return usual;
        }
    };
    return make(key, default, values.read, use);
}

pub const texture = orDefault(textureOnce);

fn textureOnce(context: Context, value: *Plist) ?*c.WTexture {
    if (c.WMIsPLArray(value) == 0) {
        context.wrongFormat("Texture");
        return null;
    }
    return textures.make(context.screen.?, value) orelse {
        common.warning(@src(), tr("Error in texture specification for key \"%s\""), .{context.setting.key.ptr});
        return null;
    };
}

/// A texture of only one color.
pub const solid = orDefault(struct {
    fn attempt(context: Context, value: *Plist) ?*c.WTexSolid {
        if (c.WMIsPLArray(value) != 0 and !isNamed(value, "solid")) {
            context.wrongFormat("Solid Texture");
            return null;
        }
        return @ptrCast(textureOnce(context, value) orelse return null);
    }
}.attempt);

fn isNamed(array: *Plist, name: []const u8) bool {
    return std.ascii.eqlIgnoreCase(std.mem.span(textAt(array, 0) orelse return false), name);
}

/// What wmsetbg gets.
pub const Background = struct {
    /// The array of a texture, which wmsetbg looks at.
    texture: ?*Plist,
};

pub const background = orDefault(struct {
    fn attempt(context: Context, value: *Plist) ?Background {
        if (c.WMIsPLArray(value) == 0) {
            context.wrongFormat("Texture or None");
            return null;
        }
        if (c.WMGetPropListItemCount(value) == 0) return .{ .texture = null };
        if (textAt(value, 0) == null) {
            common.warning(@src(), tr("Wrong type for workspace background. Should be a texture type."), .{});
            return null;
        }
        return .{ .texture = if (isNamed(value, "None")) null else value };
    }
}.attempt);

/// One for each workspace. Those that are no textures are no reason to use the default.
pub const backgrounds = orDefault(struct {
    fn attempt(context: Context, value: *Plist) ?*Plist {
        if (c.WMIsPLArray(value) == 0) {
            context.wrongFormat("an array of textures");
            return null;
        }
        var i = c.WMGetPropListItemCount(value);
        while (i > 0) {
            i -= 1;
            if (c.WMIsPLArray(c.WMGetFromPLArray(value, i)) == 0)
                common.warning(@src(), tr("Wrong type for background of workspace %i. Should be a texture."), .{i});
        }
        return value;
    }
}.attempt);

pub fn font(context: Context, value: *Plist) ?*c.WMFont {
    const name = context.text(value, "Font");
    const screen = context.screen.?.wmscreen;
    return c.WMCreateFont(screen, name) orelse c.WMCreateFont(screen, "fixed") orelse {
        common.fatal(@src(), tr("could not load any usable font!!!"), .{});
        c.exit(1);
    };
}

pub fn color(context: Context, value: *Plist) ?c.RColor {
    const name = context.text(value, "Color");
    return colorNamed(context, name) orelse colorNamed(context, context.useDefaultText());
}

fn colorNamed(context: Context, name: [*:0]const u8) ?c.RColor {
    var result: c.RColor = undefined;
    if (c.wParseColor(name, &result) == 0) {
        common.warning(@src(), tr("could not parse color \"%s\""), .{name});
        common.warning(@src(), tr("could not get color for key \"%s\""), .{context.setting.key.ptr});
        return null;
    }
    return c.wShownColor(context.screen.?, result);
}

pub fn modifier(context: Context, value: *Plist) ?c_int {
    const name = context.text(value, "Modifier Key");
    if (modifierNamed(name)) |mask| return mask;
    common.warning(@src(), tr("%s: modifier key %s is not valid"), .{ context.setting.key.ptr, name });
    return modifierNamed(context.useDefaultText());
}

pub fn modifierNamed(name: [*:0]const u8) ?c_int {
    const mask = c.wModifierNamed(name);
    return if (mask < 0) null else mask;
}

/// Whoever uses it has to look at what it is.
pub fn anything(_: Context, value: *Plist) ?*Plist {
    return value;
}

pub const cursor = orDefault(struct {
    fn attempt(context: Context, value: *Plist) ?c.WCursor {
        if (c.WMIsPLArray(value) == 0) {
            context.wrongFormat("cursor specification");
            return null;
        }
        return cursorOf(value) orelse {
            common.warning(@src(), tr("Error in cursor specification for key \"%s\""), .{context.setting.key.ptr});
            return null;
        };
    }
}.attempt);

/// (none), (builtin, <name>) or (bitmap, <file>, <file of the mask>)
fn cursorOf(list: *Plist) ?c.WCursor {
    const Kind = enum { none, builtin, bitmap };
    const kind = inline for (comptime std.enums.values(Kind)) |kind| {
        if (isNamed(list, @tagName(kind))) break kind;
    } else return null;

    const count: c_int = switch (kind) {
        .none => return c.None,
        .builtin => 2,
        .bitmap => 3,
    };
    if (c.WMGetPropListItemCount(list) != count) {
        common.warning(@src(), tr("bad number of arguments in cursor specification"), .{});
        return null;
    }
    var result: c.WCursor = c.None;
    if (kind == .builtin) {
        const name = textAt(list, 1) orelse return null;
        if (c.wFindCursor(name, &result) != 0) return result;
        common.warning(@src(), tr("unknown builtin cursor name \"%s\""), .{name});
        return null;
    }
    const image = cursorFile(list, 1) orelse return null;
    defer c.wfree(image);
    const mask = cursorFile(list, 2) orelse return null;
    defer c.wfree(mask);
    return if (c.wReadCursor(image, mask, &result) != 0) result else null;
}

fn cursorFile(list: *Plist, index: usize) ?[*:0]u8 {
    const name = textAt(list, index) orelse return null;
    return c.FindImage(c.wPreferences.pixmap_path, name) orelse {
        common.warning(@src(), tr("could not find cursor bitmap file \"%s\""), .{name});
        return null;
    };
}
