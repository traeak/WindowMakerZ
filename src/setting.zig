//! One setting of the file WindowMaker, and the kinds of values that it can have.

const fonts = @import("fonts.zig");
const std = @import("std");
const common = @import("common.zig");
const textures = @import("settingtextures.zig");
const colors = @import("x11/colors.zig");
const cursors = @import("x11/cursors.zig");
const geometry = @import("geometry.zig");
const imagefile = @import("imagefile.zig");
const keyboard = @import("x11/keyboard.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const texture_zig = @import("texture.zig");
const tr = common.tr;
const c = common.c;
const gpa = common.gpa;
const Plist = @import("base").proplist.PropList;

pub const Setting = struct {
    key: [:0]const u8,
    /// As it would be in a file of the old format. It has to be right.
    default: [:0]const u8,
    /// Returns nothing if neither the value nor the default can be used.
    apply: *const fn (Context, *Plist) ?Refresh,
    /// Its number in keybindings.zig, if it is a shortcut.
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
    /// All workspaces have the same background now.
    background_helper_unused: bool = false,
    _: u1 = 0,

    pub fn with(one: Refresh, other: Refresh) Refresh {
        return @bitCast(@as(u16, @bitCast(one)) | @as(u16, @bitCast(other)));
    }
};

/// Whose value is read, and for which screen. There is none yet for the settings that stay until a restart.
pub const Context = struct {
    screen: ?*screens.Screen,
    setting: *const Setting,
    default: *Plist,

    /// The value, or the default if it is no text.
    pub fn text(context: Context, value: *Plist, kind: [*:0]const u8) [:0]const u8 {
        if (value.text()) |string| return string;
        context.wrongFormat(kind);
        context.useDefault();
        return context.default.text().?;
    }

    fn wrongFormat(context: Context, kind: [*:0]const u8) void {
        common.warning(@src(), tr("Wrong option format for key \"%s\". Should be %s."), .{ context.setting.key.ptr, kind });
    }

    fn useDefault(context: Context) void {
        common.warning(@src(), tr("using default \"%s\" instead"), .{context.setting.default.ptr});
    }

    /// The same without the quotation marks.
    fn useDefaultText(context: Context) [:0]const u8 {
        const default = context.default.text().?;
        common.warning(@src(), tr("using default \"%s\" instead"), .{default.ptr});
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

/// Keeps the value in preferences.zig.
pub fn In(comptime field: []const u8) type {
    return struct {
        pub fn use(value: anytype) Refresh {
            const place = &@field(preferences, field);
            place.* = switch (@TypeOf(value)) {
                c_int => @bitCast(value),
                else => value,
            };
            return .{};
        }
    };
}

/// The same, and then does something.
pub fn InThen(comptime field: []const u8, comptime then: fn (*screens.Screen) Refresh) type {
    return struct {
        pub fn use(screen: *screens.Screen, value: anytype) Refresh {
            return In(field).use(value).with(then(screen));
        }
    };
}

/// Like In, for texts that are only used here.
pub fn OwnedIn(comptime field: []const u8) type {
    return struct {
        pub fn use(value: [:0]u8) Refresh {
            const place = &@field(preferences, field);
            if (place.* != null) common.free(place.*);
            place.* = value.ptr;
            return .{};
        }
    };
}

// Kinds of values

pub fn flag(context: Context, value: *Plist) ?bool {
    const string = context.text(value, "Boolean");
    if (truth(string)) |is_true| return is_true;
    common.warning(@src(), tr("can't convert \"%s\" to boolean for key \"%s\""), .{ string.ptr, context.setting.key.ptr });
    return truth(context.useDefaultText());
}

fn truth(word: [:0]const u8) ?bool {
    const eql = std.ascii.eqlIgnoreCase;
    if (eql(word, "y") or eql(word, "yes")) return true;
    if (eql(word, "n") or eql(word, "no")) return false;
    return (integer(word) orelse return null) != 0;
}

/// It can be octal or hexadecimal, and there can be something behind it.
fn integer(string: [*:0]const u8) ?c_int {
    var result: c_int = undefined;
    return if (c.sscanf(string, "%i", &result) == 1) result else null;
}

pub fn number(context: Context, value: *Plist) ?c_int {
    const string = context.text(value, "Integer");
    if (integer(string)) |result| return result;
    common.warning(@src(), tr("can't convert \"%s\" to integer for key \"%s\""), .{ string.ptr, context.setting.key.ptr });
    return integer(context.useDefaultText());
}

pub fn text(context: Context, value: *Plist) ?[:0]u8 {
    return gpa.dupeSentinel(u8, context.text(value, "String"), 0) catch common.oom();
}

/// Not more than a third of the screen.
pub const coordinates = orDefault(struct {
    fn attempt(context: Context, value: *Plist) ?geometry.Point {
        const key = context.setting.key.ptr;
        const items = value.items() orelse {
            context.wrongFormat("Coordinate");
            return null;
        };
        if (items.len != 2) {
            common.warning(@src(), tr("Incorrect number of elements in array for key \"%s\"."), .{key});
            return null;
        }
        var texts: [2][:0]const u8 = undefined;
        for (&texts, items) |*string, item| string.* = item.text() orelse {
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

/// What comes after something that is no text is not used.
pub const paths = orDefault(struct {
    fn attempt(context: Context, value: *Plist) ?[:0]u8 {
        const kind = "an array of paths";
        const items = value.items() orelse {
            context.wrongFormat(kind);
            return null;
        };
        var all: std.ArrayList(u8) = .empty;
        defer all.deinit(gpa);
        const count = for (items, 0..) |item, i| {
            const path = item.text() orelse break i;
            if (i > 0) all.append(gpa, ':') catch common.oom();
            all.appendSlice(gpa, path) catch common.oom();
        } else items.len;
        if (count == 0) {
            context.wrongFormat(kind);
            return null;
        }
        return all.toOwnedSliceSentinel(gpa, 0) catch common.oom();
    }
}.attempt);

pub fn Name(comptime Value: type) type {
    return struct {
        name: [:0]const u8,
        value: Value,
        /// Another name for a value that already has one.
        is_alias: bool = false,
    };
}

/// One of the names, in capitals or not. `names` is a pointer to an array of Name().
pub fn choice(comptime key: [:0]const u8, comptime default: [:0]const u8, comptime names: anytype, comptime use: anytype) Setting {
    const values = struct {
        const Value = @TypeOf(names[0].value);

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

        fn valueOf(string: []const u8) ?Value {
            inline for (names) |name| if (std.ascii.eqlIgnoreCase(name.name, string)) return name.value;
            return null;
        }

        fn read(context: Context, value: *Plist) ?Value {
            const string = value.text() orelse "(unknown)";
            if (valueOf(string)) |result| return result;
            common.warning(
                @src(),
                tr("wrong option value for key \"%s\"; got \"%s\", should be one of %s."),
                .{ key.ptr, string.ptr, all.ptr },
            );
            context.useDefault();
            return usual;
        }
    };
    return make(key, default, values.read, use);
}

pub const texture = orDefault(textureOnce);

fn textureOnce(context: Context, value: *Plist) ?*texture_zig.Texture {
    if (value.items() == null) {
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
    fn attempt(context: Context, value: *Plist) ?texture_zig.Solid {
        if (value.items() != null and !isNamed(value, "solid")) {
            context.wrongFormat("Solid Texture");
            return null;
        }
        const made = textureOnce(context, value) orelse return null;
        defer texture_zig.wTextureDestroy(made);
        return made.fill.solid;
    }
}.attempt);

/// An array that begins with this word.
fn isNamed(value: *const Plist, name: []const u8) bool {
    return std.ascii.eqlIgnoreCase(value.textAt(0) orelse return false, name);
}

/// What wmsetbg gets.
pub const Background = struct {
    /// The array of a texture, which wmsetbg looks at.
    texture: ?*Plist,
};

pub const background = orDefault(struct {
    fn attempt(context: Context, value: *Plist) ?Background {
        const items = value.items() orelse {
            context.wrongFormat("Texture or None");
            return null;
        };
        if (items.len == 0) return .{ .texture = null };
        if (items[0].text() == null) {
            common.warning(@src(), tr("Wrong type for workspace background. Should be a texture type."), .{});
            return null;
        }
        return .{ .texture = if (isNamed(value, "None")) null else value };
    }
}.attempt);

/// One for each workspace. Those that are no textures are no reason to use the default.
pub const backgrounds = orDefault(struct {
    fn attempt(context: Context, value: *Plist) ?*Plist {
        const items = value.items() orelse {
            context.wrongFormat("an array of textures");
            return null;
        };
        var i = items.len;
        while (i > 0) {
            i -= 1;
            if (items[i].items() == null)
                common.warning(@src(), tr("Wrong type for background of workspace %i. Should be a texture."), .{common.cast(c_int, i)});
        }
        return value;
    }
}.attempt);

pub fn font(context: Context, value: *Plist) ?*fonts.Font {
    const name = context.text(value, "Font");
    return fonts.chosen(name) orelse fonts.chosen("fixed") orelse {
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
    if (colors.wParseColor(name, &result) == 0) {
        common.warning(@src(), tr("could not parse color \"%s\""), .{name});
        common.warning(@src(), tr("could not get color for key \"%s\""), .{context.setting.key.ptr});
        return null;
    }
    return colors.wShownColor(context.screen.?, result);
}

pub fn modifier(context: Context, value: *Plist) ?c_int {
    const name = context.text(value, "Modifier Key");
    if (modifierNamed(name)) |mask| return mask;
    common.warning(@src(), tr("%s: modifier key %s is not valid"), .{ context.setting.key.ptr, name.ptr });
    return modifierNamed(context.useDefaultText());
}

pub fn modifierNamed(name: [*:0]const u8) ?c_int {
    const mask = keyboard.wModifierNamed(name);
    return if (mask < 0) null else mask;
}

/// Whoever uses it has to look at what it is.
pub fn anything(_: Context, value: *Plist) ?*Plist {
    return value;
}

pub const cursor = orDefault(struct {
    fn attempt(context: Context, value: *Plist) ?c.Cursor {
        const items = value.items() orelse {
            context.wrongFormat("cursor specification");
            return null;
        };
        return cursorOf(items) orelse {
            common.warning(@src(), tr("Error in cursor specification for key \"%s\""), .{context.setting.key.ptr});
            return null;
        };
    }
}.attempt);

/// (none), (builtin, <name>) or (bitmap, <file>, <file of the mask>)
fn cursorOf(items: []const *Plist) ?c.Cursor {
    const Kind = enum { none, builtin, bitmap };
    if (items.len == 0) return null;
    const word = items[0].text() orelse return null;
    const kind = for (std.enums.values(Kind)) |kind| {
        if (std.ascii.eqlIgnoreCase(word, @tagName(kind))) break kind;
    } else return null;

    const count: usize = switch (kind) {
        .none => return c.None,
        .builtin => 2,
        .bitmap => 3,
    };
    if (items.len != count) {
        common.warning(@src(), tr("bad number of arguments in cursor specification"), .{});
        return null;
    }
    var result: c.Cursor = c.None;
    if (kind == .builtin) {
        const name = items[1].text() orelse return null;
        if (cursors.wFindCursor(name, &result) != 0) return result;
        common.warning(@src(), tr("unknown builtin cursor name \"%s\""), .{name.ptr});
        return null;
    }
    const image = cursorFile(items[1]) orelse return null;
    defer common.free(image);
    const mask = cursorFile(items[2]) orelse return null;
    defer common.free(mask);
    return if (cursors.wReadCursor(image, mask, &result) != 0) result else null;
}

fn cursorFile(value: *const Plist) ?[*:0]u8 {
    const name = value.text() orelse return null;
    return imagefile.FindImage(preferences.pixmap_path, name) orelse {
        common.warning(@src(), tr("could not find cursor bitmap file \"%s\""), .{name.ptr});
        return null;
    };
}
