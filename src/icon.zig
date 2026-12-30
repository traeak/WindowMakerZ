//! The icons of windows and applications, also those in the dock: where their image
//! comes from, and what the mouse does on a miniwindow. What they look like is in
//! iconpaint.zig.

const std = @import("std");
const common = @import("common.zig");
const input = @import("x11/input.zig");
const notifications = @import("notifications.zig");
const present = @import("x11/present.zig");
const properties = @import("x11/properties.zig");
const stacking_zig = @import("stacking.zig");
const paths = @import("base").paths;
const timers = @import("timers.zig");
const windowhints = @import("windowhints.zig");
const windowicon = @import("windowicon.zig");
const winmenu = @import("winmenu.zig");
const x11_client = @import("x11/client.zig");
const clicks = @import("clicks.zig");
const focus = @import("focus.zig");
const miniaturize = @import("miniaturize.zig");
const arrange = @import("arrange.zig");
const cores = @import("x11/window.zig");
const cursors = @import("x11/cursors.zig");
const events = @import("x11/events.zig");
const global = @import("global.zig");
const iconpaint = @import("iconpaint.zig");
const imagefile = @import("imagefile.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const wdefaults = @import("wdefaults.zig");
const windowlevels = @import("windowlevels.zig");
const applications = @import("application.zig");
const screens = @import("screen.zig");
const windows = @import("window.zig");
const c = common.c;
const gpa = common.gpa;

/// The window of an icon, for programs and for miniaturized windows.
pub const Icon = struct {
    core: *cores.Core,
    /// Null for a docked program that does not run.
    owner: ?*windows.Window = null,
    /// What the client calls it.
    icon_name: ?[*:0]u8 = null,
    /// What the client shows in it.
    icon_win: c.Window = c.None,
    /// Where the picture is from.
    file: ?[*:0]u8 = null,
    file_image: ?*c.RImage = null,
    tile_type: u8 = 0,
    show_title: bool = false,
    selected: bool = false,
    /// Of the dashes around a selected one.
    step: u8 = 0,
    shadowed: bool = false,
    mapped: bool = false,
    highlighted: bool = false,
    /// What the window contained.
    mini_preview: ?*c.RImage = null,
    /// Moves the dashes of a selected one.
    blink_timer: timers.Timer = 0,
};

/// What is behind the picture of an icon.
pub const tiles = struct {
    pub const normal: c_int = 0;
    pub const clip: c_int = 1;
    pub const drawer: c_int = 2;
};

pub const preview_border: c_int = 1;

const Image = c.RImage;
const Window = windows.Window;

/// Between the image and the edge.
const image_border = 3;

pub fn icon_create_for_wwindow(window: *Window) *Icon {
    const icon = create(window.screen_ptr, window.icon_x, window.icon_y);
    icon.owner = window;
    if (window.wm_hints != null and window.wm_hints.*.flags & c.IconWindowHint != 0) {
        // The icon of the application may already have that window
        const application: ?*applications.Application = if (window.client_win == window.main_window) objects.wApplicationOf(window.client_win) else null;
        if (application == null or application.?.app_icon == null) icon.icon_win = window.wm_hints.*.icon_window;
    }
    icon.show_title = !@hasDecl(c, "NO_MINIWINDOW_TITLES");
    wIconChangeTitle(icon, window);
    icon.tile_type = tiles.normal;
    set_icon_image_from_database(icon, window.wm_instance, window.wm_class, null);
    finish(icon);
    return icon;
}

pub fn icon_create_for_dock(
    screen: *screens.Screen,
    command: [*c]const u8,
    instance: [*c]const u8,
    class: [*c]const u8,
    tile: c_int,
) *Icon {
    const icon = create(screen, 0, 0);
    icon.tile_type = @intCast(tile);
    set_icon_image_from_database(icon, instance, class, command);
    finish(icon);
    return icon;
}

fn create(screen: *screens.Screen, x: c_int, y: c_int) *Icon {
    const size = preferences.icon_size;
    const core: *cores.Core = cores.wCoreCreateTopLevel(screen, x, y, size, size, 0, null);
    const icon = gpa.create(Icon) catch common.oom();
    icon.* = .{ .core = core };

    // The icon of an application changes these
    core.descriptor.handle_mousedown = pressed;
    core.descriptor.handle_expose = exposed;
    core.descriptor.parent_type = .miniwindow;
    core.descriptor.parent = icon;

    const stacking = gpa.create(cores.Stacking) catch common.oom();
    stacking.* = .{ .window_level = windowlevels.icons };
    core.stacking = stacking;
    return icon;
}

fn finish(icon: *Icon) void {
    wIconUpdate(icon);
    notifications.observe(&notifications.icon_appearance, icon, settingsChanged);
}

fn settingsChanged(icon: *Icon, _: void) void {
    iconpaint.wIconPaint(icon);
}

pub fn wIconDestroy(icon: *Icon) void {
    notifications.icon_appearance.remove(icon);
    timers.stop(&icon.blink_timer);
    if (icon.icon_win != c.None) {
        const owner: ?*const Window = icon.owner;
        x11_client.wIconReturnWindow(icon, if (owner) |window| window.icon_x else 0, if (owner) |window| window.icon_y else 0);
    }
    if (icon.icon_name != null) common.free(icon.icon_name);
    if (icon.mini_preview != null) c.RReleaseImage(icon.mini_preview);
    forgetImage(icon);
    cores.wCoreDestroy(icon.core);
    gpa.destroy(icon);
}

/// The name for the icon, or that of the window if there is none.
pub fn wIconChangeTitle(changed: ?*Icon, owner: ?*Window) void {
    const icon = changed orelse return;
    const window = (owner orelse return).client_win;
    if (icon.icon_name != null) common.free(icon.icon_name);

    icon.icon_name = windowhints.iconName(window);
    if (icon.icon_name) |name| if (name[0] == 0) {
        common.free(name);
        icon.icon_name = null;
    };
    if (icon.icon_name == null) icon.icon_name = properties.wGetIconName(window);
    if (icon.icon_name == null) icon.icon_name = windowhints.wNETWMGetWindowName(window);
    if (icon.icon_name == null) icon.icon_name = properties.wGetName(window);
}

/// Makes it smaller if it does not fit. Takes the image and returns the one to use.
pub fn wIconValidateIconSize(original: ?*Image, max_size: c_int) ?*Image {
    const image = original orelse return null;
    // The size can come from the settings
    const limit = max_size +% image_border;
    if (image.width <= limit and image.height <= limit) return image;

    const size = max_size -% image_border;
    var width = size;
    var height = size;
    if (image.width > image.height)
        height = scaled(image.height, size, image.width)
    else
        width = scaled(image.width, size, image.height);
    defer c.RReleaseImage(image);
    return c.RScaleImage(image, @bitCast(width), @bitCast(height));
}

fn scaled(length: c_int, size: c_int, longest: c_int) c_int {
    return @max(1, @divTrunc(length *% size, longest));
}

/// Returns 0 if there is no such image.
pub fn wIconChangeImageFile(icon: *Icon, file: [*c]const u8) c_int {
    if (file == null) return 1;
    const path = imagefile.FindImage(preferences.icon_path, file);
    if (path == null) return 0;
    const image = wdefaults.get_rimage_from_file(icon.core.screen_ptr, path, preferences.icon_size);
    if (image == null) {
        common.free(path);
        return 0;
    }
    set_icon_image_from_image(icon, image);
    icon.file = path;
    iconpaint.wIconPaint(icon);
    return 1;
}

/// Free it.
pub fn get_name_for_instance_class(instance: ?[*:0]const u8, class: ?[*:0]const u8) ?[*:0]u8 {
    if (instance == null or class == null) return common.copyText(instance orelse class orelse return null);
    return (std.fmt.allocPrintSentinel(gpa, "{s}.{s}", .{ instance.?, class.? }, 0) catch common.oom()).ptr;
}

/// The directory for the icons that programs supply, with a slash at the end. It
/// is created if there is none. Null if that is not possible.
fn cachePath() ?[:0]u8 {
    const path = std.fmt.allocPrintSentinel(gpa, "{s}/CachedPixmaps/", .{paths.userState()}, 0) catch common.oom();
    if (exists(path) or paths.createDirectoryOf(path)) return path;
    gpa.free(path);
    return null;
}

fn exists(path: [:0]const u8) bool {
    return std.c.access(path, std.c.F_OK) == 0;
}

/// Saves the icon that the program supplies, if that did not happen before.
/// Returns the name of the file, without the directory, or null if there is no
/// such icon or if it fails. Free it.
pub fn wIconStore(icon: *Icon) ?[*:0]u8 {
    const window: *Window = icon.owner orelse return null;
    const directory = cachePath() orelse return null;
    defer gpa.free(directory);
    const program = get_name_for_instance_class(window.wm_instance, window.wm_class) orelse return null;
    defer common.free(program);

    const name = std.fmt.allocPrintSentinel(gpa, "{s}.xpm", .{program}, 0) catch common.oom();
    // The program chooses the name. It must not lead to another directory
    std.mem.replaceScalar(u8, name, '/', '_');
    const path = std.mem.concatWithSentinel(gpa, u8, &.{ directory, name }, 0) catch common.oom();
    defer gpa.free(path);
    if (exists(path) or save(icon, window, path)) return name.ptr;
    gpa.free(name);
    return null;
}

fn save(icon: *Icon, window: *Window, path: [:0]const u8) bool {
    const image: *Image = (if (window.net_icon_image != null)
        c.RRetainImage(window.net_icon_image)
    else
        imageFromHints(icon, window)) orelse return false;
    defer c.RReleaseImage(image);
    return c.RSaveImage(image, path, "XPM") != 0;
}

/// Only if it is one of those that wIconStore() saved.
pub fn remove_cache_icon(file: ?[*:0]const u8) void {
    const path = file orelse return;
    const directory = cachePath() orelse return;
    defer gpa.free(directory);
    if (std.mem.startsWith(u8, std.mem.span(path), directory)) _ = std.c.unlink(path);
}

pub fn wIconSetHighlited(icon: *Icon, flag: c.Bool) void {
    const highlighted = flag != 0;
    if (icon.highlighted == highlighted) return;
    icon.highlighted = highlighted;
    iconpaint.wIconPaint(icon);
}

/// Selects it, or not any more if it was.
pub fn wIconSelect(icon: *Icon) void {
    icon.selected = !icon.selected;
    if (icon.selected) {
        icon.step = 0;
        if (preferences.dont_blink == 0) blinkLater(icon);
    } else timers.stop(&icon.blink_timer);
    iconpaint.wIconPaint(icon);
}

fn blinkLater(icon: *Icon) void {
    icon.blink_timer = timers.start(c.COLOR_CYCLE_DELAY, icon, blink);
}

fn blink(icon: *Icon) void {
    icon.step = (icon.step -% 1) & 7; // The dashes repeat after 8 pixels
    iconpaint.wIconPaint(icon);
    blinkLater(icon);
}

fn forgetImage(icon: *Icon) void {
    if (icon.file != null) common.free(icon.file);
    icon.file = null;
    if (icon.file_image != null) c.RReleaseImage(icon.file_image);
    icon.file_image = null;
}

/// Takes the image.
pub fn set_icon_image_from_image(changed: ?*Icon, image: ?*Image) void {
    const icon = changed orelse return;
    forgetImage(icon);
    icon.file_image = image;
}

/// What the user wants for this program. Without that the image stays.
pub fn set_icon_image_from_database(icon: *Icon, instance: [*c]const u8, class: [*c]const u8, command: [*c]const u8) void {
    const file = wdefaults.get_icon_filename(instance, class, command, c.False);
    if (file == null) return;
    forgetImage(icon);
    icon.file = file;
    icon.file_image = wdefaults.get_rimage_from_file(icon.core.screen_ptr, file, preferences.icon_size);
}

/// Does not take the image.
pub fn set_icon_minipreview(icon: *Icon, image: *Image) void {
    const size: c_uint = @bitCast(preferences.minipreview_size -% 2 * preview_border);
    const preview = c.RSmoothScaleImage(image, size, size);
    if (preview == null) return;
    if (icon.mini_preview != null) c.RReleaseImage(icon.mini_preview);
    icon.mini_preview = preview;
}

/// After something changed that the image depends on.
pub fn wIconUpdate(icon: *Icon) void {
    const owner: ?*Window = icon.owner;
    if (owner != null and common.hasAttribute(owner.?, "always_user_icon")) {
        useOwnImage(icon);
    } else if (icon.icon_win != c.None) {
        set_icon_image_from_image(icon, windowicon.read(icon.icon_win));
    } else if (owner != null and owner.?.net_icon_image != null) {
        forgetImage(icon);
        icon.file_image = c.RRetainImage(owner.?.net_icon_image);
    } else {
        if (owner != null and owner.?.wm_hints != null and owner.?.wm_hints.*.flags & c.IconPixmapHint != 0) {
            forgetImage(icon);
            icon.file_image = get_rimage_icon_from_wm_hints(icon);
        }
        useOwnImage(icon);
    }

    if (icon.icon_win != c.None) takeWindow(icon);
    iconpaint.wIconPaint(icon);
}

/// The one it has, or the default one.
fn useOwnImage(icon: *Icon) void {
    if (icon.file_image != null) return;
    const screen = icon.core.screen_ptr;
    if (screen.def_icon_rimage == null) screen.def_icon_rimage = wdefaults.get_default_image(screen);
    forgetImage(icon);
    icon.file_image = c.RRetainImage(screen.def_icon_rimage);
}

fn takeWindow(icon: *Icon) void {
    if (x11_client.wIconTakeWindow(icon) == 0)
        return common.warning(@src(), "Drawable invalid, skip reparenting dock app to icon.", .{});
    // The program would get the clicks that move the icon
    if (x11_client.wIconWindowWantsClicks(icon) != 0)
        input.wGrabButton(icon.core.window, c.Button1, @bitCast(preferences.modifier_mask), c.ButtonPressMask, cursors.shapes.arrow);
}

/// The caller has to release it.
pub fn get_rimage_icon_from_wm_hints(hinted: ?*Icon) ?*Image {
    const icon = hinted orelse return null;
    const window: *Window = icon.owner orelse return null;
    const hints: *c.XWMHints = window.wm_hints orelse return null;
    if (hints.icon_pixmap == c.None or x11_client.wWindowExists(hints.icon_pixmap) == 0) {
        hints.flags &= ~@as(c_long, c.IconPixmapHint);
        return null;
    }
    return wIconValidateIconSize(imageFromHints(icon, window), preferences.icon_size);
}

fn imageFromHints(icon: *Icon, window: *Window) ?*Image {
    const hints: *const c.XWMHints = window.wm_hints orelse return null;
    if (hints.flags & c.IconPixmapHint == 0 or hints.icon_pixmap == c.None) return null;
    return present.wGrabAll(icon.core.screen_ptr, hints.icon_pixmap, if (hints.flags & c.IconMaskHint != 0) hints.icon_mask else c.None);
}

fn iconOf(descriptor: [*c]objects.Object) *Icon {
    return @ptrCast(@alignCast(descriptor.*.parent));
}

fn exposed(descriptor: [*c]objects.Object, event: [*c]events.Event) callconv(.c) void {
    if (event.*.count == 0) iconpaint.wIconPaint(iconOf(descriptor));
}

fn pressed(descriptor: [*c]objects.Object, event: [*c]events.Event) callconv(.c) void {
    const icon = iconOf(descriptor);
    const core = icon.core;
    const window: *Window = icon.owner.?;
    const button = event.*.button;

    if (global.program.state == .modal) return;
    // The wheel
    if (button > c.Button3) return;
    if (clicks.IsDoubleClick(core.screen_ptr, event) != 0) return miniaturize.wDeiconifyWindow(window);

    if (button == c.Button1) {
        if (event.*.state & @as(c_uint, @bitCast(preferences.modifier_mask)) != 0) stacking_zig.wLowerFrame(core) else stacking_zig.wRaiseFrame(core);
        if (event.*.state & c.ShiftMask != 0) {
            wIconSelect(icon);
            focus.wSelectWindow(window, @intFromBool(!window.flags.selected));
        }
    } else if (button == c.Button3) {
        winmenu.OpenMiniwindowMenu(window, event.*.x_root, event.*.y_root);
        // The button can stay pressed to choose an entry
        const menu = &window.screen_ptr.*.window_menu.?.menu.descriptor;
        event.*.send_event = c.True;
        return menu.handle_mousedown.?(menu, event);
    }

    const moved = drag(core, window, event);
    if (preferences.auto_arrange_icons != 0) arrange.wArrangeIcons(window.screen_ptr, c.True);
    if (preferences.single_click != 0 and !moved) miniaturize.wDeiconifyWindow(window);
}

/// Until the button is released. Returns whether the pointer moved at all, also if
/// that was not enough to move the icon.
fn drag(core: *cores.Core, window: *Window, press: *const events.Event) bool {
    var x = window.icon_x;
    var y = window.icon_y;
    var moved = false;
    var dragged = false;
    _ = input.wGrabPointer(core.window, c.False, input.drag_events, cursors.shapes.normal);
    while (true) {
        var event: events.Event = undefined;
        events.wWaitForEvent(c.PointerMotionMask | c.ButtonReleaseMask | c.ButtonPressMask |
            c.ButtonMotionMask | c.ExposureMask, &event);
        switch (event.type) {
            c.Expose => events.wHandleEvent(&event),
            c.MotionNotify => {
                moved = true;
                if (!dragged) {
                    if (@abs(press.x - event.x) < c.MOVE_THRESHOLD and @abs(press.y - event.y) < c.MOVE_THRESHOLD) continue;
                    input.wChangeGrabCursor(cursors.shapes.move);
                    dragged = true;
                }
                x = event.x_root - press.x;
                y = event.y_root - press.y;
                cores.wCoreMove(core, x, y);
            },
            c.ButtonRelease => if (event.button == press.button) break,
            else => {},
        }
    }
    if (window.icon_x != x or window.icon_y != y) window.flags.icon_moved = true;
    cores.wCoreMove(core, x, y);
    window.icon_x = x;
    window.icon_y = y;
    input.wUngrabPointer();
    return moved;
}
