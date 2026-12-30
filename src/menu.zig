//! Menus: their entries, and what the user does with them. menupaint.zig has their looks.
//!
//! Each menu has a copy, its "brother", with the same entries. When the user tears off a
//! submenu, the copy takes its place in the parent, so that it can still be opened there. The
//! copy of a root menu opens if the menu itself was torn off. "buttoned" means torn off: there
//! is a button to close the menu then.

const std = @import("std");
const common = @import("common.zig");
const cores = @import("x11/window.zig");
const cursors = @import("x11/cursors.zig");
const dialogs = @import("dialogs.zig");
const events = @import("x11/events.zig");
const framepaint = @import("framepaint.zig");
const framewin = @import("framewin.zig");
const input = @import("x11/input.zig");
const keyboard_zig = @import("x11/keyboard.zig");
const menupaint = @import("menupaint.zig");
const notifications = @import("notifications.zig");
const objects = @import("x11/objects.zig");
const pictures = @import("pictures.zig");
const pixmaps = @import("pixmap.zig");
const timers = @import("timers.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const tr = common.tr;
const plist = @import("plist.zig");
const preferences = @import("preferences.zig");
const rootmenu = @import("rootmenu.zig");
const screens = @import("screen.zig");
const stacking = @import("stacking.zig");
const switchmenu = @import("switchmenu.zig");
const windowlevels = @import("windowlevels.zig");
const windows = @import("window.zig");
const winmenu = @import("winmenu.zig");
const workspaces = @import("workspace.zig");
const xinerama = @import("xinerama.zig");
const PropList = @import("base").proplist.PropList;

pub const Menu = extern struct {
    parent: [*c]Menu,
    /// The same menu again: an open one that is torn off does not leave its place.
    brother: [*c]Menu,
    /// When the file of the root menu was read.
    timestamp: c_longlong,
    frame: [*c]framewin.Frame,
    menu: [*c]cores.Core,
    surface: ?*menupaint.Surface,
    /// On the screen.
    frame_x: c_int,
    frame_y: c_int,
    /// The menu and its brother share them.
    entries: [*c][*c]Entry,
    /// So many have space.
    alloced_entries: c_short,
    /// The submenus.
    cascades: [*c][*c]Menu,
    cascade_no: c_short,
    /// So many it has.
    entry_no: c_short,
    /// -1 if there is none.
    selected_entry: c_short,
    entry_height: c_short,
    /// Scrolls it.
    timer: timers.Timer,
    jump_back: ?*JumpBack,
    on_destroy: ?*const fn (menu: [*c]Menu) callconv(.c) void,
    flags: Flags,

    pub const Flags = extern struct {
        titled: bool,
        /// Its size is known.
        realized: bool,
        /// It belongs to a program, or is the root menu.
        app_menu: bool,
        mapped: bool,
        /// It has a close button, because it was torn off.
        buttoned: bool,
        /// Its submenus are on the left.
        open_to_left: bool,
        lowered: bool,
        /// It is the second one.
        brother: bool,
        shaded: bool,
    };
};

pub const Entry = extern struct {
    order: c_int,
    text: [*c]u8,
    /// On the right, such as a shortcut.
    rtext: [*c]u8,
    /// In front of the text. Can be null.
    icon: [*c]pixmaps.Pixmap,
    callback: ?*const fn (menu: [*c]Menu, entry: [*c]Entry) callconv(.c) void,
    /// For the data, when the entry goes.
    free_cdata: ?*const fn (data: ?*anyopaque) callconv(.c) void,
    /// For the callback.
    clientdata: ?*anyopaque,
    /// Index of its submenu, or -1.
    cascade: c_int,
    /// The windows that it is for. Only used with -Dusermenu.
    instances: ?*plist.PropList,
    flags: Flags,

    pub const Flags = extern struct {
        /// It can be chosen.
        enabled: bool,
        /// It has a mark on the left.
        indicator: bool,
        indicator_on: bool,
        indicator_type: u8,
        editable: bool,
    };
};

/// Pictures at the beginning of an entry.
pub const signs = struct {
    pub const diamond: c_int = 1;
    pub const check: c_int = 2;
    pub const miniwindow: c_int = 3;
    pub const hidden: c_int = 4;
    pub const shaded: c_int = 5;
    pub const snap_vertically: c_int = 6;
    pub const snap_horizontally: c_int = 7;
    pub const snap_right: c_int = 8;
    pub const snap_left: c_int = 9;
    pub const snap_top: c_int = 10;
    pub const snap_bottom: c_int = 11;
    pub const snap_top_left: c_int = 12;
    pub const snap_top_right: c_int = 13;
    pub const snap_bottom_left: c_int = 14;
    pub const snap_bottom_right: c_int = 15;
    pub const tiled: c_int = 16;
    pub const central: c_int = 17;
};

/// How close to the edge of the screen a menu begins to scroll.
const scroll_border = 5;

/// The workspaces come after "New", "Destroy Last" and "Last Used" in their menu.
const first_workspace = 3;

const longest_path = 510;

const Callback = fn ([*c]Menu, [*c]Entry) callconv(.c) void;

fn screenOf(menu: *const Menu) *screens.Screen {
    return menu.frame.*.screen_ptr;
}

fn entriesOf(menu: *const Menu) []const *Entry {
    if (menu.entries == null) return &.{};
    return @as([*]const *Entry, @ptrCast(menu.entries))[0..@intCast(menu.entry_no)];
}

/// The submenus. An entry that was removed may have left a gap.
fn submenusOf(menu: *const Menu) []?*Menu {
    if (menu.cascades == null) return &.{};
    return @as([*]?*Menu, @ptrCast(menu.cascades))[0..@intCast(menu.cascade_no)];
}

/// The copy if the submenu was torn off.
fn submenuOf(menu: *const Menu, entry: *const Entry) ?*Menu {
    return if (entry.cascade < 0) null else submenusOf(menu)[@intCast(entry.cascade)];
}

fn selectedEntry(menu: *const Menu) ?*Entry {
    return if (menu.selected_entry < 0) null else entriesOf(menu)[@intCast(menu.selected_entry)];
}

fn selectedSubmenu(menu: *const Menu) ?*Menu {
    return submenuOf(menu, selectedEntry(menu) orelse return null);
}

/// The menu itself, also if this is the copy.
fn originalOf(menu: *Menu) *Menu {
    return if (menu.flags.brother) menu.brother else menu;
}

/// With the border.
fn widthOf(menu: *const Menu) c_int {
    return menu.frame.*.core.*.width + 2 * screenOf(menu).frame_border_width;
}

fn heightOf(menu: *const Menu) c_int {
    return menu.frame.*.core.*.height + 2 * screenOf(menu).frame_border_width;
}

/// In the entries of the menu.
fn entryTop(menu: *const Menu, index: c_int) c_int {
    return index * menu.entry_height;
}

const Area = struct {
    left: c_int,
    top: c_int,
    right: c_int,
    bottom: c_int,

    fn of(screen: *screens.Screen, monitor: c_int) Area {
        const rect = xinerama.wGetRectForHead(screen, monitor);
        return .{
            .left = rect.pos.x,
            .top = rect.pos.y,
            .right = rect.pos.x + cast(c_int, rect.size.width),
            .bottom = rect.pos.y + cast(c_int, rect.size.height),
        };
    }

    /// The monitor with the pointer.
    fn current(screen: *screens.Screen) Area {
        return .of(screen, xinerama.wGetHeadForPointerLocation(screen));
    }

    fn at(screen: *screens.Screen, x: c_int, y: c_int) Area {
        return .of(screen, xinerama.wGetHeadForPoint(screen, .{ .x = x, .y = y }));
    }
};

// Creating

/// Without a title there is no title bar.
pub fn wMenuCreate(screen: *screens.Screen, title: ?[*:0]const u8, main_menu: c_int) *Menu {
    const menu = createOne(screen, title, main_menu != 0);
    const copy = createOne(screen, title, main_menu != 0);
    observe(copy);
    copy.flags.brother = true;
    copy.brother = menu;
    menu.brother = copy;
    observe(menu);
    return menu;
}

/// The root menu of a program.
pub fn wMenuCreateForApp(screen: *screens.Screen, title: ?[*:0]const u8, main_menu: c_int) *Menu {
    const menu = wMenuCreate(screen, title, main_menu);
    menu.flags.app_menu = true;
    menu.brother.*.flags.app_menu = true;
    return menu;
}

fn createOne(screen: *screens.Screen, title: ?[*:0]const u8, is_main: bool) *Menu {
    const level: c_int = if (is_main and !@hasDecl(c, "SINGLE_MENULEVEL")) windowlevels.main_menu else windowlevels.submenu;
    var flags: c_int = framewin.features.border;
    if (title != null) flags |= framewin.features.titlebar | framewin.features.right_button;
    const frame: *framewin.Frame = framewin.wFrameWindowCreate(
        screen,
        level,
        8,
        2,
        1,
        1,
        &preferences.menu_title_clearance,
        &preferences.menu_title_min_height,
        &preferences.menu_title_max_height,
        flags,
        @ptrCast(&screen.menu_title_texture),
        null,
        @ptrCast(&screen.menu_title_color),
        &screen.menu_title_font,
        null,
    );
    const menu = gpa.create(Menu) catch common.oom();
    menu.* = std.mem.zeroInit(Menu, .{
        .frame = frame,
        .selected_entry = -1,
        .frame_x = screen.app_menu_x,
        .frame_y = screen.app_menu_y,
    });
    menu.flags.titled = title != null;
    receiveClicks(frame.core, menu);
    framewin.wFrameWindowHideButton(frame, framewin.features.right_button);
    if (title) |text| {
        frame.title = common.copyText(text);
        frame.on_mousedown_titlebar = titlePressed;
        frame.on_dblclick_titlebar = titleDoubleClicked;
    }
    frame.flags.justification = preferences.justification.left;
    frame.rbutton_image = screen.b_pixmaps[pictures.buttons.close];
    frame.on_click_right = closeClicked;
    frame.child = menu;

    menu.menu = cores.wCoreCreate(frame.core, 0, frame.top_width, frame.core.*.width, 10);
    receiveClicks(menu.menu, menu);
    cores.wCoreMap(menu.menu);
    events.wSendRequests();
    return menu;
}

fn receiveClicks(core: *cores.Core, menu: *Menu) void {
    core.descriptor.parent = menu;
    core.descriptor.parent_type = .menu;
    core.descriptor.handle_mousedown = pressed;
}

fn observe(menu: *Menu) void {
    notifications.observe(&notifications.menu_appearance, menu, entriesLookDifferent);
    notifications.observe(&notifications.menu_title_appearance, menu, titleLooksDifferent);
}

fn stopObserving(menu: *Menu) void {
    notifications.menu_appearance.remove(menu);
    notifications.menu_title_appearance.remove(menu);
}

fn entriesLookDifferent(menu: *Menu, changes: notifications.Appearance) void {
    if (!menu.flags.realized) return;
    if (changes.font) realizeAgain(menu);
    if (changes.textures or changes.colors) menupaint.wMenuPaint(menu);
}

fn titleLooksDifferent(menu: *Menu, changes: notifications.Appearance) void {
    if (!menu.flags.realized or !menu.flags.titled) return;
    if (changes.font) realizeAgain(menu);
    if (changes.textures) menu.frame.*.flags.need_texture_remake = true;
    if (changes.textures or changes.colors) framepaint.wFrameWindowPaint(menu.frame);
}

fn realizeAgain(menu: *Menu) void {
    menu.flags.realized = false;
    menupaint.wMenuRealize(menu);
}

// Entries

/// With a negative index it is the last one. The caller has to call wMenuRealize() at the end.
pub fn wMenuInsertCallback(menu: *Menu, index: c_int, text: ?[*:0]const u8, callback: ?*const Callback, data: ?*anyopaque) *Entry {
    const copy: *Menu = menu.brother;
    menu.flags.realized = false;
    copy.flags.realized = false;

    if (menu.entry_no >= menu.alloced_entries) {
        menu.alloced_entries += 5;
        menu.entries = common.grow(menu.entries, menu.alloced_entries);
        copy.entries = menu.entries;
        copy.alloced_entries = menu.alloced_entries;
    }
    const place: c_short = if (index < 0 or index >= menu.entry_no) menu.entry_no else @intCast(index);
    var i = menu.entry_no;
    while (i > place) : (i -= 1) {
        menu.entries[@intCast(i)] = menu.entries[@intCast(i - 1)];
        menu.entries[@intCast(i)].*.order += 1;
    }
    const entry = gpa.create(Entry) catch common.oom();
    entry.* = std.mem.zeroInit(Entry, .{
        .order = place,
        .text = common.copyText(text.?),
        .cascade = -1,
        .clientdata = data,
        .callback = callback,
    });
    entry.flags.enabled = true;
    menu.entries[@intCast(place)] = entry;
    menu.entry_no += 1;
    copy.entry_no = menu.entry_no;
    return entry;
}

/// Gives the entry a submenu.
pub fn wMenuEntrySetCascade(menu: *Menu, entry: *Entry, submenu: *Menu) void {
    const copy: *Menu = menu.brother;
    if (entry.cascade >= 0) {
        menu.flags.realized = false;
        copy.flags.realized = false;
    }
    submenu.parent = menu;
    submenu.brother.*.parent = copy;

    const place = std.mem.findScalar(?*Menu, submenusOf(menu), null) orelse place: {
        growSubmenus(menu);
        growSubmenus(copy);
        break :place submenusOf(menu).len - 1;
    };
    submenusOf(menu)[place] = submenu;
    submenusOf(copy)[place] = submenu.brother;
    entry.cascade = @intCast(place);

    if (menu.flags.lowered) for ([_]*Menu{ submenu, submenu.brother }) |each| {
        each.flags.lowered = true;
        stacking.ChangeStackingLevel(each.frame.*.core, windowlevels.normal);
    };
    if (!menu.flags.realized) menupaint.wMenuRealize(menu);
}

fn growSubmenus(menu: *Menu) void {
    menu.cascade_no += 1;
    menu.cascades = common.grow(menu.cascades, menu.cascade_no);
}

/// Destroys the submenu of the entry, if there is one.
pub fn wMenuEntryRemoveCascade(menu: *Menu, entry: *Entry) void {
    const submenu = submenuOf(menu, entry) orelse return;
    wMenuDestroy(submenu, c.True);
    const place: usize = @intCast(entry.cascade);
    submenusOf(menu)[place] = null;
    submenusOf(menu.brother)[place] = null;
    entry.cascade = -1;
}

pub fn wMenuRemoveItem(either: *Menu, index: c_int) void {
    const menu = originalOf(either);
    if (index >= menu.entry_no) return;
    const place: usize = @intCast(index);
    const entry = entriesOf(menu)[place];
    wMenuEntryRemoveCascade(menu, entry);
    freeEntry(entry);
    for (place..entriesOf(menu).len - 1) |i| {
        menu.entries[i] = menu.entries[i + 1];
        menu.entries[i].*.order -= 1;
    }
    for ([_]*Menu{ menu, menu.brother }) |each| {
        each.entry_no -= 1;
        // The selection stays with its entry
        if (each.selected_entry == index) {
            each.selected_entry = -1;
        } else if (each.selected_entry > index) each.selected_entry -= 1;
    }
}

fn freeEntry(entry: *Entry) void {
    common.free(entry.text);
    common.free(entry.rtext);
    if (entry.icon) |icon| pixmaps.wPixmapDestroy(icon);
    if (@hasDecl(c, "USER_MENU")) if (entry.instances) |instances| plist.of(instances).?.release();
    if (entry.clientdata) |data| if (entry.free_cdata) |release_data| release_data(data);
    gpa.destroy(entry);
}

pub fn wMenuSetEnabled(menu: *Menu, index: c_int, enable: c_int) void {
    if (index >= menu.entry_no) return;
    entriesOf(menu)[@intCast(index)].flags.enabled = enable != 0;
    const is_selected = @intFromBool(index == menu.selected_entry);
    menupaint.wMenuPaintEntry(menu, index, is_selected);
    menupaint.wMenuPaintEntry(menu.brother, index, is_selected);
}

// Destroying

/// Waiting for the user happens in loops that may call each other. A menu can be destroyed in
/// the meantime, for example by an event that has nothing to do with it.
const loops = struct {
    var running: usize = 0;
    /// Menus that a loop may still use.
    var destroyed: std.ArrayList(*Menu) = .empty;

    fn enter() void {
        running += 1;
    }

    fn leave() void {
        running -= 1;
        if (running > 0) return;
        while (destroyed.pop()) |menu| free(menu, true);
    }
};

/// With its copy, and if `recurse` with its submenus.
pub fn wMenuDestroy(menu: *Menu, recurse: c_int) void {
    if (loops.running == 0) return free(menu, recurse != 0);
    takeAway(menu);
    loops.destroyed.append(gpa, menu) catch common.oom();
}

/// For everybody but the loops it is as if the menu did not exist.
fn takeAway(menu: *Menu) void {
    stopObserving(menu);
    if (menu.on_destroy) |callback| {
        callback(menu);
        menu.on_destroy = null;
    }
    if (menu.flags.mapped) wMenuUnmap(menu);
    if (menu.flags.brother) return;
    takeAway(menu.brother);
    for (submenusOf(menu)) |submenu| takeAway(originalOf(submenu orelse continue));
}

fn free(menu: *Menu, recurse: bool) void {
    stopObserving(menu);
    timers.stop(&menu.timer);
    if (JumpBack.of(menu)) |jump| {
        timers.stop(&jump.timer);
        jump.finish();
    }
    if (menu.on_destroy) |callback| callback(menu);

    // The entries belong to both, the submenus of the copy are the copies
    if (!menu.flags.brother) {
        for (entriesOf(menu)) |entry| freeEntry(entry);
        if (recurse) for (submenusOf(menu)) |submenu| free(originalOf(submenu orelse continue), true);
        common.free(menu.entries);
    }
    menupaint.wMenuReleaseSurface(menu);
    common.free(menu.cascades);
    cores.wCoreDestroy(menu.menu);
    framewin.wFrameWindowDestroy(menu.frame);
    if (!menu.flags.brother) free(menu.brother, false);
    gpa.destroy(menu);
}

// On the screen

/// If it is open already, this selects the first entry. With the keyboard it returns when the
/// user is done with the menu.
pub fn wMenuMapAt(menu: *Menu, x: c_int, y: c_int, keyboard: c_int) void {
    if (!menu.flags.realized) menupaint.wMenuRealize(menu);
    if (menu.flags.mapped) {
        select(menu, 0);
    } else {
        var left = x;
        var top = y;
        if (preferences.wrap_menus != 0) {
            const area: Area = .current(screenOf(menu));
            left = @min(@max(left, area.left), area.right - widthOf(menu));
            top = @min(@max(top, area.top), area.bottom - heightOf(menu));
        }
        cores.wCoreMove(menu.frame.*.core, left, top);
        menu.frame_x = left;
        menu.frame_y = top;
        show(menu);
    }
    if (keyboard != 0) _ = useKeyboard(menu);
}

/// The root menu of a program has its own place.
pub fn wMenuMap(menu: *Menu) void {
    if (!menu.flags.realized) menupaint.wMenuRealize(menu);
    if (menu.flags.app_menu and menu.parent == null) {
        menu.frame_x = screenOf(menu).app_menu_x;
        menu.frame_y = screenOf(menu).app_menu_y;
        cores.wCoreMove(menu.frame.*.core, menu.frame_x, menu.frame_y);
    }
    show(menu);
}

fn show(menu: *Menu) void {
    menu.flags.mapped = true;
    menupaint.wMenuPaint(menu);
    cores.wCoreMap(menu.frame.*.core);
    stacking.wRaiseFrame(menu.frame.*.core);
}

/// Closes its submenus too, but not those that were torn off.
pub fn wMenuUnmap(menu: *Menu) void {
    cores.wCoreUnmap(menu.frame.*.core);
    if (menu.flags.titled and menu.flags.buttoned) framewin.wFrameWindowHideButton(menu.frame, framewin.features.right_button);
    menu.flags.buttoned = false;
    menu.flags.mapped = false;
    menu.flags.open_to_left = false;
    menupaint.wMenuReleaseSurface(menu);
    if (menu.flags.shaded) unshade(menu);
    for (submenusOf(menu)) |maybe| {
        const submenu = maybe orelse continue;
        if (submenu.flags.mapped and !submenu.flags.buttoned) wMenuUnmap(submenu);
    }
    menu.selected_entry = -1;
}

/// If `submenus`, what is open below the menu comes with it.
pub fn wMenuMove(menu: *Menu, x: c_int, y: c_int, submenus: c_int) void {
    menu.frame_x = x;
    menu.frame_y = y;
    cores.wCoreMove(menu.frame.*.core, x, y);
    if (submenus == 0) return;
    const submenu = openSubmenuOf(menu) orelse return;
    const below = if (preferences.align_menus != 0) 0 else @as(c_int, submenu.entry_height) * menu.selected_entry;
    wMenuMove(submenu, x + widthOf(menu), y + below, submenus);
}

/// Not if it was torn off.
fn openSubmenuOf(menu: *const Menu) ?*Menu {
    const submenu = selectedSubmenu(menu) orelse return null;
    return if (submenu.flags.mapped and !submenu.flags.buttoned) submenu else null;
}

/// Moves this menu there, and all those that it came from with it.
fn moveWithParents(menu: *Menu, x: c_int, y: c_int) void {
    var first = menu;
    var left = x;
    var top = y;
    while (@as(?*Menu, first.parent)) |parent| {
        first = parent;
        left -= widthOf(parent);
        if (preferences.align_menus == 0 and parent.selected_entry >= 0) top -= entryTop(parent, parent.selected_entry);
    }
    wMenuMove(first, left, top, c.True);
}

fn raise(menu: *Menu, submenus: bool) void {
    stacking.wRaiseFrame(menu.frame.*.core);
    if (submenus) if (openSubmenuOf(menu)) |submenu| raise(submenu, true);
}

/// The menu where this one began, or a submenu if that was torn off.
fn outermost(menu: *Menu) *Menu {
    var first = menu;
    while (!first.flags.buttoned) {
        const parent: *Menu = first.parent orelse break;
        const entry = selectedEntry(parent) orelse break;
        if (!parent.flags.mapped or !entry.flags.enabled or submenuOf(parent, entry) != first) break;
        first = parent;
    }
    return first;
}

fn setLowered(menu: *Menu, lowered: bool) void {
    const core = menu.frame.*.core;
    if (lowered) {
        stacking.ChangeStackingLevel(core, windowlevels.normal);
        stacking.wLowerFrame(core);
    } else {
        stacking.ChangeStackingLevel(core, if (menu.parent == null) windowlevels.main_menu else windowlevels.submenu);
        stacking.wRaiseFrame(core);
    }
    menu.flags.lowered = lowered;
    for (submenusOf(menu)) |maybe| {
        const submenu = maybe orelse continue;
        if (!submenu.flags.buttoned and submenu.flags.lowered != lowered) setLowered(submenu, lowered);
    }
}

fn shade(menu: *Menu) void {
    framewin.wFrameWindowResize(menu.frame, menu.frame.*.core.*.width, menu.frame.*.top_width - 1);
    menu.flags.shaded = true;
}

fn unshade(menu: *Menu) void {
    framewin.wFrameWindowResize(menu.frame, menu.frame.*.core.*.width, menu.frame.*.top_width + entryTop(menu, menu.entry_no) + menu.frame.*.bottom_width - 1);
    menu.flags.shaded = false;
}

// The selected entry

/// Opens the submenu of the entry and closes that of the one before. -1 is for none.
fn select(menu: *Menu, index: c_int) void {
    if (menu.entries == null or index >= menu.entry_no) return;
    const old = menu.selected_entry;
    if (old == index) return;
    menu.selected_entry = @intCast(index);
    if (old >= 0) {
        menupaint.wMenuPaintEntry(menu, old, c.False);
        if (submenuOf(menu, entriesOf(menu)[@intCast(old)])) |submenu| {
            if (!submenu.flags.buttoned) wMenuUnmap(submenu);
        }
    }
    if (index < 0) return;
    const entry = entriesOf(menu)[@intCast(index)];
    if (entry.cascade >= 0 and entry.flags.enabled and !openSubmenu(menu, index)) return;
    menupaint.wMenuPaintEntry(menu, index, c.True);
}

/// False if it was open already.
fn openSubmenu(menu: *Menu, index: c_int) bool {
    const entry = entriesOf(menu)[@intCast(index)];
    // The callback may make the submenu, or make it again
    if (entry.callback) |callback| {
        const is_open = if (submenuOf(menu, entry)) |submenu| open: {
            const original = originalOf(submenu);
            break :open if (menu.flags.brother) original.flags.mapped else original.flags.buttoned;
        } else false;
        if (!is_open) callback(originalOf(menu), entry);
    }
    const submenu = submenuOf(menu, entry) orelse return true;
    if (submenu.flags.mapped) return false;
    if (!submenu.flags.realized) menupaint.wMenuRealize(submenu);

    var x = menu.frame_x + widthOf(menu);
    const x_on_left = menu.frame_x - widthOf(submenu);
    if (preferences.wrap_menus != 0) {
        if (menu.flags.open_to_left) submenu.flags.open_to_left = true;
        if (submenu.flags.open_to_left) {
            x = @max(0, x_on_left);
            if (x_on_left < 0) submenu.flags.open_to_left = false;
        } else if (x + widthOf(submenu) >= screenOf(menu).scr_width) {
            x = x_on_left;
            submenu.flags.open_to_left = true;
        }
    }
    var y = menu.frame_y;
    if (preferences.align_menus == 0) {
        y += entryTop(menu, index);
        if (menu.flags.titled) y += menu.frame.*.top_width;
        if (submenu.flags.titled) y -= submenu.frame.*.top_width;
    }
    wMenuMapAt(submenu, x, y, c.False);
    submenu.parent = menu;
    return true;
}

/// Something happens if the user chooses it.
fn canRun(entry: *const Entry) bool {
    return entry.callback != null and entry.flags.enabled and entry.cascade < 0;
}

fn blink(menu: *Menu) void {
    const index = menu.selected_entry;
    for (0..c.MENU_BLINK_COUNT) |_| {
        for ([_]c_int{ c.False, c.True }) |selected| {
            menupaint.wMenuPaintEntry(menu, index, selected);
            events.wWaitForServer();
            common.sleep(c.MENU_BLINK_DELAY);
        }
    }
}

/// Closes the menu and those that it came from, up to one that stays: it was torn off, or it
/// is the root menu of a program.
fn close(menu: *Menu) void {
    if (!menu.flags.brother and (menu.flags.buttoned or isProgramRoot(menu))) return;
    select(menu, -1);
    events.wWaitForServer();
    common.sleep(c.MENU_BLINK_DELAY / 2);
    wMenuUnmap(menu);
    var next: ?*Menu = menu.parent;
    while (next) |parent| : (next = parent.parent) {
        select(parent, -1);
        if (parent.flags.buttoned or (isProgramRoot(parent) and !parent.flags.brother)) break;
        wMenuUnmap(parent);
    }
}

fn isProgramRoot(menu: *const Menu) bool {
    return menu.flags.app_menu and menu.parent == null;
}

/// Closes copies that are open below the menu.
fn closeCopies(menu: *Menu) void {
    for (submenusOf(menu)) |maybe| {
        const submenu = maybe orelse continue;
        const copy = if (submenu.flags.brother) submenu else submenu.brother;
        if (!copy.*.flags.mapped) continue;
        select(copy.*.parent, -1);
        return closeCopies(copy);
    }
}

// The keyboard

/// True if the user goes back to the parent, false if the menus close.
fn useKeyboard(menu: *Menu) bool {
    loops.enter();
    defer loops.leave();

    const old_x = menu.frame_x;
    const old_y = menu.frame_y;
    const area: Area = .current(screenOf(menu));
    input.wGrabKeyboard(menu.frame.*.core.*.window, c.True);
    moveWithParents(
        menu,
        if (old_x + widthOf(menu) >= area.right) area.right - widthOf(menu) - 1 else old_x,
        @min(old_y, area.bottom - menu.frame.*.top_width),
    );

    const chosen = while (menu.flags.mapped) {
        input.wReleaseKeyboard();
        var event: events.Event = undefined;
        events.wWaitForEvent(c.ExposureMask | c.ButtonMotionMask | c.ButtonPressMask | c.ButtonReleaseMask |
            c.KeyPressMask | c.KeyReleaseMask | c.SubstructureNotifyMask, &event);
        const kind = event.type;
        if (kind != c.KeyPress) {
            events.wHandleEvent(&event);
            if (kind == c.ButtonPress) break null;
            continue;
        }
        switch (symbolOf(&event)) {
            c.XK_Escape => break null,
            c.XK_Return, c.XK_KP_Enter => break selectedEntry(menu),
            c.XK_Home, c.XK_KP_Home => selectVisibly(menu, 0),
            c.XK_End, c.XK_KP_End => selectVisibly(menu, menu.entry_no - 1),
            c.XK_Up, c.XK_KP_Up => selectVisibly(menu, (if (menu.selected_entry <= 0) menu.entry_no else menu.selected_entry) - 1),
            c.XK_Down, c.XK_KP_Down => selectVisibly(menu, if (menu.selected_entry == menu.entry_no - 1) 0 else menu.selected_entry + 1),
            c.XK_Right, c.XK_KP_Right => {
                const submenu = selectedSubmenu(menu) orelse continue;
                if (submenu.entry_no == 0) continue;
                input.wUngrabKeyboard();
                select(submenu, 0);
                const is_back = useKeyboard(submenu);
                input.wGrabKeyboard(menu.frame.*.core.*.window, c.True);
                if (!is_back) break null;
            },
            c.XK_Left, c.XK_KP_Left => {
                const parent: *Menu = menu.parent orelse continue;
                if (parent.selected_entry < 0) continue;
                select(menu, -1);
                moveWithParents(menu, old_x, old_y);
                return true;
            },
            else => if (entryForKey(menu, &event)) |index| select(menu, index),
        }
    } else null;
    input.wUngrabKeyboard();

    const runs = if (chosen) |entry| canRun(entry) else false;
    if (runs) {
        blink(menu);
        select(menu, -1);
    }
    if (!menu.flags.buttoned) {
        wMenuUnmap(menu);
        moveWithParents(menu, old_x, old_y);
    }
    if (runs) {
        close(menu);
        chosen.?.callback.?(menu, chosen);
    } else select(menu, -1);
    return false;
}

fn symbolOf(event: *events.Event) c.KeySym {
    const symbol = keyboard_zig.wKeysymOfEvent(event);
    if (preferences.vi_key_menus == 0) return symbol;
    return switch (symbol) {
        c.XK_h => c.XK_Left,
        c.XK_j => c.XK_Down,
        c.XK_k => c.XK_Up,
        c.XK_l => c.XK_Right,
        else => symbol,
    };
}

/// The next entry that begins with the letter.
fn entryForKey(menu: *const Menu, event: *events.Event) ?c_int {
    var buffer: [32]u8 = undefined;
    if (keyboard_zig.wTextOfKey(event, &buffer, buffer.len) < 1) return null;
    const letter = upper(buffer[0]);
    const entries = entriesOf(menu);
    const start: usize = @intCast(menu.selected_entry + 1);
    for (0..entries.len) |i| {
        const index = (start + i) % entries.len;
        if (upper(entries[index].text[0]) == letter) return @intCast(index);
    }
    return null;
}

fn upper(char: u8) c_int {
    return c.toupper(@as(c_char, @bitCast(char)));
}

/// Moves the menus so that the entry is on the screen.
fn selectVisibly(menu: *Menu, index: c_int) void {
    select(menu, index);
    const area: Area = .current(screenOf(menu));
    const above = menu.frame.*.top_width + entryTop(menu, menu.selected_entry);
    var x = menu.frame_x;
    var y = menu.frame_y + above;
    if (x < area.left) {
        x = area.left;
    } else if (x + widthOf(menu) >= area.right) x = area.right - widthOf(menu) - 1;
    if (y < area.top) {
        y = area.top;
    } else if (y + menu.entry_height >= area.bottom) y = area.bottom - menu.entry_height - 1;
    moveWithParents(menu, x, y - above);
}

// The pointer

const Hit = struct {
    menu: *Menu,
    /// In the entries of the menu.
    y: c_int,
};

/// Null if the pointer is not in a menu.
fn underPointer(screen: *screens.Screen) ?Hit {
    var window: c.Window = undefined;
    var x: c_int = undefined;
    var y: c_int = undefined;
    _ = input.wQueryPointer(screen, &window, &x, &y, null);
    const menu = menuWith(window) orelse return null;
    cores.wCoreFromScreen(menu.menu, x, y, &x, &y);
    return .{ .menu = menu, .y = y };
}

pub fn wMenuUnderPointer(screen: *screens.Screen) ?*Menu {
    var window: c.Window = undefined;
    _ = input.wQueryPointer(screen, &window, null, null, null);
    return menuWith(window);
}

fn menuWith(window: c.Window) ?*Menu {
    if (window == c.None) return null;
    const descriptor: *objects.Object = objects.wObjectOf(window) orelse return null;
    if (descriptor.parent_type != .menu) return null;
    return @ptrCast(@alignCast(descriptor.parent));
}

/// It can be behind the last one, or -1.
fn entryAt(menu: *const Menu, y: c_int) c_int {
    return if (y < 0) -1 else @divTrunc(y, menu.entry_height);
}

/// Selects the entry under the pointer after some time.
const LateSelection = struct {
    timer: timers.Timer = 0,
    menu: *Menu,
    /// The menu has just opened under the pointer. Nothing is selected until the time is over,
    /// or the click that opened the menu would choose an entry.
    is_new: bool = false,

    fn start(late: *LateSelection, delay: c_int) void {
        timers.stop(&late.timer);
        late.timer = timers.start(delay, late, ends);
    }

    fn ends(late: *LateSelection) void {
        late.timer = 0;
        if (underPointer(late.menu.menu.*.screen_ptr)) |hit| {
            if (hit.menu == late.menu or late.is_new) select(hit.menu, entryAt(hit.menu, hit.y));
        }
        late.is_new = false;
    }
};

/// A button was pressed in the menu, or the menu has opened below a pressed button.
fn pressed(descriptor: [*c]objects.Object, event: [*c]events.Event) callconv(.c) void {
    loops.enter();
    defer loops.leave();
    const first: *Menu = @ptrCast(@alignCast(descriptor.*.parent));
    const old_x = outermost(first).frame_x;
    const old_y = outermost(first).frame_y;
    const wraps = preferences.wrap_menus != 0;

    var late: LateSelection = .{ .menu = first };
    defer timers.stop(&late.timer);
    if (wraps and event.*.window == first.frame.*.core.*.window) {
        late.is_new = true;
        late.start(preferences.dblclick_time);
    }
    stacking.wRaiseFrame(first.frame.*.core);
    const closes = event.*.send_event != 0 or first.flags.brother;

    const hit = underPointer(screenOf(first));
    var menu: ?*Menu = if (hit) |found| found.menu else first;
    switch (press(first, hit, event, &late, closes)) {
        .follow => {},
        .done => return,
    }
    const is_inside = follow(&menu, event, &late) orelse (hit != null);
    if (menu) |last| timers.stop(&last.timer);
    timers.stop(&late.timer);
    if (menu) |last| release(last);

    if (closes or !is_inside) close(first);
    closeCopies(first);
    if (!wraps) wMenuMove(outermost(first), old_x, old_y, c.True);
    // The entry may have started it again
    if (menu) |last| timers.stop(&last.timer);
}

const Press = enum { follow, done };

fn press(first: *Menu, hit: ?Hit, event: *events.Event, late: *LateSelection, closes: bool) Press {
    const screen = screenOf(first);
    const menu = if (hit) |found| found.menu else first;
    const index = entryAt(menu, if (hit) |found| found.y else -1);
    if (index < 0 or index >= menu.entry_no) return .follow;
    const entry = entriesOf(menu)[@intCast(index)];
    if (event.state & c.ControlMask != 0) {
        if (!closes and entry.flags.editable) renameWorkspace(screen, index - first_workspace);
        timers.stop(&menu.timer);
        return .done;
    }
    if (entry.flags.enabled and entry.cascade >= 0) {
        if (submenuOf(menu, entry)) |submenu| {
            closeUnlessSelected(menu, index, submenu);
            if (!submenu.flags.mapped and !late.is_new) {
                select(menu, index);
            } else if (!submenu.flags.buttoned) select(menu, -1);
        }
    } else if (!late.is_new) {
        select(menu, index);
        // Not if the press was meant for the menu that this opens, or it would never end
        if (menu == @as(?*Menu, screen.switch_menu) and menu == first and event.button == c.Button3) {
            openWindowMenu(@ptrCast(@alignCast(entry.clientdata)), event);
            select(menu, -1);
            return .done;
        }
    }
    if (preferences.wrap_menus == 0 and preferences.scrollable_menus == 0 and menu.timer == 0) dragScroll(menu);
    return .follow;
}

/// It is open from another time.
fn closeUnlessSelected(menu: *const Menu, index: c_int, submenu: *Menu) void {
    if (submenu.flags.mapped and !submenu.flags.buttoned and menu.selected_entry != index) wMenuUnmap(submenu);
}

fn renameWorkspace(screen: *screens.Screen, number: c_int) void {
    var buffer: [128]u8 = undefined;
    _ = c.snprintf(&buffer, buffer.len, tr("Type the name for workspace %i:"), number + 1);
    var name: [*c]u8 = common.copyText(screen.workspaces[@intCast(number)].*.name);
    defer common.free(name);
    if (@as(?*Menu, screen.root_menu)) |menu| wMenuUnmap(menu);
    if (dialogs.wInputDialog(screen, tr("Rename Workspace"), &buffer, &name) != 0) workspaces.wWorkspaceRename(screen, number, name);
}

/// The same press goes on in the menu of the window.
fn openWindowMenu(window: *windows.Window, event: *events.Event) void {
    const screen: *screens.Screen = window.screen_ptr;
    winmenu.OpenWindowMenu2(window, event.x_root, event.y_root, c.False);
    event.send_event = c.True;
    pressed(&screen.window_menu.*.menu.*.descriptor, event);
    input.wUngrabPointer();
}

/// Until the button is released. Null if the pointer did not move, else if it was in a menu at
/// the end.
fn follow(current: *?*Menu, start: *const events.Event, late: *LateSelection) ?bool {
    var is_inside: ?bool = null;
    var old_x = start.x_root;
    var old_y = start.y_root;
    while (true) {
        var event: events.Event = undefined;
        input.wReleasePointerForOneClick();
        events.wWaitForEvent(c.ExposureMask | c.ButtonMotionMask | c.ButtonReleaseMask | c.ButtonPressMask, &event);
        switch (event.type) {
            c.MotionNotify => {
                is_inside = moved(current, late, event.x_root - old_x, event.y_root - old_y);
                old_x = event.x_root;
                old_y = event.y_root;
            },
            c.ButtonRelease => if (event.button == start.button) return is_inside,
            c.Expose => events.wHandleEvent(&event),
            else => {},
        }
    }
}

/// False if the pointer is in no menu.
fn moved(current: *?*Menu, late: *LateSelection, dx: c_int, dy: c_int) bool {
    const screen = late.menu.menu.*.screen_ptr;
    const hit = underPointer(screen) orelse {
        if (!late.is_new) timers.stop(&late.timer);
        // An open submenu stays
        const menu = current.* orelse return false;
        if (hasSubmenuSelected(menu)) return false;
        select(menu, -1);
        current.* = null;
        return false;
    };
    if (current.*) |menu| {
        if (menu != hit.menu and !hasSubmenuSelected(menu)) {
            select(menu, -1);
            if (!late.is_new) timers.stop(&late.timer);
        } else if (!late.is_new) {
            if (menu == hit.menu and goesToSubmenu(menu, dx, dy)) {
                // There may be other entries on the way
                late.menu = menu;
                late.start(c.MENU_SELECT_DELAY);
                return true;
            }
            timers.stop(&late.timer);
        }
        if (menu != hit.menu) timers.stop(&menu.timer);
    }
    const menu = hit.menu;
    if (current.* != menu) dragScroll(menu);
    current.* = menu;
    if (menu.timer == 0) dragScroll(menu);
    if (late.is_new) return true;

    const index = entryAt(menu, hit.y);
    if (index >= 0 and index < menu.entry_no) {
        const entry = entriesOf(menu)[@intCast(index)];
        if (entry.flags.enabled) if (submenuOf(menu, entry)) |submenu| closeUnlessSelected(menu, index, submenu);
    }
    select(menu, index);
    return true;
}

fn hasSubmenuSelected(menu: *const Menu) bool {
    const entry = selectedEntry(menu) orelse return false;
    return entry.cascade >= 0;
}

fn goesToSubmenu(menu: *const Menu, dx: c_int, dy: c_int) bool {
    if (preferences.align_menus == 0 and dy < 0) return false;
    const submenu = selectedSubmenu(menu) orelse return false;
    return if (submenu.frame_x > menu.frame_x) dx > 0 else dx < 0;
}

/// The button was released: runs the selected entry.
fn release(menu: *Menu) void {
    const entry = selectedEntry(menu) orelse return;
    if (canRun(entry)) {
        blink(menu);
        if (!menu.flags.buttoned and !isProgramRoot(menu)) close(menu) else select(menu, -1);
        entry.callback.?(menu, entry);
        // A double click does not run it twice
        var event: events.Event = undefined;
        while (events.wTakeEvent(c.ButtonPress, menu.menu.*.window, &event) != 0) {}
    } else if (entry.cascade < 0) {
        if (entry.callback != null) select(menu, -1);
    } else if (submenuOf(menu, entry)) |submenu| {
        if (submenu.flags.brother) select(menu, -1);
    }
}

// Scrolling, for menus that are partly outside of the screen

const Speed = struct { step: c_int, delay: c_int };

fn scrollSpeed() Speed {
    const speeds = [_]Speed{
        .{ .step = c.MENU_SCROLL_STEPS_UF, .delay = c.MENU_SCROLL_DELAY_UF },
        .{ .step = c.MENU_SCROLL_STEPS_F, .delay = c.MENU_SCROLL_DELAY_F },
        .{ .step = c.MENU_SCROLL_STEPS_M, .delay = c.MENU_SCROLL_DELAY_M },
        .{ .step = c.MENU_SCROLL_STEPS_S, .delay = c.MENU_SCROLL_DELAY_S },
        .{ .step = c.MENU_SCROLL_STEPS_US, .delay = c.MENU_SCROLL_DELAY_US },
    };
    return speeds[@intCast(preferences.menu_scroll_speed)];
}

/// Moves the menus one step if the pointer is at an edge of the screen and there is more of
/// the menu behind it.
fn scrollStep(menu: *Menu) bool {
    const screen: *screens.Screen = menu.menu.*.screen_ptr;
    const step = scrollSpeed().step;
    const left = menu.frame_x;
    const top = menu.frame_y;
    const right = left + widthOf(menu);
    const bottom = top + heightOf(menu);
    const area: Area = .current(screen);
    var x: c_int = undefined;
    var y: c_int = undefined;
    _ = input.wQueryPointer(screen, null, &x, &y, null);

    var dx: c_int = 0;
    var dy: c_int = 0;
    if (x <= area.left + 1 and left < area.left) {
        dx = @min(step, distance(left));
    } else if (x >= area.right - 2 and right > area.right - 1) {
        dx = -@as(c_int, @max(1, @min(step, distance(right - area.right - 1))));
    }
    if (y <= area.top + 1 and top < area.top) {
        dy = @min(step, distance(top));
    } else if (y >= area.bottom - 2 and bottom > area.bottom - 1) {
        dy = -@min(step, distance(bottom - area.bottom - 2));
    }
    if (dx == 0 and dy == 0) return false;
    const all = outermost(menu);
    wMenuMove(all, all.frame_x + dx, all.frame_y + dy, c.True);
    return true;
}

fn distance(value: c_int) c_int {
    return @intCast(@abs(value));
}

/// While a button is pressed. The entry under the pointer is selected as the menu moves.
fn dragScroll(menu: *Menu) void {
    // The pointer can come back while the menu still scrolls
    timers.stop(&menu.timer);
    const scrolls = scrollStep(menu);
    var goes_on = scrolls;
    if (underPointer(menu.menu.*.screen_ptr)) |hit| {
        const index = entryAt(menu, hit.y);
        select(menu, index);
        if (index < 0) goes_on = false;
    } else if (scrolls) {
        if (menu.selected_entry >= 0 and !hasSubmenuSelected(menu)) select(menu, -1);
    }
    if (goes_on) menu.timer = timers.start(scrollSpeed().delay, menu, dragScroll);
}

/// While no button is pressed.
fn scroll(menu: *Menu) void {
    menu.timer = if (scrollStep(menu)) timers.start(scrollSpeed().delay, menu, scroll) else 0;
}

/// Where a menu goes back to some time after it was scrolled.
pub const JumpBack = struct {
    timer: timers.Timer = 0,
    menu: *Menu,
    x: c_int,
    y: c_int,

    fn of(menu: *const Menu) ?*JumpBack {
        return @ptrCast(@alignCast(menu.jump_back));
    }

    fn finish(jump: *JumpBack) void {
        jump.menu.jump_back = null;
        jump.menu.menu.*.screen_ptr.*.flags.jump_back_pending = false;
        gpa.destroy(jump);
    }

    fn ends(jump: *JumpBack) void {
        wMenuMove(jump.menu, jump.x, jump.y, c.True);
        jump.finish();
    }
};

/// The pointer is in an open menu and at an edge of the screen. Returns when that is over.
pub fn wMenuScroll(first: *Menu) void {
    loops.enter();
    defer loops.leave();
    const all = outermost(first);
    const old_x = all.frame_x;
    const old_y = all.frame_y;
    if (JumpBack.of(all)) |jump| timers.stop(&jump.timer);
    const wraps = preferences.wrap_menus != 0;
    if (wraps) raise(first, false) else raise(all, true);

    var menu = first;
    if (menu.timer == 0) scroll(menu);
    const jumps_back = scrollUntilLeft(&menu, all, !wraps or all.flags.app_menu);
    timers.stop(&menu.timer);
    if (!jumps_back) return;

    const jump = JumpBack.of(all) orelse new: {
        const new = gpa.create(JumpBack) catch common.oom();
        new.* = .{ .menu = all, .x = old_x, .y = old_y };
        all.jump_back = new;
        screenOf(first).flags.jump_back_pending = true;
        break :new new;
    };
    // A dialog of the menu can also have scrolled it
    timers.stop(&jump.timer);
    jump.timer = timers.start(c.MENU_JUMP_BACK_DELAY, jump, JumpBack.ends);
}

/// Returns if the menus have to jump back, which they do not if the user drags them.
fn scrollUntilLeft(current: **Menu, all: *Menu, jumps_back: bool) bool {
    const screen = screenOf(all);
    while (true) {
        var event: events.Event = undefined;
        events.wNextEvent(&event);
        switch (event.type) {
            c.EnterNotify, c.MotionNotify => {
                if (event.type == c.EnterNotify) events.wHandleEvent(&event);
                const x = event.x_root;
                const y = event.y_root;
                const is_near = isNearEdge(current.*, x, y);
                const under = wMenuUnderPointer(screen);
                if (under) |menu| {
                    if (outermost(menu) != all) return jumps_back;
                } else if (!is_near) return jumps_back;

                const area: Area = .at(screen, x, y);
                const at_edge = x <= area.left + 1 or x >= area.right - 2 or y <= area.top + 1 or y >= area.bottom - 2;
                if (!at_edge and !jumps_back) return false;
                if (under != current.* or !at_edge) timers.stop(&current.*.timer);
                if (under) |menu| current.* = menu;
                if (current.*.timer == 0) scroll(current.*);
            },
            c.ButtonPress => {
                const on_title = event.x_root >= all.frame_x and event.x_root <= all.frame_x + widthOf(all) and
                    event.y_root >= all.frame_y and event.y_root <= all.frame_y + all.frame.*.top_width;
                events.wHandleEvent(&event);
                const menu = wMenuUnderPointer(screen) orelse return jumps_back;
                if (menu == all) {
                    if (on_title) return false;
                } else if (menu.flags.buttoned) return jumps_back;
            },
            else => |kind| {
                events.wHandleEvent(&event);
                if (kind == c.KeyPress) return jumps_back;
            },
        }
    }
}

/// Close enough to an edge of the screen that has the menu.
fn isNearEdge(menu: *const Menu, x: c_int, y: c_int) bool {
    const area: Area = .at(screenOf(menu), x, y);
    if (x >= menu.frame_x and x <= menu.frame_x + widthOf(menu) and
        (y < area.top + scroll_border or y >= area.bottom - scroll_border)) return true;
    return y >= menu.frame_y and y <= menu.frame_y + heightOf(menu) and
        (x < area.left + scroll_border or x >= area.right - scroll_border);
}

// The title

fn hasModifier(event: *const events.Event) bool {
    return event.state & @as(c_uint, @intCast(preferences.modifier_mask)) != 0;
}

fn titleDoubleClicked(_: [*c]cores.Core, data: ?*anyopaque, event: [*c]events.Event) callconv(.c) void {
    const menu: *Menu = @ptrCast(@alignCast(data));
    if (hasModifier(event)) {
        setLowered(menu, !menu.flags.lowered);
    } else if (menu.flags.shaded) unshade(menu) else shade(menu);
}

/// Moves the menu. That tears it off, but not the root menu of a program.
fn titlePressed(_: [*c]cores.Core, data: ?*anyopaque, event: [*c]events.Event) callconv(.c) void {
    const menu: *Menu = @ptrCast(@alignCast(data));
    if (menu.flags.brother) return;
    if (event.*.button != c.Button1 and event.*.button != c.Button2) return;
    loops.enter();
    defer loops.leave();

    const restack = if (hasModifier(event)) &stacking.wLowerFrame else &stacking.wRaiseFrame;
    restack(menu.frame.*.core);
    var next = selectedSubmenu(menu);
    while (next) |submenu| : (next = selectedSubmenu(submenu)) {
        if (!submenu.flags.mapped) break;
        restack(submenu.frame.*.core);
    }
    if (!menu.flags.buttoned and !isProgramRoot(menu)) {
        markTornOff(menu);
        if (@as(?*Menu, menu.parent)) |parent| {
            select(parent, -1);
            replaceSubmenu(parent, menu, menu.brother);
        }
    }
    drag(menu, event);
}

fn drag(menu: *Menu, start: *const events.Event) void {
    var is_moving = false;
    var x = start.x_root;
    var y = start.y_root;
    var left = menu.frame_x;
    var top = menu.frame_y;
    while (true) {
        var event: events.Event = undefined;
        events.wWaitForEvent(c.ButtonMotionMask | c.ButtonReleaseMask | c.ButtonPressMask | c.ExposureMask, &event);
        switch (event.type) {
            c.MotionNotify => if (is_moving) {
                left += event.x_root - x;
                top += event.y_root - y;
                x = event.x_root;
                y = event.y_root;
                wMenuMove(menu, left, top, c.True);
            } else if (distance(event.x_root - x) > c.MOVE_THRESHOLD or distance(event.y_root - y) > c.MOVE_THRESHOLD) {
                is_moving = true;
                _ = input.wGrabPointer(menu.frame.*.titlebar.*.window, c.False, input.drag_events, cursors.shapes.move);
            },
            c.ButtonPress => {},
            c.ButtonRelease => if (event.button == start.button) {
                input.wUngrabPointer();
                return;
            },
            else => events.wHandleEvent(&event),
        }
    }
}

fn markTornOff(menu: *Menu) void {
    menu.flags.buttoned = true;
    framewin.wFrameWindowShowButton(menu.frame, framewin.features.right_button);
}

fn replaceSubmenu(parent: *Menu, old: *Menu, new: *Menu) void {
    const place = std.mem.findScalar(?*Menu, submenusOf(parent), old) orelse return;
    submenusOf(parent)[place] = new;
}

/// The menu goes back to its parent.
fn closeClicked(_: [*c]cores.Core, data: ?*anyopaque, _: [*c]events.Event) callconv(.c) void {
    const menu: *Menu = @ptrCast(@alignCast(data));
    if (@as(?*Menu, menu.parent)) |parent| replaceSubmenu(parent, menu.brother, menu);
    wMenuUnmap(menu);
}

// Menus that were torn off are there again at the next start. The session has, with the titles
// of all menus on the way:
//
//     "Menus": {"\\Applications\\Editors": ["100,200", "lowered"]}

pub fn wMenuSaveState(screen: *screens.Screen) void {
    const menus = plist.newDictionary();
    defer menus.release();
    saveIfTornOff(menus, screen.switch_menu, "SwitchMenu");
    if (@as(?*Menu, screen.root_menu)) |menu| saveWithSubmenus(menus, screen, menu);
    saveIfTornOff(menus, screen.workspace_menu, "WorkspaceMenu");
    if (menus.value.dictionary.count() > 0) plist.sessionOf(screen).?.set("Menus", menus);
}

fn saveIfTornOff(menus: *PropList, maybe: ?*Menu, name: []const u8) void {
    const menu = maybe orelse return;
    if (menu.flags.buttoned) save(menus, menu, name);
}

fn save(menus: *PropList, menu: *const Menu, name: []const u8) void {
    const info = plist.newArray();
    var buffer: [32]u8 = undefined;
    info.add(.createString(std.fmt.bufPrint(&buffer, "{d},{d}", .{ menu.frame_x, menu.frame_y }) catch unreachable));
    if (menu.flags.lowered) info.add(.createString("lowered"));
    plist.put(menus, name, info);
}

fn saveWithSubmenus(menus: *PropList, screen: *screens.Screen, either: *Menu) void {
    const menu = originalOf(either);
    if (menu.flags.buttoned and menu != @as(?*Menu, screen.switch_menu)) {
        var path: std.ArrayList(u8) = .empty;
        defer path.deinit(gpa);
        if (!writePath(&path, menu) or path.items.len > longest_path) return;
        save(menus, menu, path.items);
    }
    for (submenusOf(menu)) |submenu| saveWithSubmenus(menus, screen, submenu orelse continue);
}

/// False if one of the menus has no title.
fn writePath(path: *std.ArrayList(u8), menu: *const Menu) bool {
    if (!menu.flags.titled or menu.frame.*.title[0] == 0) return false;
    if (@as(?*Menu, menu.parent)) |parent| if (!writePath(path, parent)) return false;
    path.append(gpa, '\\') catch common.oom();
    path.appendSlice(gpa, titleOf(menu)) catch common.oom();
    return true;
}

fn titleOf(menu: *const Menu) []const u8 {
    return std.mem.span(@as([*:0]const u8, menu.frame.*.title));
}

pub fn wMenuRestoreState(screen: *screens.Screen) void {
    const menus = (plist.sessionOf(screen) orelse return).get("Menus") orelse return;
    if (menus.get("SwitchMenu")) |info| if (Place.parse(info)) |place| {
        switchmenu.OpenSwitchMenu(screen, place.x, place.y, c.False);
        if (@as(?*Menu, screen.switch_menu)) |menu| place.restore(menu, widthOf(menu), heightOf(menu));
    };
    if (screen.root_menu == null) {
        rootmenu.OpenRootMenu(screen, screen.scr_width * 2, 0, c.False);
        wMenuUnmap(screen.root_menu);
    }
    restoreWithSubmenus(menus, screen.root_menu, "");
}

fn restoreWithSubmenus(menus: *const PropList, menu: *Menu, parents: []const u8) void {
    const path = std.fmt.allocPrintSentinel(gpa, "{s}\\{s}", .{ parents, titleOf(menu) }, 0) catch common.oom();
    defer gpa.free(path);
    if (path.len > longest_path + 1) return;
    if (menus.get(path)) |info| if (Place.parse(info)) |place| if (!menu.flags.mapped) {
        const width = widthOf(menu);
        const height = heightOf(menu);
        wMenuMapAt(menu, place.x, place.y, c.False);
        if (@as(?*Menu, menu.parent)) |parent| replaceSubmenu(parent, menu, menu.brother);
        place.restore(menu, width, height);
    };
    for (submenusOf(menu)) |submenu| restoreWithSubmenus(menus, submenu orelse continue, path);
}

const Place = struct {
    x: c_int,
    y: c_int,
    lowered: bool,

    /// Null after a warning if it is wrong.
    fn parse(info: *const PropList) ?Place {
        var place: Place = .{ .x = undefined, .y = undefined, .lowered = false };
        if (info.textAt(1)) |flag| place.lowered = std.mem.eql(u8, flag, "lowered");
        const wrong = if (info.text() orelse info.textAt(0)) |text| wrong: {
            if (c.sscanf(text.ptr, "%i,%i", &place.x, &place.y) == 2) return place;
            break :wrong @as([*:0]const u8, "Position");
        } else "(position, flags...)";
        common.warning(@src(), tr("bad value in menus state info: %s"), .{wrong});
        return null;
    }

    /// The screen may be smaller now.
    fn restore(place: Place, menu: *Menu, width: c_int, height: c_int) void {
        const area: Area = .current(screenOf(menu));
        if (place.lowered) setLowered(menu, true);
        var x = place.x;
        var y = place.y;
        if (x < area.left - width) x = area.left;
        if (x > area.right) x = area.right - width;
        if (y < area.top) y = area.top;
        if (y > area.bottom) y = area.bottom - height;
        wMenuMove(menu, x, y, c.True);
        markTornOff(menu);
    }
};
