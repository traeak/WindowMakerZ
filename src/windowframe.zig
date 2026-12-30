//! The frame around the window of a program: which parts it has, and what they show.

const common = @import("common.zig");
const framepaint = @import("framepaint.zig");
const framewin = @import("framewin.zig");
const geometry = @import("geometry.zig");
const global = @import("global.zig");
const gnustep = @import("gnustep.zig");
const iconpaint = @import("iconpaint.zig");
const icons = @import("icon.zig");
const notifications = @import("notifications.zig");
const pictures = @import("pictures.zig");
const pixmaps = @import("pixmap.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const c = common.c;
const hasAttribute = common.hasAttribute;
const has_language = @import("framepaint.zig").has_language;
const windowclicks = @import("windowclicks.zig");
const windowplace = @import("windowplace.zig");
const windows = @import("window.zig");
const x11_client = @import("x11/client.zig");

const Window = windows.Window;
const Frame = framewin.Frame;

/// `like` is what is known about the window of the program, or null for our own ones.
pub fn create(window: *Window, level: c_int, place: geometry.Rect, parts: c_int, like: ?*const x11_client.Info) *Frame {
    const screen: *screens.Screen = window.screen_ptr;
    var flags = parts;
    if (has_language and preferences.modelock != 0) flags |= framewin.features.language_button;
    const frame: *Frame = framewin.wFrameWindowCreate(
        screen,
        level,
        place.pos.x,
        place.pos.y,
        @bitCast(place.size.width),
        @bitCast(place.size.height),
        &preferences.window_title_clearance,
        &preferences.window_title_min_height,
        &preferences.window_title_max_height,
        flags,
        &screen.window_title_texture,
        &screen.resizebar_texture[0],
        &screen.window_title_color,
        &screen.title_font,
        like,
    );
    window.frame = frame;
    frame.flags.is_client_window_frame = true;
    frame.flags.justification = @truncate(@as(c_uint, @bitCast(@as(c_int, preferences.title_justification))));
    return frame;
}

/// Only now, because the buttons look different after that.
pub fn listen(window: *Window) void {
    const frame: *Frame = window.frame.?;
    frame.child = window;
    if (has_language and preferences.modelock != 0) frame.on_click_language = windowclicks.languageClicked;
    frame.on_click_right = windowclicks.closeClicked;
    frame.on_mousedown_titlebar = windowclicks.titlePressed;
    frame.on_dblclick_titlebar = windowclicks.titleDoubleClicked;
    frame.on_mousedown_resizebar = windowclicks.resizebarPressed;
}

/// Only for windows of programs.
pub fn listenToButtons(window: *Window) void {
    const frame: *Frame = window.frame.?;
    frame.on_click_left = windowclicks.miniaturizeClicked;
    frame.on_dblclick_right = windowclicks.closeDoubleClicked;
}

/// Those that a new window does not have.
pub fn hideButtons(window: *Window) void {
    var buttons: c_int = 0;
    if (hasAttribute(window, "no_close_button")) buttons |= framewin.features.right_button;
    if (hasAttribute(window, "no_miniaturize_button")) buttons |= framewin.features.left_button;
    if (has_language and (hasAttribute(window, "no_language_button") or hasAttribute(window, "no_focusable"))) buttons |= framewin.features.language_button;
    if (buttons != 0) framewin.wFrameWindowHideButton(window.frame.?, buttons);
}

/// Clicks beside the parts of the frame.
pub fn listenToCore(window: *Window) void {
    const object = &window.frame.?.core.descriptor;
    object.handle_mousedown = windowclicks.pressed;
    object.parent = window;
    object.parent_type = .window;
}

/// After a change of the settings.
pub fn settingsChanged(window: *Window, changes: notifications.Appearance) void {
    const frame: *Frame = window.frame orelse return;
    if (frame.titlebar == null and frame.resizebar == null) return;

    if (changes.font) {
        wWindowConfigureBorders(window);
        if (window.flags.shaded) {
            framewin.wFrameWindowResize(frame, frame.core.width, frame.top_width - 1);
            window.client.y = window.frame_y -% @as(c_int, @bitCast(window.client.height)) +% frame.top_width;
            x11_client.wWindowSynthConfigureNotify(window);
        }
    }
    if (changes.textures) frame.flags.need_texture_remake = true;
    if (changes.textures or changes.colors) framepaint.wFrameWindowPaint(frame);
}

pub fn wWindowUpdateName(window: *Window, title: ?[*:0]const u8) void {
    const frame = window.frame orelse return;
    // The program may have removed it
    if (framewin.wFrameWindowChangeTitle(frame, title orelse c.DEF_WINDOW_TITLE) != 0) {
        notifications.changed_name.tell(window);
    }
    // A miniwindow shows it if there is no other name for the icon
    if (window.icon != null) {
        icons.wIconChangeTitle(window.icon, window);
        iconpaint.wIconPaint(window.icon);
    }
}

// The buttons

pub fn wWindowUpdateButtonImages(window: *Window) void {
    if (!common.hasTitlebar(window)) return;
    const screen: *screens.Screen = window.screen_ptr;
    const frame: *Frame = window.frame.?;
    const own: ?*const gnustep.Attributes = window.wm_gnustep_attr;

    if (!hasAttribute(window, "no_miniaturize_button")) {
        const image: ?*pixmaps.Pixmap = if (own) |known|
            ownImage(screen, frame.lbutton_image, known, gnustep.given.miniaturize_pixmap, known.miniaturize_pixmap, gnustep.given.miniaturize_mask, known.miniaturize_mask)
        else
            null;
        setImage(&frame.lbutton_image, image orelse screen.b_pixmaps[pictures.buttons.iconify]);
    }
    if (!hasAttribute(window, "no_close_button")) {
        const image: ?*pixmaps.Pixmap = if (own) |known|
            ownImage(screen, frame.rbutton_image, known, gnustep.given.close_pixmap, known.close_pixmap, gnustep.given.close_mask, known.close_mask)
        else
            null;
        setImage(&frame.rbutton_image, image orelse screen.b_pixmaps[
            if (hasAttribute(window, "kill_close"))
                pictures.buttons.kill
            else if (window.client_flags.broken_close)
                pictures.buttons.broken_close
            else
                pictures.buttons.close
        ]);
    }
    framepaint.wFrameWindowPaint(frame);
}

/// From the program. Null if it has none for this button. If it is still the same, nothing
/// is read again.
fn ownImage(
    screen: *screens.Screen,
    old: ?*pixmaps.Pixmap,
    attributes: *const gnustep.Attributes,
    image_flag: c_int,
    image: c.Pixmap,
    mask_flag: c_int,
    wanted_mask: c.Pixmap,
) ?*pixmaps.Pixmap {
    if (attributes.flags & @as(c_uint, @intCast(image_flag)) == 0) return null;
    const mask = if (attributes.flags & @as(c_uint, @intCast(mask_flag)) != 0) wanted_mask else c.None;
    if (old) |known| if (image != c.None and known.client_image == image and known.client_mask == mask) return known;
    return pixmaps.wPixmapCreateFromClient(screen, image, mask);
}

fn setImage(button: *[*c]pixmaps.Pixmap, image: ?*pixmaps.Pixmap) void {
    if (button.* == image) return;
    if (button.* != null and !button.*.*.shared) pixmaps.wPixmapDestroy(button.*);
    button.* = image;
}

/// After a change of what the window has.
pub fn wWindowConfigureBorders(window: *Window) void {
    const frame: *Frame = window.frame orelse return;
    var parts: c_int = framewin.features.left_button | framewin.features.right_button;
    if (has_language and preferences.modelock != 0) parts |= framewin.features.language_button;
    if (common.hasTitlebar(window)) parts |= framewin.features.titlebar;
    if (common.hasResizebar(window) and common.isResizable(window)) parts |= framewin.features.resizebar;
    if (common.hasBorder(window)) parts |= framewin.features.border;
    if (window.flags.shaded) parts |= framewin.features.is_shaded;
    if (window.flags.selected) parts |= framewin.features.selected;

    const old_height = frame.top_width;
    framewin.wFrameWindowUpdateBorders(frame, parts);
    if (frame.top_width != old_height) {
        // The program stays where it is
        const y = window.frame_y +% old_height -% frame.top_width;
        x11_client.wClientMove(window, 0, frame.top_width);
        windowplace.wWindowConfigure(window, window.frame_x, y, @bitCast(window.client.width), @bitCast(window.client.height));
    }

    const appear = buttonsWhere(window, true);
    if (appear != 0) {
        wWindowUpdateButtonImages(window);
        framewin.wFrameWindowShowButton(frame, appear);
    }
    const disappear = buttonsWhere(window, false);
    if (disappear != 0) framewin.wFrameWindowHideButton(frame, disappear);

    if (window.flags.shaped and global.xext.shape.supported != 0) x11_client.wWindowSetShape(window);
}

/// Those that should appear, or those that should disappear.
fn buttonsWhere(window: *const Window, appear: bool) c_int {
    const flags = &window.frame.?.flags;
    var buttons: c_int = 0;
    if (hasAttribute(window, "no_miniaturize_button") != appear and flags.hide_left_button == appear) buttons |= framewin.features.left_button;
    if (has_language) if (hasAttribute(window, "no_language_button") != appear and flags.hide_language_button == appear) {
        buttons |= framewin.features.language_button;
    };
    if (hasAttribute(window, "no_close_button") != appear and flags.hide_right_button == appear) buttons |= framewin.features.right_button;
    return buttons;
}
