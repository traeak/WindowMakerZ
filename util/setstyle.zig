//! Takes over a style or a theme into the settings.

const std = @import("std");
const common = @import("common.zig");
const fonts = @import("fonts.zig");
const plist = @import("plist.zig");
const style_file = @import("style.zig");
const c = common.c;
const gpa = common.gpa;
const Command = @import("command.zig").Command;
const PropList = plist.PropList;

const command: Command = .{
    .usage = "[OPTIONS] FILE",
    .help =
    \\Reads style/theme configuration from FILE and updates Window Maker.
    \\
    \\  --no-fonts          ignore font related options
    \\  --no-cursors        ignore cursor related options
    \\  --ignore <option>   ignore changes in the specified option
    \\  -h, --help          display this help and exit
    \\  -v, --version       output version information and exit
    ,
    .options = &([_]c.option{
        Command.option("no-fonts", 'f'),
        Command.option("no-cursors", 'c'),
        .{ .name = "ignore", .has_arg = c.required_argument, .flag = null, .val = 'i' },
    } ++ Command.standard_options),
};

const Ignored = struct {
    fonts: bool = false,
    cursors: bool = false,
    names: [128][*:0]const u8 = undefined,
    count: usize = 0,
};

pub export fn main(count: c_int, all: [*][*:0]u8) c_int {
    const arguments = all[0..@intCast(count)];
    const program = arguments[0];
    var ignored: Ignored = .{};
    while (command.next(arguments)) |option| switch (option) {
        'f' => ignored.fonts = true,
        'c' => ignored.cursors = true,
        else => {
            if (ignored.count == ignored.names.len) {
                _ = c.printf("Maximum %d `ignore' arguments\n", @as(c_int, ignored.names.len));
                return 1;
            }
            ignored.names[ignored.count] = c.optarg;
            ignored.count += 1;
        },
    };
    const rest = Command.rest(arguments);
    if (rest.len != 1) command.refuse(arguments);

    c.WMPLSetCaseSensitive(c.False);
    const path = c.wdefaultspathfordomain("WindowMaker");
    const settings = c.WMReadPropListFromFile(path) orelse {
        c.perror(path);
        _ = c.printf("%s: could not load WindowMaker configuration file.\n", program);
        return 1;
    };
    if (!plist.isDictionary(settings)) {
        _ = c.printf("%s: \"%s\" is not a dictionary\n", program, path);
        return 1;
    }

    const style = read(program, rest[0]) orelse return 1;
    complete(style, ignored);
    for (ignored.names[0..ignored.count]) |name| remove(style, name);
    _ = c.WMMergePLDictionaries(settings, style, c.True);
    const status = plist.write(settings, path, program);
    if (status == 0) tellWindowMaker();
    return status;
}

fn remove(style: *PropList, name: [*:0]const u8) void {
    const key = c.WMCreatePLString(name);
    defer c.WMReleasePropList(key);
    c.WMRemoveFromPLDictionary(style, key);
}

// Reading

/// Says what is wrong if it returns nothing.
fn read(program: [*:0]const u8, file: [*:0]const u8) ?*PropList {
    var status: c.struct_stat = undefined;
    if (c.stat(file, &status) < 0) {
        c.perror(file);
        return null;
    }
    if (status.st_mode & c.S_IFMT == c.S_IFDIR) return readTheme(program, file);

    const style = c.WMReadPropListFromFile(file) orelse {
        c.perror(file);
        _ = c.printf("%s:could not load style file.\n", program);
        return null;
    };
    return if (plist.isDictionary(style)) style else refuse(program, file);
}

fn refuse(program: [*:0]const u8, file: [*:0]const u8) ?*PropList {
    _ = c.printf("%s: '%s' is not a style file/theme\n", program, file);
    return null;
}

/// A folder with a style and its files.
fn readTheme(program: [*:0]const u8, file: [*:0]const u8) ?*PropList {
    const dir: [*:0]u8 = c.realpath(file, null) orelse {
        c.perror(file);
        return null;
    };
    defer c.free(dir);
    const path = std.fmt.allocPrintSentinel(gpa, "{s}/style", .{dir}, 0) catch common.oom();
    defer gpa.free(path);

    var status: c.struct_stat = undefined;
    if (c.stat(path, &status) != 0 or status.st_mode & c.S_IFMT != c.S_IFREG) {
        _ = c.printf("%s: %s: style file not found or not a file\n", program, path.ptr);
        return null;
    }
    const style = c.WMReadPropListFromFile(path) orelse {
        c.perror(path);
        _ = c.printf("%s: could not load style file.\n", program);
        return null;
    };
    if (!plist.isDictionary(style)) return refuse(program, file);

    const short = shortened(std.mem.span(dir), std.mem.span(@as([*:0]const u8, c.wgethomedir())));
    defer gpa.free(short);
    completePaths(style, short);
    return style;
}

/// With a ~ for the home folder, so that the settings still work if that moves.
fn shortened(dir: []const u8, home: []const u8) []u8 {
    // It is / if there is none
    const is_below = home.len > 1 and std.mem.startsWith(u8, dir, home) and (dir.len == home.len or dir[home.len] == '/');
    return std.mem.concat(gpa, u8, if (is_below) &.{ "~", dir[home.len..] } else &.{dir}) catch common.oom();
}

/// The files of the style are in this folder.
fn completePaths(style: *PropList, dir: []const u8) void {
    var names: plist.Keys = .of(style);
    defer names.deinit();
    while (names.next()) |name| {
        const value = c.WMGetFromPLDictionary(style, name) orelse continue;
        if (!std.ascii.eqlIgnoreCase(plist.textOf(name) orelse "", "WorkspaceSpecificBack")) {
            completePathsIn(value, dir);
            continue;
        }
        var i: c_int = 0;
        while (plist.at(value, i)) |texture| : (i += 1) completePathsIn(texture, dir);
    }
}

fn completePathsIn(texture: *PropList, dir: []const u8) void {
    for (style_file.filesIn(texture)) |index| {
        const file = plist.textOf(plist.at(texture, index)) orelse continue;
        const path = std.fmt.allocPrintSentinel(gpa, "{s}/{s}", .{ dir, file }, 0) catch common.oom();
        defer gpa.free(path);
        plist.replace(texture, index, path);
    }
}

// Older styles do not have all settings

fn complete(style: *PropList, ignored: Ignored) void {
    var has_icon_title = false;
    var has_resizebar = false;
    var names: plist.Keys = .of(style);
    defer names.deinit();
    while (names.next()) |key| {
        const name = plist.textOf(key) orelse continue;
        const is_font = style_file.isIn(&fonts.names, name);
        if ((ignored.fonts and is_font) or (ignored.cursors and style_file.isIn(&style_file.cursors, name))) {
            c.WMRemoveFromPLDictionary(style, key);
            continue;
        }
        if (is_font) convertFont(style, key);
        if (style_file.isIn(&.{ "IconTitleColor", "IconTitleBack" }, name)) has_icon_title = true;
        if (style_file.isIn(&.{"ResizebarBack"}, name)) has_resizebar = true;
    }

    if (!has_icon_title) {
        if (plist.get(style, "FTitleColor")) |color| plist.put(style, "IconTitleColor", color);
        if (colorOf(plist.get(style, "FTitleBack"))) |color| {
            defer c.WMReleasePropList(color);
            plist.put(style, "IconTitleBack", color);
        }
    }
    if (!has_resizebar) if (colorOf(plist.get(style, "UTitleBack"))) |color| {
        defer c.WMReleasePropList(color);
        const kind = c.WMCreatePLString("solid");
        defer c.WMReleasePropList(kind);
        const texture = c.WMCreatePLArray(kind, color, @as(?*PropList, null)).?;
        defer c.WMReleasePropList(texture);
        plist.put(style, "ResizebarBack", texture);
    };
    if (plist.get(style, "MenuStyle") == null) plist.putText(style, "MenuStyle", "normal");
}

fn convertFont(style: *PropList, key: *PropList) void {
    const old = plist.textOf(c.WMGetFromPLDictionary(style, key)) orelse return;
    const new = fonts.converted(old, false) orelse return;
    defer gpa.free(new);
    const value = c.WMCreatePLString(new);
    defer c.WMReleasePropList(value);
    c.WMPutInPLDictionary(style, key, value);
}

const Color = enum { first, average, behind_picture };

const colors = std.StaticStringMapWithEql(Color, std.static_string_map.eqlAsciiIgnoreCase).initComptime(.{
    .{ "solid", .first },
    .{ "dgradient", .average },
    .{ "hgradient", .average },
    .{ "vgradient", .average },
    .{ "mdgradient", .first },
    .{ "mhgradient", .first },
    .{ "mvgradient", .first },
    .{ "tpixmap", .behind_picture },
    .{ "cpixmap", .behind_picture },
    .{ "spixmap", .behind_picture },
    .{ "mpixmap", .behind_picture },
    .{ "fpixmap", .behind_picture },
});

/// One that goes with the texture. Release it.
fn colorOf(maybe: ?*PropList) ?*PropList {
    const texture = maybe orelse return null;
    const kind = colors.get(plist.textOf(plist.at(texture, 0)) orelse return null) orelse return null;
    const color = plist.at(texture, if (kind == .behind_picture) 2 else 1) orelse return null;
    if (kind == .average) {
        const from = plist.textOf(color) orelse return null;
        if (plist.textOf(plist.at(texture, 2))) |to| if (average(from, to)) |text| return c.WMCreatePLString(&text);
    }
    return c.WMRetainPropList(color);
}

/// Only for colors like #102030.
fn average(from: [*:0]const u8, to: [*:0]const u8) ?[31:0]u8 {
    const a = parse(from) orelse return null;
    const b = parse(to) orelse return null;
    var text: [31:0]u8 = @splat(0);
    _ = c.snprintf(&text, text.len + 1, "#%02x%02x%02x", @divTrunc(a[0] + b[0], 2), @divTrunc(a[1] + b[1], 2), @divTrunc(a[2] + b[2], 2));
    return text;
}

fn parse(color: [*:0]const u8) ?[3]c_int {
    var parts: [3]c_int = undefined;
    return if (c.sscanf(color, "#%2x%2x%2x", &parts[0], &parts[1], &parts[2]) == 3) parts else null;
}

// Done

/// It reads the settings again then.
fn tellWindowMaker() void {
    const display = c.XOpenDisplay("") orelse return;
    const root = c.XDefaultRootWindow(display);
    var event = std.mem.zeroes(c.XEvent);
    event.xclient.type = c.ClientMessage;
    event.xclient.message_type = c.XInternAtom(display, "_WINDOWMAKER_COMMAND", c.False);
    event.xclient.window = root;
    event.xclient.format = 8;
    const message = "Reconfigure";
    @memcpy(event.xclient.data.b[0..message.len], message);
    _ = c.XSendEvent(display, root, c.False, c.SubstructureRedirectMask, &event);
    // We end now, and then the X server may drop what it has not read
    _ = c.XSync(display, c.False);
}
