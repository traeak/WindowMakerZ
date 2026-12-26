//! Makes a style or a theme from the settings.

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
    .usage = "[-t] [-p] [-h] [-v] [file]",
    .help =
    \\Retrieves style/theme configuration and outputs to ~/.config/windowmaker/Themes/file.themed/style or to stdout
    \\
    \\  -h, --help           display this help and exit
    \\  -v, --version        output version information and exit
    \\  -t, --theme-options  output theme related options when producing a style file
    \\  -p, --pack           produce output as a theme pack
    ,
    .letters = "ptvh",
    .options = &([_]c.option{ Command.option("pack", 'p'), Command.option("theme-options", 't') } ++ Command.standard_options),
};

const style_options = [_][:0]const u8{
    "TitleJustify",
    "ClipTitleFont",
    "WindowTitleFont",
    "MenuTitleFont",
    "MenuTextFont",
    "IconTitleFont",
    "LargeDisplayFont",
    "HighlightColor",
    "HighlightTextColor",
    "ClipTitleColor",
    "CClipTitleColor",
    "FTitleColor",
    "PTitleColor",
    "UTitleColor",
    "FTitleBack",
    "PTitleBack",
    "UTitleBack",
    "ResizebarBack",
    "MenuTitleColor",
    "MenuTextColor",
    "MenuDisabledColor",
    "MenuTitleBack",
    "MenuTextBack",
    "IconBack",
    "IconTitleColor",
    "IconTitleBack",
    "FrameBorderWidth",
    "FrameBorderColor",
    "FrameFocusedBorderColor",
    "FrameSelectedBorderColor",
    "MenuStyle",
    "WindowTitleExtendSpace",
    "MenuTitleExtendSpace",
    "MenuTextExtendSpace",
};

const theme_options = [_][:0]const u8{"WorkspaceBack"} ++ style_file.cursors;

pub export fn main(count: c_int, all: [*][*:0]u8) c_int {
    const arguments = all[0..@intCast(count)];
    const program = arguments[0];
    var has_theme = false;
    var is_pack = false;
    while (command.next(arguments)) |option| {
        has_theme = true;
        if (option == 'p') is_pack = true;
    }
    const rest = Command.rest(arguments);
    if (rest.len > 1) command.refuse(arguments);
    if (is_pack and rest.len == 0) {
        _ = c.printf("%s: you must supply a name for the theme pack\n", program);
        return 1;
    }

    c.WMPLSetCaseSensitive(c.False);
    const settings = readSettings(program) orelse return 1;
    const style = plist.newDictionary();
    for (style_options) |name| {
        const value = plist.get(settings, name) orelse continue;
        if (convertedFont(name, value)) |font| {
            defer gpa.free(font);
            plist.putText(style, name, font);
        } else plist.put(style, name, value);
    }
    if (has_theme) for (theme_options) |name| {
        if (plist.get(settings, name)) |value| plist.put(style, name, value);
    };

    if (is_pack) {
        const pack: Pack = .create(rest[0], plist.get(settings, "PixmapPath"));
        if (pack.exists) pack.takeFiles(style);
        const path = std.fmt.allocPrintSentinel(gpa, "{s}/style", .{pack.dir}, 0) catch common.oom();
        return plist.write(style, path, program);
    }
    if (rest.len == 1) return plist.writeNamed(style, rest[0], program);
    _ = c.puts(c.WMGetPropListDescription(style, c.True));
    return 0;
}

/// Those of the user, over those of all users.
fn readSettings(program: [*:0]const u8) ?*PropList {
    const path = c.wdefaultspathfordomain("WindowMaker");
    const own = c.WMReadPropListFromFile(path) orelse {
        _ = c.printf("%s: could not load WindowMaker configuration file \"%s\".\n", program, path);
        return null;
    };
    const shared = c.WMReadPropListFromFile(c.wglobaldefaultspathfordomain("WindowMaker")) orelse return own;
    _ = c.WMMergePLDictionaries(shared, own, c.True);
    c.WMReleasePropList(own);
    return shared;
}

fn convertedFont(name: []const u8, value: *PropList) ?[:0]u8 {
    if (!style_file.isIn(&fonts.names, name)) return null;
    return fonts.converted(plist.textOf(value) orelse return null, false);
}

/// A folder with a style and all files that it needs.
const Pack = struct {
    /// Ends with a slash
    dir: [:0]const u8,
    exists: bool,
    /// Where the pictures are
    picture_dirs: ?*PropList,

    fn create(name: [*:0]const u8, picture_dirs: ?*PropList) Pack {
        const dir = std.fmt.allocPrintSentinel(gpa, "{s}/Themes/{s}.themed/", .{ @as([*:0]const u8, c.wuserconfigpath()), name }, 0) catch common.oom();
        const exists = c.wmkdirhier(dir) != 0;
        if (!exists) common.warning(@src(), "Could not make theme dir %s\n", .{dir.ptr});
        return .{ .dir = dir, .exists = exists, .picture_dirs = picture_dirs };
    }

    /// Only their names stay in the style.
    fn takeFiles(pack: Pack, style: *PropList) void {
        var names: plist.Keys = .of(style);
        defer names.deinit();
        while (names.next()) |name| {
            const value = c.WMGetFromPLDictionary(style, name) orelse continue;
            for (style_file.filesIn(value)) |index| pack.takeFile(value, index);
        }
    }

    fn takeFile(pack: Pack, texture: *PropList, index: c_int) void {
        const path = plist.textOf(plist.at(texture, index)) orelse return;
        const slash = std.mem.findScalarLast(u8, path, '/') orelse {
            const found = c.wfindfileinarray(pack.picture_dirs, path) orelse
                return common.warning(@src(), "Could not find file %s", .{path.ptr});
            defer c.wfree(found);
            _ = c.wcopy_file(pack.dir, found, path);
            return;
        };
        const name = gpa.dupeSentinel(u8, path[slash + 1 ..], 0) catch common.oom();
        defer gpa.free(name);
        if (@as(?[*:0]u8, c.wexpandpath(path))) |source| {
            defer c.wfree(source);
            _ = c.wcopy_file(pack.dir, source, name);
        }
        plist.replace(texture, index, name);
    }
};
