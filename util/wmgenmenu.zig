//! Prints a menu with those programs that it knows and that are installed.

const std = @import("std");
const common = @import("common.zig");
const files = @import("base").files;
const plist = @import("plist.zig");
const table = @import("wmgenmenu/programs.zig");
const N_ = common.N_;
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const Command = @import("command.zig").Command;
const PropList = plist.PropList;

const command: Command = .{
    .usage = "[-h] [-v]",
    .help =
    \\Writes a menu structure usable as ~/.config/windowmaker/WMRootMenu.json to stdout
    \\
    \\  -h, --help           display this help and exit
    \\  -v, --version        output version information and exit
    ,
};

const open_menu = "-noext " ++ c.PKGDATADIR ++ "/{s} $XDG_CONFIG_HOME/windowmaker/{s} WITH {s}";

const colors = [_][2][:0]const u8{
    .{ N_("Black"), "black" },
    .{ N_("Blue"), "#505075" },
    .{ N_("Indigo"), "#243e6c" },
    .{ N_("Bluemarine"), "#243e6c" },
    .{ N_("Purple"), "#554466" },
    .{ N_("Wheat"), "wheat4" },
    .{ N_("Dark Gray"), "#333340" },
    .{ N_("Wine"), "#400020" },
};

const gradients = [_][3][:0]const u8{
    .{ N_("Sky"), "blue4", "white" },
    .{ N_("Blue Shades"), "#7080a5", "#101020" },
    .{ N_("Indigo Shades"), "#746ebc", "#242e4c" },
    .{ N_("Purple Shades"), "#654c66", "#151426" },
    .{ N_("Wheat Shades"), "#a09060", "#302010" },
    .{ N_("Grey Shades"), "#636380", "#131318" },
    .{ N_("Wine Shades"), "#600040", "#180010" },
};

pub export fn main(count: c_int, arguments: [*][*:0]u8) c_int {
    _ = command.only(arguments[0..@intCast(count)], 0);
    _ = c.setlocale(c.LC_ALL, "");
    if (@hasDecl(c, "I18N")) openTranslations();

    const menu = plist.newList(&.{"Window Maker"});
    menu.add(programs());
    add(menu, &.{ tr("Run..."), "SHEXEC", tr("%A(Run, Type command:)") });
    menu.add(appearance());
    add(menu, &.{ tr("Workspaces"), "WORKSPACE_MENU" });
    menu.add(workspace());
    add(menu, &.{ tr("Configure Window Maker"), "EXEC", "WPrefs" });
    add(menu, &.{ tr("Info Panel"), "INFO_PANEL" });
    add(menu, &.{ tr("Restart Window Maker"), "RESTART" });
    addWindowManagers(menu);
    if (isInstalled("xlock")) add(menu, &.{ tr("Lock Screen"), "EXEC", "xlock -allowroot -usefirst -mode matrix" });
    add(menu, &.{ tr("Exit Window Maker"), "EXIT" });

    _ = c.puts(menu.describeJson());
    return 0;
}

extern "c" fn bindtextdomain(domain: [*:0]const u8, directory: [*:0]const u8) ?[*:0]const u8;
extern "c" fn bind_textdomain_codeset(domain: [*:0]const u8, codeset: [*:0]const u8) ?[*:0]const u8;
extern "c" fn textdomain(domain: [*:0]const u8) ?[*:0]const u8;

fn openTranslations() void {
    _ = bindtextdomain("wmgenmenu", std.c.getenv("NLSPATH") orelse c.LOCALEDIR);
    _ = bind_textdomain_codeset("wmgenmenu", "UTF-8");
    _ = textdomain("wmgenmenu");
}

/// A name, what it does and the arguments of that.
fn add(menu: *PropList, item: []const [*:0]const u8) void {
    menu.add(plist.newList(item));
}

fn addFormatted(menu: *PropList, name: [*:0]const u8, action: [*:0]const u8, comptime format: []const u8, values: anytype) void {
    const argument = std.fmt.allocPrintSentinel(gpa, format, values, 0) catch common.oom();
    defer gpa.free(argument);
    add(menu, &.{ name, action, argument });
}

fn isInstalled(program: [*:0]const u8) bool {
    const dirs = if (std.c.getenv("PATH")) |list| std.mem.span(list) else "";
    gpa.free(files.find(dirs, std.mem.span(program)) orelse return false);
    return true;
}

/// Without arguments.
fn isCommandInstalled(text: []const u8) bool {
    const end = std.mem.findScalar(u8, text, ' ') orelse text.len;
    const program = gpa.dupeSentinel(u8, text[0..end], 0) catch common.oom();
    defer gpa.free(program);
    return isInstalled(program);
}

fn programs() *PropList {
    const menu = plist.newList(&.{tr("Applications")});
    var terminal: ?[]const u8 = null;
    for (table.groups, 0..) |group, i| {
        const submenu = plist.newList(&.{tr(group.name)});
        for (group.programs) |program| {
            const name, const text = program;
            if (!isCommandInstalled(text)) continue;
            if (i == 0 and terminal == null) terminal = text;
            if (std.mem.cutSuffix(u8, text, " !")) |without_mark| {
                addFormatted(submenu, tr(name), "EXEC", "{s} -e {s}", .{ terminal orelse "xterm", without_mark });
            } else add(submenu, &.{ tr(name), "EXEC", text });
        }
        addUnlessEmpty(menu, submenu);
    }
    return menu;
}

/// It has at least its name.
fn addUnlessEmpty(menu: *PropList, submenu: *PropList) void {
    if (submenu.items().?.len > 1) menu.add(submenu) else submenu.release();
}

fn addWindowManagers(menu: *PropList) void {
    const submenu = plist.newList(&.{tr("Other Window Managers")});
    for (table.window_managers) |manager| {
        const name, const text = manager;
        if (!isInstalled(text)) continue;
        var title: [c.PATH_MAX]u8 = undefined;
        _ = c.snprintf(&title, title.len, tr("Start %s"), tr(name));
        add(submenu, &.{ @ptrCast(&title), "RESTART", text });
    }
    addUnlessEmpty(menu, submenu);
}

fn appearance() *PropList {
    const menu = plist.newList(&.{tr("Appearance")});
    addFormatted(menu, tr("Themes"), "OPEN_MENU", open_menu, .{ "Themes", "Themes", "setstyle" });
    addFormatted(menu, tr("Styles"), "OPEN_MENU", open_menu, .{ "Styles", "Styles", "setstyle" });
    addFormatted(menu, tr("Icon Sets"), "OPEN_MENU", open_menu, .{ "IconSets", "IconSets", "seticons" });
    menu.add(background());
    add(menu, &.{ tr("Save Theme"), "SHEXEC", "getstyle -p \"%a(Theme name, Name to save theme as)\"" });
    add(menu, &.{
        tr("Save IconSet"),
        "SHEXEC",
        "geticonset ${XDG_CONFIG_HOME:-$HOME/.config}/windowmaker/IconSets/\"%a(IconSet name,Name to save icon set as)\"",
    });
    return menu;
}

fn background() *PropList {
    const set = "wdwrite WindowMaker WorkspaceBack ";
    const menu = plist.newList(&.{tr("Background")});

    const solid = plist.newList(&.{tr("Solid")});
    for (colors) |color| addFormatted(solid, tr(color[0]), "EXEC", set ++ "'(solid, \"{s}\")'", .{color[1]});
    menu.add(solid);

    const gradient = plist.newList(&.{tr("Gradient")});
    add(gradient, &.{ tr("Sunset"), "EXEC", set ++ "'(mvgradient, deepskyblue4, black, deepskyblue4, tomato4)'" });
    for (gradients) |g| addFormatted(gradient, tr(g[0]), "EXEC", set ++ "'(vgradient, \"{s}\", \"{s}\")'", .{ g[1], g[2] });
    menu.add(gradient);

    add(menu, &.{ tr("Images"), "OPEN_MENU", "-noext $XDG_CONFIG_HOME/windowmaker/Backgrounds WITH wmsetbg -u -t" });
    return menu;
}

fn workspace() *PropList {
    const menu = plist.newList(&.{tr("Workspace")});
    add(menu, &.{ tr("Hide Others"), "HIDE_OTHERS" });
    add(menu, &.{ tr("Show All"), "SHOW_ALL" });
    add(menu, &.{ tr("Arrange Icons"), "ARRANGE_ICONS" });
    add(menu, &.{ tr("Refresh"), "REFRESH" });
    add(menu, &.{ tr("Save Session"), "SAVE_SESSION" });
    add(menu, &.{ tr("Clear Session"), "CLEAR_SESSION" });
    return menu;
}
