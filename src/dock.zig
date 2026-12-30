//! The dock, the clips and the drawers. All of them have a main icon, and icons of programs
//! at places that are counted from there.

const std = @import("std");
const common = @import("common.zig");
const docksettings = @import("docksettings.zig");
const timers = @import("timers.zig");
const drawers = @import("drawers.zig");
const launching = @import("docklaunch.zig");
const dockmenu = @import("dockmenu.zig");
const mouse = @import("dockmouse.zig");
const placement = @import("placement.zig");
const slots = @import("dockslots.zig");
const stacking_zig = @import("stacking.zig");
const arrange = @import("arrange.zig");
const cores = @import("x11/window.zig");
const icon_zig = @import("icon.zig");
const iconpaint = @import("iconpaint.zig");
const names = @import("names.zig");
const xinerama = @import("xinerama.zig");
const appicons = @import("appicon.zig");
const applications = @import("application.zig");
const menus = @import("menu.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const windowlevels = @import("windowlevels.zig");
const windows = @import("window.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const tr = common.tr;

/// The dock, the clip or a drawer.
pub const Dock = extern struct {
    screen_ptr: [*c]screens.Screen,
    /// Of the first icon.
    x_pos: c_int,
    y_pos: c_int,
    /// An empty slot has null.
    icon_array: [*c][*c]appicons.AppIcon,
    max_icons: c_int,
    icon_count: c_int,
    /// See kinds.
    type: c_int,
    auto_expand_magic: timers.Timer,
    auto_collapse_magic: timers.Timer,
    auto_raise_magic: timers.Timer,
    auto_lower_magic: timers.Timer,
    auto_collapse: bool,
    /// When the pointer enters or leaves it.
    auto_raise_lower: bool,
    on_right_side: bool,
    collapsed: bool,
    mapped: bool,
    lowered: bool,
    /// Takes new icons by itself.
    attract_icons: bool,
    lclip_button_pushed: bool,
    rclip_button_pushed: bool,
    menu: [*c]menus.Menu,
};

pub const kinds = struct {
    pub const dock: c_int = 0;
    pub const clip: c_int = 1;
    pub const drawer: c_int = 2;
};

/// Of making an icon omnipresent.
pub const outcome = struct {
    pub const failed: c_int = 0;
    pub const not_applicable: c_int = 1;
    pub const success: c_int = 2;
};

pub const AppIcon = appicons.AppIcon;
pub const Screen = screens.Screen;

pub const has_drops = @hasDecl(c, "USE_DOCK_XDND");

pub fn iconSize() c_int {
    return preferences.icon_size;
}

/// The position of an icon so many places away.
pub fn position(start: c_int, places: c_int) c_int {
    return start +% places *% iconSize();
}

pub fn screenOf(icon: *const AppIcon) *Screen {
    return icon.icon.*.core.*.screen_ptr;
}

pub fn coreOf(icon: *const AppIcon) *cores.Core {
    return icon.icon.*.core;
}

/// The first one is the main icon. Between them can be free entries.
pub fn iconsOf(dock: *const Dock) []?*AppIcon {
    return @ptrCast(dock.icon_array[0..@intCast(dock.max_icons)]);
}

pub fn programsOf(dock: *const Dock) []?*AppIcon {
    return iconsOf(dock)[1..];
}

pub fn mainIcon(dock: *const Dock) *AppIcon {
    return dock.icon_array[0];
}

/// Not for the main one.
fn indexOf(dock: *const Dock, icon: ?*AppIcon) ?usize {
    for (iconsOf(dock)[1..], 1..) |other, i| if (other == icon) return i;
    return null;
}

pub fn isMainClipIcon(icon: *AppIcon) bool {
    return screenOf(icon).clip_icon == @as([*c]AppIcon, icon);
}

pub fn currentClip(screen: *const Screen) ?*Dock {
    return screen.workspaces[@intCast(screen.current_workspace)].*.clip;
}

// Their life

/// The name is for a drawer that we know already.
pub fn wDockCreate(screen: *Screen, kind: c_int, name: ?[*:0]const u8) *Dock {
    const max_icons = switch (kind) {
        kinds.clip => c.DOCK_MAX_ICONS,
        kinds.drawer => @divTrunc(screen.scr_width, iconSize()),
        else => @divTrunc(screen.scr_height, iconSize()),
    };
    const icons = gpa.alloc(?*AppIcon, @intCast(max_icons)) catch common.oom();
    @memset(icons, null);
    const icon = createMainIcon(screen, kind, name);
    icons[0] = icon;

    const dock = gpa.create(Dock) catch common.oom();
    dock.* = std.mem.zeroInit(Dock, .{
        .screen_ptr = screen,
        .type = kind,
        .x_pos = icon.x_pos,
        .y_pos = icon.y_pos,
        .icon_array = @as([*c][*c]AppIcon, @ptrCast(icons.ptr)),
        .max_icons = max_icons,
        .icon_count = 1,
        .on_right_side = kind != kinds.drawer or screen.dock.*.on_right_side,
        .lowered = true,
    });
    icon.dock = dock;
    stacking_zig.wRaiseFrame(coreOf(icon));
    cores.wCoreMove(coreOf(icon), icon.x_pos, icon.y_pos);
    dock.menu = dockmenu.create(screen, kind);

    if (kind == kinds.drawer) {
        drawers.append(screen, dock);
        dock.auto_collapse = true;
        // Unlike a clip, it never disappears with its workspace
        dock.mapped = true;
    }
    return dock;
}

/// There is only one for all clips.
pub fn createMainIcon(screen: *Screen, kind: c_int, name: ?[*:0]const u8) *AppIcon {
    if (kind == kinds.clip and screen.clip_icon != null) return screen.clip_icon;

    const icon: *AppIcon = switch (kind) {
        kinds.clip => appicons.wAppIconCreateForDock(screen, null, "Logo", "WMClip", icon_zig.tiles.clip),
        kinds.drawer => appicons.wAppIconCreateForDock(screen, null, name orelse drawers.newName(screen), "WMDrawer", icon_zig.tiles.drawer),
        else => appicons.wAppIconCreateForDock(screen, null, "Logo", "WMDock", icon_zig.tiles.normal),
    };
    icon.xindex = 0;
    icon.yindex = 0;
    mouse.listen(icon);
    cores.wCoreMap(coreOf(icon));
    icon.x_pos = if (kind == kinds.dock) xOnSide(screen, true) else 0;
    icon.y_pos = 0;
    icon.docked = true;
    if (kind == kinds.clip or (kind == kinds.dock and preferences.flags.clip_merged_in_dock)) screen.clip_icon = icon;
    return icon;
}

/// Where the dock is on the left or on the right.
pub fn xOnSide(screen: *Screen, right: bool) c_int {
    if (preferences.keep_dock_on_primary_head == 0) return if (right) screen.scr_width - iconSize() else 0;
    const head = xinerama.wGetRectForHead(screen, screen.xine_info.primary_head);
    return if (right) head.pos.x + cast(c_int, head.size.width) - iconSize() else head.pos.x;
}

/// Only for clips. The main icon and the menu are also those of the others.
pub fn wDockDestroy(clip: *Dock) void {
    for (programsOf(clip)) |maybe| if (maybe) |icon| takeOut(clip, icon);
    const screen: *Screen = clip.screen_ptr;
    if (preferences.auto_arrange_icons != 0) arrange.wArrangeIcons(screen, c.True);
    free(clip);
}

/// When all icons are gone.
pub fn free(dock: *Dock) void {
    const screen: *Screen = dock.screen_ptr;
    mouse.stopTimers(dock);
    if (screen.last_dock == @as([*c]Dock, dock)) screen.last_dock = null;
    gpa.free(iconsOf(dock));
    gpa.destroy(dock);
}

// Their icons

/// The icon goes to the others if its program runs, or else it is destroyed.
pub fn takeOut(dock: *Dock, icon: *AppIcon) void {
    const stays = icon.running and objects.wApplicationOf(icon.main_window) != null;
    const is_hidden = !dock.mapped or dock.collapsed;
    wDockDetach(dock, icon);
    if (!stays) return;
    placement.PlaceIcon(dock.screen_ptr, &icon.x_pos, &icon.y_pos, xinerama.wGetHeadForWindow(icon.icon.*.owner));
    cores.wCoreMove(coreOf(icon), icon.x_pos, icon.y_pos);
    if (is_hidden) cores.wCoreMap(coreOf(icon));
}

pub fn takeAllOut(dock: *Dock, icons: []const *AppIcon) void {
    for (icons) |icon| takeOut(dock, icon);
    if (preferences.auto_arrange_icons != 0) arrange.wArrangeIcons(dock.screen_ptr, c.True);
}

const Answer = enum { told, cancelled, gone };

/// How to start the program. The icon is gone if the program ends meanwhile.
pub fn askForCommand(icon: *AppIcon, title: [*:0]const u8) Answer {
    common.retain(icon);
    defer common.release(icon);
    icon.editing = true;
    defer icon.editing = false;

    var text: [*c]u8 = null;
    const answered = dockmenu.askForText(screenOf(icon), title, tr("Type the command used to launch the application"), &text);
    if (answered and !icon.destroyed and text != null and !isNoCommand(text)) {
        icon.command = text;
        return .told;
    }
    common.free(text);
    if (icon.destroyed) return .gone;
    return if (answered) .told else .cancelled;
}

/// This is how the saved state says that there is none.
pub fn isNoCommand(command: [*:0]const u8) bool {
    return command[0] == 0 or std.mem.orderZ(u8, command, "-") == .eq;
}

/// Some programs tell it.
fn findCommand(icon: *AppIcon) bool {
    if (icon.command != null) return true;
    const owner: *windows.Window = icon.icon.*.owner orelse return false;
    icon.command = names.GetCommandForWindow(owner.client_win);
    return icon.command != null;
}

fn place(dock: *const Dock, icon: *AppIcon, column: c_int, row: c_int) void {
    icon.xindex = @truncate(column);
    icon.yindex = @truncate(row);
    icon.x_pos = position(dock.x_pos, column);
    icon.y_pos = position(dock.y_pos, row);
}

fn putUnderPrevious(dock: *const Dock, index: usize) void {
    const icons = iconsOf(dock);
    stacking_zig.MoveInStackListUnder(coreOf(icons[index - 1].?), coreOf(icons[index].?));
}

/// For one that is in no dock. Returns whether it is now.
pub fn wDockAttachIcon(dock: *Dock, icon: *AppIcon, column: c_int, row: c_int) c.Bool {
    icon.editing = false;
    // "Keep Icon" asks for the command of an attracted one
    if (!findCommand(icon) and (dock.type == kinds.dock or !icon.attracted)) switch (askForCommand(icon, tr("Dock Icon"))) {
        .told => {},
        .gone => return c.False,
        .cancelled => {
            if (dock.type != kinds.clip) return c.False;
            icon.attracted = true;
            icon.icon.*.shadowed = true;
        },
    };

    // It may have become full while we asked
    const free_entry = indexOf(dock, null) orelse return c.False;
    dock.icon_array[free_entry] = icon;
    dock.icon_count += 1;
    icon.dock = dock;
    icon.omnipresent = false;
    icon.running = true;
    icon.launching = false;
    icon.docked = true;
    place(dock, icon, column, row);
    mouse.listen(icon);
    putUnderPrevious(dock, free_entry);
    appicons.wAppIconMove(icon, icon.x_pos, icon.y_pos);
    iconpaint.wIconPaint(icon.icon);
    appicons.save_appicon(icon);
    if (preferences.auto_arrange_icons != 0) arrange.wArrangeIcons(dock.screen_ptr, c.True);

    if (has_drops) proposeCommand(&icon.dnd_command, icon.command, "%d");
    proposeCommand(&icon.paste_command, icon.command, "%s");
    return c.True;
}

fn proposeCommand(target: *[*c]u8, command: ?[*:0]const u8, argument: []const u8) void {
    if (target.* != null) return;
    const text = std.fmt.allocPrintSentinel(gpa, "{s} {s}", .{ command orelse return, argument }, 0) catch common.oom();
    target.* = text.ptr;
}

/// It has another place in the same dock.
pub fn wDockReattachIcon(dock: *Dock, icon: *AppIcon, column: c_int, row: c_int) void {
    place(dock, icon, column, row);
}

/// Returns whether it is there now.
pub fn wDockMoveIconBetweenDocks(from: *Dock, maybe: ?*Dock, icon: *AppIcon, column: c_int, row: c_int) c.Bool {
    const to = maybe orelse return c.False;
    if (from == to) return c.True;

    // The other ones can have icons without a command. It would not be clear which icon is
    // meant if there are many
    if (to.type == kinds.dock and !findCommand(icon) and askForCommand(icon, tr("Dock Icon")) != .told) return c.False;
    if (to.type != kinds.clip) _ = wClipMakeIconOmnipresent(icon, c.False);

    // It may have become full while we asked, or have too many icons that are on all workspaces
    if (to.icon_count >= to.max_icons) return c.False;
    from.icon_array[indexOf(from, icon).?] = null;
    from.icon_count -= 1;
    const free_entry = indexOf(to, null).?;
    to.icon_array[free_entry] = icon;
    to.icon_count += 1;
    icon.dock = to;

    if (icon.icon.*.selected) icon_zig.wIconSelect(icon.icon);
    // In these it is one to keep
    if (icon.command != null and to.type != kinds.clip) {
        icon.attracted = false;
        icon.icon.*.shadowed = false;
    }
    if (from.auto_collapse or from.auto_raise_lower) mouse.left(from);
    place(to, icon, column, row);
    putUnderPrevious(to, free_entry);
    iconpaint.wIconPaint(icon.icon);
    return c.True;
}

/// Destroys the icon if its program does not run.
pub fn wDockDetach(dock: *Dock, icon: *AppIcon) void {
    if (icon.panel) |panel| docksettings.DestroyDockAppSettingsPanel(panel);
    // It has to know its dock for this
    _ = wClipMakeIconOmnipresent(icon, c.False);

    const image: *icon_zig.Icon = icon.icon;
    icon.docked = false;
    icon.dock = null;
    icon.attracted = false;
    icon.auto_launch = false;
    image.shadowed = false;
    if (image.selected) icon_zig.wIconSelect(image);
    forget(&icon.command);
    if (has_drops) forget(&icon.dnd_command);
    forget(&icon.paste_command);

    if (indexOf(dock, icon)) |i| dock.icon_array[i] = null;
    icon.xindex = -1;
    icon.yindex = -1;
    dock.icon_count -= 1;
    icon_zig.remove_cache_icon(image.file);

    const application: ?*applications.Application = objects.wApplicationOf(icon.main_window);
    if (!icon.running or application == null) {
        // One that should not have an icon runs without the dock knowing
        if (application) |known| if (known.app_icon == @as([*c]AppIcon, icon)) {
            known.app_icon = null;
        };
        appicons.wAppIconDestroy(icon);
    } else {
        const descriptor = &image.core.*.descriptor;
        descriptor.handle_mousedown = appicons.appIconMouseDown;
        descriptor.handle_enternotify = null;
        descriptor.handle_leavenotify = null;
        descriptor.parent_type = .app_icon;
        descriptor.parent = icon;
        stacking_zig.ChangeStackingLevel(image.core, windowlevels.icons);
        iconpaint.wIconPaint(image);
        if (preferences.auto_arrange_icons != 0) arrange.wArrangeIcons(dock.screen_ptr, c.True);
    }
    if (dock.auto_collapse or dock.auto_raise_lower) mouse.left(dock);
}

fn forget(text: *[*c]u8) void {
    common.free(text.*);
    text.* = null;
}

// Icons that are in the clips of all workspaces

fn canBeOmnipresent(icon: *const AppIcon) bool {
    const screen = screenOf(icon);
    for (screen.workspaces[0..@intCast(screen.workspace_count)]) |workspace| {
        const clip: *Dock = workspace.*.clip;
        if (icon.dock == @as([*c]Dock, clip)) continue;
        if (clip.icon_count + screen.global_icon_count >= clip.max_icons) return false;
        for (iconsOf(clip)) |maybe| if (maybe) |other| {
            if (other.xindex == icon.xindex and other.yindex == icon.yindex) return false;
        };
    }
    return true;
}

pub fn wClipMakeIconOmnipresent(icon: *AppIcon, omnipresent: c_int) c_int {
    const screen = screenOf(icon);
    if ((screen.dock != null and icon.dock == screen.dock) or isMainClipIcon(icon)) return outcome.not_applicable;
    if (icon.omnipresent == (omnipresent != 0)) return outcome.success;
    defer iconpaint.wIconPaint(icon.icon);

    if (omnipresent == 0) {
        icon.omnipresent = false;
        var link: *[*c]appicons.Chain = &screen.global_icons;
        while (link.* != null) : (link = &link.*.*.next) if (link.*.*.aicon == @as([*c]AppIcon, icon)) {
            const found = link.*;
            link.* = found.*.next;
            common.free(found);
            screen.global_icon_count -= 1;
            break;
        };
        return outcome.success;
    }
    if (!canBeOmnipresent(icon)) return outcome.failed;
    icon.omnipresent = true;
    const new = gpa.create(appicons.Chain) catch common.oom();
    new.* = .{ .aicon = icon, .next = screen.global_icons };
    screen.global_icons = new;
    screen.global_icon_count += 1;
    return outcome.success;
}

pub fn wClipUpdateForWorkspaceChange(screen: *Screen, number: c_int) void {
    if (preferences.flags.noclip) return;
    const clip: *Dock = screen.workspaces[@intCast(number)].*.clip;
    screen.clip_icon.*.dock = clip;
    if (screen.current_workspace == number) return;
    const old: *Dock = currentClip(screen).?;

    var next: ?*appicons.Chain = screen.global_icons;
    while (next) |link| : (next = link.next) {
        const icon: *AppIcon = link.aicon;
        _ = wDockMoveIconBetweenDocks(icon.dock, clip, icon, icon.xindex, icon.yindex);
        if (clip.collapsed) cores.wCoreUnmap(coreOf(icon));
    }

    wDockHideIcons(old);
    if (old.auto_raise_lower) {
        timers.stop(&old.auto_raise_magic);
        wDockLower(old);
    }
    if (old.auto_collapse) {
        timers.stop(&old.auto_expand_magic);
        old.collapsed = true;
    }
    wDockShowIcons(clip);
}

// All of them together

/// All but the main one.
pub fn wDockHideIcons(maybe: ?*Dock) void {
    const dock = maybe orelse return;
    for (programsOf(dock)) |program| if (program) |icon| cores.wCoreUnmap(coreOf(icon));
    dock.mapped = false;
    launching.paint(mainIcon(dock));
}

pub fn wDockShowIcons(maybe: ?*Dock) void {
    const dock = maybe orelse return;
    const main = mainIcon(dock);
    move(dock, main.x_pos, main.y_pos);
    if (!dock.collapsed) for (programsOf(dock)) |program| if (program) |icon| cores.wCoreMap(coreOf(icon));
    dock.mapped = true;
    launching.paint(main);
}

/// With those of the drawers, if it is the dock.
pub fn wDockLower(dock: *Dock) void {
    var others: drawers.Iterator = .of(dock);
    while (others.next()) |drawer| wDockLower(drawer);
    for (iconsOf(dock)) |maybe| if (maybe) |icon| stacking_zig.wLowerFrame(coreOf(icon));
}

pub fn wDockRaise(dock: *Dock) void {
    const icons = iconsOf(dock);
    for (0..icons.len) |i| if (icons[icons.len - 1 - i]) |icon| stacking_zig.wRaiseFrame(coreOf(icon));
    var others: drawers.Iterator = .of(dock);
    while (others.next()) |drawer| wDockRaise(drawer);
}

pub fn wDockRaiseLower(dock: *Dock) void {
    const stacking: *cores.Stacking = coreOf(mainIcon(dock)).stacking;
    const is_on_top = stacking.above == null or stacking.above.*.stacking.*.window_level != stacking.window_level;
    if (is_on_top) wDockLower(dock) else wDockRaise(dock);
}

/// Whether it is among the windows, or always above them.
pub fn toggleLowered(dock: *Dock) void {
    dock.lowered = !dock.lowered;
    for (iconsOf(dock)) |maybe| if (maybe) |icon| {
        useLevel(dock, icon);
        if (dock.lowered) stacking_zig.wLowerFrame(coreOf(icon));
    };
    if (dock.type != kinds.dock) return;
    var others: drawers.Iterator = .of(dock);
    while (others.next()) |drawer| toggleLowered(drawer);
    screens.wScreenUpdateUsableArea(dock.screen_ptr);
}

pub fn useLevel(dock: *const Dock, icon: *const AppIcon) void {
    stacking_zig.ChangeStackingLevel(coreOf(icon), if (dock.lowered) windowlevels.normal else windowlevels.dock);
}

pub fn toggleCollapsed(dock: *Dock) void {
    dock.collapsed = !dock.collapsed;
    if (dock.collapsed) wDockHideIcons(dock) else wDockShowIcons(dock);
}

/// The dock takes its drawers with it.
pub fn move(dock: *Dock, x: c_int, y: c_int) void {
    var others: drawers.Iterator = .of(dock);
    while (others.next()) |drawer| move(drawer, x, drawer.y_pos -% dock.y_pos +% y);
    dock.x_pos = x;
    dock.y_pos = y;
    for (iconsOf(dock)) |maybe| if (maybe) |icon| {
        icon.x_pos = position(x, icon.xindex);
        icon.y_pos = position(y, icon.yindex);
        cores.wCoreMove(coreOf(icon), icon.x_pos, icon.y_pos);
    };
}

/// Goes to the side where the dock is now said to be.
pub fn wDockSwap(dock: *Dock) void {
    const screen: *Screen = dock.screen_ptr;
    const x = xOnSide(screen, dock.on_right_side);
    drawers.swap(screen, x);
    dock.x_pos = x;
    for (iconsOf(dock)) |maybe| if (maybe) |icon| {
        icon.x_pos = x;
        cores.wCoreMove(coreOf(icon), x, icon.y_pos);
    };
    screens.wScreenUpdateUsableArea(screen);
}

/// After a monitor is gone, a clip goes to about the same place on another one.
pub fn wClipSnapToHead(clip: *Dock) void {
    const screen: *Screen = clip.screen_ptr;
    const size = iconSize();
    var x = clip.x_pos;
    var y = clip.y_pos;
    if (screens.wScreenKeepInside(screen, &x, &y, size, size) == 0) return;

    const head = xinerama.wGetRectForHead(screen, xinerama.wGetHeadForRect(screen, slots.rectAt(clip.x_pos, clip.y_pos)));
    move(
        clip,
        head.pos.x + onHead(clip.x_pos - head.pos.x, head.size.width),
        head.pos.y + onHead(clip.y_pos - head.pos.y, head.size.height),
    );
}

fn onHead(offset: c_int, length: c_uint) c_int {
    const share = std.math.clamp(cast(f32, offset) / cast(f32, length), 0, 1);
    return cast(c_int, share * cast(f32, cast(c_int, length) - iconSize()));
}

// Their tiles

const Line = struct {
    tile: *c.RImage,
    how: c_uint,
    color: c.RColor,

    const black: c.RColor = .{ .red = 0, .green = 0, .blue = 0, .alpha = 255 };

    fn darker(tile: *c.RImage) Line {
        return .{ .tile = tile, .how = c.RSubtractOperation, .color = dark };
    }

    fn lighter(tile: *c.RImage) Line {
        return .{ .tile = tile, .how = c.RAddOperation, .color = light };
    }

    const dark: c.RColor = .{ .red = 60, .green = 60, .blue = 60, .alpha = 0 };
    const light: c.RColor = .{ .red = 80, .green = 80, .blue = 80, .alpha = 0 };

    fn draw(line: Line, x0: c_int, y0: c_int, x1: c_int, y1: c_int) void {
        c.ROperateLine(line.tile, line.how, x0, y0, x1, y1, &line.color);
    }
};

/// The buttons that change the workspace are in two corners.
pub fn wClipMakeTile(normal: *c.RImage) *c.RImage {
    const tile: *c.RImage = c.RCloneImage(normal);
    const size = iconSize();
    const button = @divTrunc(c.CLIP_BUTTON_SIZE * size, 64);
    const start = size - 1 - button;
    const arrow = button - 15;
    const darker: Line = .darker(tile);
    const lighter: Line = .lighter(tile);

    // On the top right
    darker.draw(start, 0, size - 2, button - 1);
    c.RDrawLine(tile, start - 1, 0, size - 1, button + 1, &Line.black);
    lighter.draw(start, 2, size - 3, button);
    darker.draw(size - 7 - arrow, 4, size - 5, 4);
    darker.draw(size - 6 - arrow, 5, size - 5, 6 + arrow);
    lighter.draw(size - 5, 4, size - 5, 6 + arrow);

    // On the bottom left. This one is lighter with the dark color, and the other way round
    const lighter_with_dark: Line = .{ .tile = tile, .how = c.RAddOperation, .color = Line.dark };
    const darker_with_light: Line = .{ .tile = tile, .how = c.RSubtractOperation, .color = Line.light };
    lighter_with_dark.draw(2, start + 2, button - 2, size - 3);
    c.RDrawLine(tile, 0, start - 1, button + 1, size - 1, &Line.black);
    darker_with_light.draw(0, start - 2, button + 1, size - 2);
    darker.draw(4, size - 7 - arrow, 4, size - 5);
    darker.draw(5, size - 6 - arrow, 6 + arrow, size - 5);
    lighter.draw(4, size - 5, 6 + arrow, size - 5);
    return tile;
}

/// An arrow shows to which side it opens.
pub fn wDrawerMakeTile(screen: *const Screen, normal: *c.RImage) *c.RImage {
    const tile: *c.RImage = c.RCloneImage(normal);
    const last = iconSize() - 1;
    const middle = @divTrunc(iconSize(), 2);
    const darker: Line = .darker(tile);
    const lighter: Line = .lighter(tile);
    if (screen.dock == null or screen.dock.*.on_right_side) {
        darker.draw(11, middle - 7, 4, middle);
        darker.draw(11, middle + 7, 4, middle);
        lighter.draw(11, middle - 7, 11, middle + 7);
    } else {
        darker.draw(last - 11, middle - 7, last - 4, middle);
        lighter.draw(last - 11, middle + 7, last - 4, middle);
        darker.draw(last - 11, middle - 7, last - 11, middle + 7);
    }
    return tile;
}
