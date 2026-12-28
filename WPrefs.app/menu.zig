//! The section for the applications menu. The menu itself is in windows beside the one of WPrefs.

const std = @import("std");
const capture = @import("capture.zig");
const common = @import("common.zig");
const editmenu = @import("editmenu.zig");
const alert = @import("alert.zig");
const filepanel = @import("filepanel.zig");
const host_zig = @import("host.zig");
const menuitem = @import("menuitem.zig");
const render = @import("render");
const settingsfile = @import("settingsfile.zig");
const ui = @import("ui");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const N_ = common.N_;
const Data = menuitem.Data;
const Item = editmenu.Item;
const Menu = editmenu.Menu;
const PropList = c.WMPropList;
const Widget = ui.Widget;

/// An item that can be dragged into the menu.
const Sample = struct {
    label: [:0]const u8,
    /// Null for a submenu.
    data: ?Data = null,
    items: []const Sample = &.{},
};

const new_items = [_]Sample{
    .{ .label = N_("Run Program"), .data = .{ .exec = .{} } },
    .{ .label = N_("Internal Command"), .data = .{ .internal = .{} } },
    .{ .label = N_("Submenu") },
    .{ .label = N_("External Submenu"), .data = .{ .external = .{} } },
    .{ .label = N_("Generated Submenu"), .data = .{ .pipe = .{} } },
    .{ .label = N_("Generated PL Menu"), .data = .{ .plist_pipe = .{} } },
    .{ .label = N_("Directory Contents"), .data = .{ .directory = .{} } },
    .{ .label = N_("Workspace Menu"), .data = .workspaces },
    .{ .label = N_("Window List Menu"), .data = .windows },
};

const sample_commands = [_]Sample{
    program(N_("XTerm"), "xterm -sb -sl 2000 -bg black -fg white"),
    program(N_("rxvt"), "rxvt"),
    program(N_("ETerm"), "eterm"),
    program(N_("Run..."), run_command),
    program(N_("Firefox"), "firefox"),
    program(N_("gimp"), "gimp"),
    program(N_("epic"), "xterm -e epic"),
    program(N_("ee"), "ee"),
    program(N_("xv"), "xv"),
    program(N_("Evince"), "evince"),
    program(N_("ghostview"), "gv"),
    .{ .label = N_("Exit Window Maker"), .data = .{ .internal = .{ .command = .exit } } },
};

/// The only one with a text that is translated.
const run_command = N_("%A(Run,Type command to run)");

const backgrounds = "/opt/kde2/share/wallpapers" ++
    " /usr/share/" ++ c.PACKAGE_TARNAME ++ "/Backgrounds" ++
    " $XDG_CONFIG_HOME/windowmaker/Backgrounds";

const sample_submenus = [_]Sample{
    .{ .label = N_("Debian Menu"), .data = .{ .external = .{ .path = "/etc/GNUstep/Defaults/menu.hook" } } },
    .{ .label = N_("RedHat Menu"), .data = .{ .pipe = .{ .command = "wmconfig --output wmaker" } } },
    .{ .label = N_("Menu Conectiva"), .data = .{ .pipe = .{ .command = "wmconfig --output wmaker" } } },
    directory(N_("Themes"), "setstyle", "/usr/share/" ++ c.PACKAGE_TARNAME ++ "/Themes" ++
        " /usr/local/share/" ++ c.PACKAGE_TARNAME ++ "/Themes" ++
        " $XDG_CONFIG_HOME/windowmaker/Themes"),
    directory(N_("Bg Images (scale)"), "wmsetbg -u -s", backgrounds),
    directory(N_("Bg Images (tile)"), "wmsetbg -u -t", backgrounds),
    .{ .label = N_("Assorted XTerms"), .items = &.{
        program(N_("XTerm Yellow on Blue"), "xterm -sb -sl 2000 -bg midnightblue -fg yellow"),
        program(N_("XTerm White on Black"), "xterm -sb -sl 2000 -bg black -fg white"),
        program(N_("XTerm Black on White"), "xterm -sb -sl 2000 -bg white -fg black"),
        program(N_("XTerm Black on Beige"), "xterm -sb -sl 2000 -bg '#bbbb99' -fg black"),
        program(N_("XTerm White on Green"), "xterm -sb -sl 2000 -bg '#228822' -fg white"),
        program(N_("XTerm White on Olive"), "xterm -sb -sl 2000 -bg '#335533' -fg white"),
        program(N_("XTerm Blue on Blue"), "xterm -sb -sl 2000 -bg '#112244' -fg '#88aabb'"),
        program(N_("XTerm BIG FONTS"), "xterm -sb -sl 2000 -bg black -fg white -fn 10x20"),
    } },
};

fn program(label: [:0]const u8, command: [:0]const u8) Sample {
    return .{ .label = label, .data = .{ .exec = .{ .command = command } } };
}

fn directory(label: [:0]const u8, command: [:0]const u8, paths: [:0]const u8) Sample {
    return .{ .label = label, .data = .{ .directory = .{ .paths = paths, .command = command, .strip_extensions = true } } };
}

/// In the order of Data.Command.
const command_labels = [_][:0]const u8{
    N_("Arrange Icons"),
    N_("Hide All Windows Except For The Focused One"),
    N_("Show All Windows"),
    N_("Exit Window Maker"),
    N_("Exit X Session"),
    N_("Restart Window Maker"),
    N_("Start Another Window Manager   : ("),
    N_("Save Current Session"),
    N_("Clear Saved Session"),
    N_("Refresh Screen"),
    N_("Open Info Panel"),
    N_("Open Copyright Panel"),
};

comptime {
    std.debug.assert(command_labels.len == std.enums.values(Data.Command).len);
}

const pads = [_]struct { label: [:0]const u8, samples: []const Sample }{
    .{ .label = N_("New Items"), .samples = &new_items },
    .{ .label = N_("Sample Commands"), .samples = &sample_commands },
    .{ .label = N_("Sample Submenus"), .samples = &sample_submenus },
};

/// What is visible of the options of an item.
const Mode = enum {
    instructions,
    exec,
    internal,
    /// With the switch for the confirmation.
    internal_quick,
    /// With the name of a window manager.
    internal_other,
    external,
    pipe,
    plist_pipe,
    directory,
    /// There are no options.
    empty,

    fn of(data: Data) Mode {
        return switch (data) {
            .exec => .exec,
            .internal => |internal| switch (internal.command.option()) {
                .none => .internal,
                .quick => .internal_quick,
                .window_manager => .internal_other,
            },
            .external => .external,
            .pipe => .pipe,
            .plist_pipe => .plist_pipe,
            .directory => .directory,
            .workspaces, .windows => .empty,
        };
    }
};

const modes = std.enums.values(Mode);

/// There is one for each pad with each kind of options.
fn pageOf(pad: usize, mode: Mode) usize {
    return pad * modes.len + @backingInt(mode);
}

fn padPages(pad: usize) ui.Pages {
    var pages: ui.Pages = .empty;
    for (modes) |mode| pages.set(pageOf(pad, mode));
    return pages;
}

fn modePages(shown: []const Mode) ui.Pages {
    var pages: ui.Pages = .empty;
    for (0..pads.len) |pad| for (shown) |mode| pages.set(pageOf(pad, mode));
    return pages;
}

/// The largest number of files that name another one: they could name each other.
const max_references = 8;

pub const MenuSection = struct {
    host: *host_zig.Host,
    shared: editmenu.Shared,
    /// Null if WPrefs cannot change it. It is not saved then.
    menu: ?*Menu = null,
    /// Where it is saved.
    path: [:0]const u8 = "",
    /// What the file had when it was read or saved. Null if it could not be read.
    contents: ?*PropList = null,
    /// How the menu would have been saved then.
    old: ?*PropList = null,
    pad: *Widget = undefined,
    /// The one with the options.
    current: ?*Item = null,
    mode: Mode = .instructions,
    title_text: ?[:0]const u8 = null,
    capturing: c.Bool = 0,
    never_ask: bool = false,

    options: *Widget = undefined,
    instructions: *Widget = undefined,
    command: *Widget = undefined,
    shortcut: *Widget = undefined,
    commands: *Widget = undefined,
    quick: *Widget = undefined,
    window_manager: *Widget = undefined,
    path_field: *Widget = undefined,
    pipe: PipeWidgets = undefined,
    plist_pipe: PipeWidgets = undefined,
    directory_command: *Widget = undefined,
    directories: *Widget = undefined,
    strip: *Widget = undefined,

    const PipeWidgets = struct { command: *Widget, cache: *Widget };

    pub const title = N_("Applications Menu Definition");
    pub const description = N_("Edit the menu for launching applications.");
    pub const icon = "menus";

    pub fn create(section: *MenuSection, host: *host_zig.Host) error{OutOfMemory}!void {
        section.* = .{ .host = host, .shared = .init(host, .{
            .context = section,
            .selected = onSelected,
            .renamed = onRenamed,
            .destroyed = onDestroyed,
            .mayRemove = mayRemove,
        }) };
        try section.addPads();
        try section.addOptions();
        host.panel.adding_to = null;
    }

    fn addPads(section: *MenuSection) error{OutOfMemory}!void {
        const panel = &section.host.panel;
        var items: [pads.len]ui.PopUp.Item = undefined;
        for (&items, pads) |*item, pad| item.* = .{ .text = tr(pad.label) };
        section.pad = try panel.addPopUp(.{ .x = 10, .y = 10, .w = 150, .h = 20 }, .{ .font = section.host.font, .items = &items }, .init(section, onPad));
        for (pads, 0..) |pad, i| {
            panel.adding_to = padPages(i);
            const scrolls = i > 0;
            const menu: *Menu = try .createSource(&section.shared, if (scrolls) 130 else 150);
            for (pad.samples) |sample| try section.addSample(menu, sample);
            if (!scrolls) {
                try menu.show(10, 40);
                continue;
            }
            const area = try panel.addArea(.{ .x = 10, .y = 40, .w = 150, .h = 180 }, .{ .length = menu.measure()[1], .edge = .none });
            const visible = area.kind.area.viewport(area.place);
            panel.adding_in = area;
            defer panel.adding_in = null;
            try menu.show(visible.x, visible.y);
        }
    }

    fn addSample(section: *MenuSection, menu: *Menu, sample: Sample) error{OutOfMemory}!void {
        const label = tr(sample.label);
        const data = sample.data orelse {
            const submenu: *Menu = try .create(&section.shared, label);
            for (sample.items) |item| try section.addSample(submenu, item);
            return menu.addSubmenu(label, submenu);
        };
        const is_translated = data == .exec and data.exec.command != null and data.exec.command.?.ptr == run_command.ptr;
        const own: Data = if (is_translated) .{ .exec = .{ .command = tr(run_command) } } else data;
        _ = try menu.add(label, try own.clone());
    }

    fn addOptions(section: *MenuSection) error{OutOfMemory}!void {
        const host = section.host;
        const panel = &host.panel;
        const font = host.font;
        panel.adding_to = null;
        const all = try host.addFrame(.{ .x = 170, .y = 5, .w = 342, .h = 220 }, "");
        section.options = all.frame;
        const w = 322;

        panel.adding_to = modePages(&.{.exec});
        const command = try host.addFrame(all.at(10, 20, w, 50), N_("Program to Run"));
        section.command = try section.addField(command.at(10, 20, w - 95, 20));
        _ = try panel.addButton(command.at(w - 80, 18, 70, 24), .{ .text = tr("Browse"), .font = font }, .init(section, onBrowse));

        panel.adding_to = modePages(&.{.external});
        const path = try host.addFrame(all.at(10, 40, w, 150), N_("Path for Menu"));
        section.path_field = try section.addField(path.at(10, 20, w - 20, 20));
        _ = try panel.addLabel(path.at(10, 50, w - 20, 90), .{ .font = font, .text = tr("Enter the path for a file containing a menu\nor a list of directories with the programs you\nwant to have listed in the menu. Ex:\n~/.config/windowmaker/menu\nor\n/usr/bin ~/xbin") });

        panel.adding_to = modePages(&.{.pipe});
        section.pipe = try section.addPipe(all, tr("Enter a command that outputs a menu\ndefinition to stdout when invoked."));
        panel.adding_to = modePages(&.{.plist_pipe});
        section.plist_pipe = try section.addPipe(all, tr("Enter a command that outputs a proplist menu\ndefinition to stdout when invoked."));

        panel.adding_to = modePages(&.{.directory});
        const opener = try host.addFrame(all.at(10, 25, w, 90), N_("Command to Open Files"));
        section.directory_command = try section.addField(opener.at(10, 20, w - 20, 20));
        _ = try panel.addLabel(opener.at(10, 40, w - 20, 45), .{ .font = font, .text = tr("Enter the command you want to use to open the\nfiles in the directories listed below.") });
        const directories = try host.addFrame(all.at(10, 125, w, 80), N_("Directories with Files"));
        section.directories = try section.addField(directories.at(10, 20, w - 20, 20));
        section.strip = try directories.addSwitch(directories.at(10, 50, w - 20, 20), N_("Strip extensions from file names"));
        section.strip.action = .init(section, onChanged);

        const internal = [_]Mode{ .internal, .internal_quick, .internal_other };
        panel.adding_to = modePages(&([_]Mode{.exec} ++ internal));
        const shortcut = try host.addFrame(all.at(10, 160, w, 50), N_("Keyboard Shortcut"));
        section.shortcut = try section.addField(shortcut.at(10, 20, w - 20 - 150, 20));
        _ = try panel.addButton(shortcut.at(w - 80, 18, 70, 24), .{ .text = tr("Capture"), .font = font }, .init(section, onCapture));
        _ = try panel.addButton(shortcut.at(w - 155, 18, 70, 24), .{ .text = tr("Clear"), .font = font }, .init(section, onClear));

        panel.adding_to = modePages(&internal);
        var list: ui.List = .init(font);
        for (command_labels) |label| try list.append(tr(label));
        section.commands = try panel.addList(all.at(10, 20, w, 80), list, .init(section, onCommand));

        panel.adding_to = modePages(&.{.internal_other});
        const other = try host.addFrame(all.at(10, 105, w, 50), N_("Window Manager to Start"));
        section.window_manager = try section.addField(other.at(10, 20, w - 20, 20));

        panel.adding_to = modePages(&.{.internal_quick});
        section.quick = try all.addSwitch(all.at(10, 120, w, 20), N_("Do not confirm action."));
        section.quick.action = .init(section, onChanged);

        panel.adding_to = modePages(&.{.instructions});
        section.instructions = try panel.addLabel(all.at(7, 20, w + 5, 185), .{ .font = font, .text = tr("Instructions:\n\n - drag items from the left to the menu to add new items\n - drag items out of the menu to remove items\n - drag items in menu to change their position\n - drag items with Control pressed to copy them\n - double click in a menu item to change the label\n - click on a menu item to change related information") });
    }

    fn addField(section: *MenuSection, place: render.Rect) error{OutOfMemory}!*Widget {
        const field = try section.host.panel.addField(place, section.host.font, "", true);
        field.action = .init(section, onChanged);
        return field;
    }

    fn addPipe(section: *MenuSection, all: host_zig.Group, explanation: []const u8) error{OutOfMemory}!PipeWidgets {
        const w = 322;
        const frame = try section.host.addFrame(all.at(10, 30, w, 155), N_("Command"));
        const field = try section.addField(frame.at(10, 20, w - 20, 20));
        _ = try section.host.panel.addLabel(frame.at(10, 50, w - 20, 40), .{ .font = section.host.font, .text = explanation });
        const cache = try frame.addSwitch(frame.at(10, 110, w - 20, 40), N_("Cache menu contents after opening for\nthe first time"));
        cache.action = .init(section, onChanged);
        return .{ .command = field, .cache = cache };
    }

    // The file

    /// Only when the section is visible, as there may be questions.
    pub fn load(_: *MenuSection) error{OutOfMemory}!void {}

    pub fn ready(section: *MenuSection) error{OutOfMemory}!void {
        try section.read();
        const menu = section.menu orelse return;
        const x, const y = section.host.top.frameOrigin(section.host.window);
        try menu.open(if (x < 200) x + host_zig.frame_width + 20 else 10, @max(y - 100, 0));
    }

    fn read(section: *MenuSection) error{OutOfMemory}!void {
        section.path = std.mem.span(@as([*:0]const u8, c.wdefaultspathfordomain("WMRootMenu")));
        var contents: ?*PropList = c.WMReadPropListFromFile(section.path);
        defer if (contents) |menu| c.WMReleasePropList(menu);

        // It can be the name of another file
        var references: usize = 0;
        while (contents != null and c.WMIsPLString(contents) != 0 and references < max_references) : (references += 1) {
            const path = findFile(c.WMGetFromPLString(contents)) orelse break;
            if (c.access(path, c.W_OK) < 0) {
                const message = try common.print(tr("The menu file \"%s\" referenced by WMRootMenu is read-only.\nYou cannot use WPrefs to modify it."), .{path.ptr});
                defer gpa.free(message);
                section.tell(tr("Warning"), message);
                return;
            }
            c.WMReleasePropList(contents);
            contents = c.WMReadPropListFromFile(path);
            section.path = path;
        }

        if (contents == null or c.WMIsPLArray(contents) == 0) {
            const answer = alert.ask(
                section.host.screen,
                host_zig.main_window,
                tr("Warning"),
                tr("The menu file format currently in use is not supported\nby this tool. Do you want to discard the current menu\nto use this tool?"),
                .{ tr("Yes, Discard and Update"), tr("No, Keep Current Menu"), null },
            );
            if (answer != .default) return;
            if (contents) |old| c.WMReleasePropList(old);
            contents = null;
            contents = try section.readDefault();
        }

        section.contents = c.WMReadPropListFromFile(section.path);
        const label = &section.instructions.kind.label;
        const suffix = try common.print(tr("\n\nWhen saved, the menu will be written to the file\n\"%s\"."), .{section.path.ptr});
        defer gpa.free(suffix);
        section.instructions.setLabel(try std.mem.concat(gpa, u8, &.{ label.text, suffix }));
        const menu = try section.build(contents.?);
        section.menu = menu;
        section.old = try write(menu);
    }

    /// Null if there is none.
    fn findFile(name: [*c]const u8) ?[:0]const u8 {
        const path: [*:0]u8 = c.wexpandpath(name) orelse return null;
        if (c.access(path, c.F_OK) == 0) return std.mem.span(path);
        defer c.wfree(path);
        return std.mem.span(@as([*:0]const u8, c.wfindfile(c.DEF_CONFIG_PATHS, path) orelse return null));
    }

    fn readDefault(section: *MenuSection) error{OutOfMemory}!*PropList {
        const path = c.PKGDATADIR ++ "/plmenu";
        if (c.WMReadPropListFromFile(path)) |menu| return menu;
        const message = try common.print(tr("Could not open default menu from '%s'"), .{@as([*:0]const u8, path)});
        defer gpa.free(message);
        section.tell(tr("Error"), message);
        const menu = menuitem.newArray();
        menuitem.add(menu, "Applications");
        return menu;
    }

    fn build(section: *MenuSection, contents: *PropList) error{OutOfMemory}!*Menu {
        const menu: *Menu = try .create(&section.shared, menuitem.textAt(contents, 0) orelse "");
        var i: c_int = 1;
        while (i < c.WMGetPropListItemCount(contents)) : (i += 1) {
            const item = c.WMGetFromPLArray(contents, i).?;
            const second = c.WMGetFromPLArray(item, 1);
            const label = menuitem.textAt(item, 0);
            if (label) |text| {
                if (second == null or c.WMIsPLArray(second) != 0) {
                    try menu.addSubmenu(text, try section.build(item));
                    continue;
                }
                if (try Data.read(item)) |data| {
                    _ = try menu.add(text, data);
                    continue;
                }
            }
            const command = menuitem.textAt(item, 1) orelse "";
            const shown_label = label orelse "";
            const message = try common.print(tr("Invalid menu command \"%s\" with label \"%s\" cleared"), .{ command.ptr, shown_label.ptr });
            defer gpa.free(message);
            section.tell(tr("Warning"), message);
        }
        return menu;
    }

    /// Not here, as the menu is in a file of its own.
    pub fn store(_: *MenuSection) void {}

    pub fn save(section: *MenuSection) void {
        const menu = section.menu orelse return;
        const contents = write(menu) catch common.oom();
        if (section.isOutdated(contents)) return c.WMReleasePropList(contents);
        if (c.WMWritePropListToNamedFile(contents, section.path) != 0) {
            for ([_]?*PropList{ section.contents, section.old }) |old| if (old) |list| c.WMReleasePropList(list);
            section.contents = c.WMRetainPropList(contents);
            section.old = contents;
            return;
        }
        c.WMReleasePropList(contents);
        const message = std.mem.concatWithSentinel(gpa, u8, &.{ tr("Could not save the settings in this file:\n"), section.path }, 0) catch common.oom();
        defer gpa.free(message);
        section.tell(tr("Error"), message);
    }

    /// Whether somebody else has changed the file, but not the user here.
    fn isOutdated(section: *const MenuSection, contents: *PropList) bool {
        if (!settingsfile.isSame(contents, section.old)) return false;
        const file: *PropList = c.WMReadPropListFromFile(section.path) orelse return false;
        defer c.WMReleasePropList(file);
        return !settingsfile.isSame(file, section.contents);
    }

    fn write(menu: *const Menu) error{OutOfMemory}!*PropList {
        const array = menuitem.newArray();
        menuitem.add(array, menu.title().?.label);
        for (menu.contents()) |item| {
            const written = if (item.submenu) |submenu| try write(submenu) else try item.data.?.write(item.label) orelse continue;
            defer c.WMReleasePropList(written);
            c.WMAddToPLArray(array, written);
        }
        return array;
    }

    fn tell(section: *MenuSection, about: []const u8, message: []const u8) void {
        section.host.update();
        alert.tell(section.host.screen, host_zig.main_window, about, message);
    }

    // The menu

    pub fn shown(section: *MenuSection) void {
        if (section.menu) |menu| menu.unhide();
    }

    pub fn hidden(section: *MenuSection) void {
        if (section.menu) |menu| menu.hide();
    }

    fn of(context: *anyopaque) *MenuSection {
        return @ptrCast(@alignCast(context));
    }

    fn onSelected(context: *anyopaque, item: ?*Item) void {
        const section = of(context);
        section.current = item;
        section.showOptions() catch common.oom();
        section.host.update();
    }

    fn onRenamed(context: *anyopaque, item: *Item) void {
        const section = of(context);
        section.updateTitle(item.label) catch common.oom();
        section.host.update();
    }

    fn onDestroyed(context: *anyopaque, item: *Item) void {
        const section = of(context);
        if (section.current == item) section.current = null;
    }

    fn mayRemove(context: *anyopaque, item: *Item) bool {
        const section = of(context);
        if (section.never_ask or item.submenu == null) return true;
        const answer = alert.ask(
            section.host.screen,
            null,
            tr("Remove Submenu"),
            tr("Removing this item will destroy all items inside\nthe submenu. Do you really want to do that?"),
            .{ tr("Yes"), tr("No"), tr("Yes, don't ask again") },
        );
        if (answer == .other) section.never_ask = true;
        return answer != .alternate;
    }

    // The options

    fn onPad(section: *MenuSection, _: *Widget) void {
        section.showPage();
    }

    fn showPage(section: *MenuSection) void {
        section.host.panel.showPage(pageOf(section.pad.choice(), section.mode));
    }

    fn showOptions(section: *MenuSection) error{OutOfMemory}!void {
        const item = section.current;
        const data: ?*const Data = if (item) |chosen| (if (chosen.data) |*data| data else null) else null;
        section.mode = if (data) |known| .of(known.*) else .instructions;
        section.showPage();
        try section.updateTitle(if (item) |chosen| chosen.label else "");
        switch ((data orelse return).*) {
            .exec => |exec| {
                try section.command.setText(exec.command orelse "");
                try section.shortcut.setText(exec.shortcut orelse "");
            },
            .internal => |internal| {
                const row = @backingInt(internal.command);
                const list = &section.commands.kind.list;
                list.selected = row;
                list.setTop(section.commands.place, @as(usize, row) -| 2);
                section.commands.paint();
                try section.shortcut.setText(internal.shortcut orelse "");
                try section.showParameter(internal.parameter);
            },
            .external => |external| try section.path_field.setText(external.path orelse ""),
            .pipe => |pipe| try show(section.pipe, pipe),
            .plist_pipe => |pipe| try show(section.plist_pipe, pipe),
            .directory => |files| {
                try section.directories.setText(files.paths orelse "");
                try section.directory_command.setText(files.command orelse "");
                section.strip.setSelected(files.strip_extensions);
            },
            .workspaces, .windows => {},
        }
    }

    fn show(widgets: PipeWidgets, pipe: Data.Pipe) error{OutOfMemory}!void {
        try widgets.command.setText(pipe.command orelse "");
        widgets.cache.setSelected(pipe.is_cached);
    }

    fn showParameter(section: *MenuSection, parameter: ?[]const u8) error{OutOfMemory}!void {
        switch (section.mode) {
            .internal_quick => section.quick.setSelected(parameter != null),
            .internal_other => try section.window_manager.setText(parameter orelse ""),
            else => {},
        }
    }

    fn updateTitle(section: *MenuSection, label: []const u8) error{OutOfMemory}!void {
        const suffix = if (section.current) |item| (if (item.data) |data| tr(switch (data) {
            .exec => N_(": Execute Program"),
            .internal => N_(": Perform Internal Command"),
            .external => N_(": Open a Submenu"),
            .pipe => N_(": Program Generated Submenu"),
            .plist_pipe => N_(": Program Generated Proplist Submenu"),
            .directory => N_(": Directory Contents Menu"),
            .workspaces => N_(": Open Workspaces Submenu"),
            .windows => N_(": Open Window List Submenu"),
        }) else null) else null;
        const new = if (suffix) |text| try std.mem.concatWithSentinel(gpa, u8, &.{ label, text }, 0) else null;
        section.options.setTitle(new orelse "");
        if (section.title_text) |old| gpa.free(old);
        section.title_text = new;
    }

    fn set(place: *?[:0]const u8, new: ?[]const u8) error{OutOfMemory}!void {
        const copy = if (new) |text| try gpa.dupeSentinel(u8, text, 0) else null;
        if (place.*) |old| gpa.free(old);
        place.* = copy;
    }

    fn onChanged(section: *MenuSection, widget: *Widget) void {
        section.take(widget) catch common.oom();
    }

    /// What the user has changed there.
    fn take(section: *MenuSection, widget: *const Widget) error{OutOfMemory}!void {
        const item = section.current orelse return;
        const data = if (item.data) |*data| data else return;
        switch (data.*) {
            .exec => |*exec| {
                if (widget == section.command) try set(&exec.command, widget.text());
                if (widget == section.shortcut) try set(&exec.shortcut, widget.text());
            },
            .internal => |*internal| {
                if (widget == section.quick) try set(&internal.parameter, if (widget.isSelected()) "QUICK" else null);
                if (widget == section.window_manager) try set(&internal.parameter, widget.text());
                if (widget == section.shortcut) try set(&internal.shortcut, widget.text());
            },
            .external => |*external| if (widget == section.path_field) try set(&external.path, widget.text()),
            .pipe => |*pipe| try takePipe(section.pipe, pipe, widget),
            .plist_pipe => |*pipe| try takePipe(section.plist_pipe, pipe, widget),
            .directory => |*files| {
                if (widget == section.directories) try set(&files.paths, widget.text());
                if (widget == section.directory_command) try set(&files.command, widget.text());
                if (widget == section.strip) files.strip_extensions = widget.isSelected();
            },
            .workspaces, .windows => {},
        }
    }

    fn takePipe(widgets: PipeWidgets, pipe: *Data.Pipe, widget: *const Widget) error{OutOfMemory}!void {
        if (widget == widgets.command) try set(&pipe.command, widget.text());
        if (widget == widgets.cache) pipe.is_cached = widget.isSelected();
    }

    fn onCommand(section: *MenuSection, list: *Widget) void {
        const item = section.current orelse return;
        const internal = &item.data.?.internal;
        const command: Data.Command = @fromBackingInt(@as(u4, @intCast(list.kind.list.selected orelse return)));
        // What one of them needs means nothing to the others
        if ((command == .start_other) != (internal.command == .start_other)) set(&internal.parameter, null) catch common.oom();
        internal.command = command;
        section.mode = .of(item.data.?);
        section.showPage();
        section.showParameter(internal.parameter) catch common.oom();
    }

    fn onBrowse(section: *MenuSection, _: *Widget) void {
        section.browse() catch common.oom();
    }

    /// Begins with the program that is there, without its arguments.
    fn browse(section: *MenuSection) error{OutOfMemory}!void {
        const old = std.mem.trim(u8, section.command.text(), &std.ascii.whitespace);
        const end = std.mem.findAny(u8, old, &std.ascii.whitespace) orelse old.len;
        const start = if (std.mem.startsWith(u8, old, "/")) old[0..end] else "/";
        // The button is not pushed while the panel is open
        section.host.update();
        const chosen = try filepanel.choose(section.host.screen, host_zig.main_window, .{ .title = tr("Select Program"), .path = start, .directories = false });
        section.host.panel.releaseMouse();
        const name = chosen orelse return;
        defer gpa.free(name);
        try section.command.setText(name);
        try section.take(section.command);
    }

    fn onClear(section: *MenuSection, _: *Widget) void {
        section.setShortcut("");
    }

    fn setShortcut(section: *MenuSection, text: []const u8) void {
        section.shortcut.setText(text) catch common.oom();
        section.take(section.shortcut) catch common.oom();
    }

    /// While it captures, the button is there to cancel that. This function is called again then.
    fn onCapture(section: *MenuSection, button: *Widget) void {
        const display = section.host.display;
        if (section.capturing == 0) {
            section.capturing = 1;
            button.setLabel(tr("Cancel"));
            section.host.update();
            // It stays visible when the user goes to another section
            _ = c.XGrabKeyboard(display, host_zig.main_window.id, c.True, c.GrabModeAsync, c.GrabModeAsync, c.CurrentTime);
            if (capture.readShortcut(display, &section.capturing, false)) |text| {
                defer c.wfree(text);
                section.setShortcut(std.mem.span(text));
            }
        }
        section.capturing = 0;
        button.setLabel(tr("Capture"));
        _ = c.XUngrabKeyboard(display, c.CurrentTime);
    }
};
