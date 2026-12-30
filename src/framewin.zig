//! The frame of a window or a menu: a title bar with buttons, a resize bar and a
//! border. What they look like is in framepaint.zig.

const fonts = @import("fonts.zig");
const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const framepaint = @import("framepaint.zig");
const keyboard = @import("x11/keyboard.zig");
const stacking_zig = @import("stacking.zig");
const clicks = @import("clicks.zig");
const cores = @import("x11/window.zig");
const events = @import("x11/events.zig");
const objects = @import("x11/objects.zig");
const pixmaps = @import("pixmap.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const textures = @import("texture.zig");
const x11_client = @import("x11/client.zig");

/// What is around a window or a menu.
pub const Frame = extern struct {
    screen_ptr: [*c]screens.Screen,
    core: [*c]cores.Core,
    titlebar: [*c]cores.Core,
    /// Miniaturizes the window.
    left_button: [*c]cores.Core,
    /// Only used with -Dmodelock.
    language_button: [*c]cores.Core,
    /// Closes the window.
    right_button: [*c]cores.Core,
    workspace: c_short,
    top_width: c_short,
    title_clearance: [*c]c_int,
    title_min_height: [*c]c_int,
    title_max_height: [*c]c_int,
    bottom_width: c_short,
    resizebar_corner_width: c_short,
    resizebar: [*c]cores.Core,
    lbutton_image: [*c]pixmaps.Pixmap,
    rbutton_image: [*c]pixmaps.Pixmap,
    title_texture: [*c][*c]textures.Texture,
    resizebar_texture: [*c][*c]textures.Texture,
    title_color: [*c]c.RColor,
    font: [*c]?*fonts.Font,
    title: [*c]u8,
    /// Only used with -Dmodelock.
    languagemode: c_int,
    /// Only used with -Dmodelock.
    last_languagemode: c_int,
    /// Two letters. Only used with -Dmodelock.
    language_label: [3]u8,
    /// What uses the frame. The handlers get it.
    child: ?*anyopaque,
    on_click_left: ?*const fn (sender: [*c]cores.Core, data: ?*anyopaque, event: [*c]events.Event) callconv(.c) void,
    /// Only used with -Dmodelock.
    on_click_language: ?*const fn (sender: [*c]cores.Core, data: ?*anyopaque, event: [*c]events.Event) callconv(.c) void,
    on_click_right: ?*const fn (sender: [*c]cores.Core, data: ?*anyopaque, event: [*c]events.Event) callconv(.c) void,
    on_dblclick_right: ?*const fn (sender: [*c]cores.Core, data: ?*anyopaque, event: [*c]events.Event) callconv(.c) void,
    on_mousedown_titlebar: ?*const fn (sender: [*c]cores.Core, data: ?*anyopaque, event: [*c]events.Event) callconv(.c) void,
    on_dblclick_titlebar: ?*const fn (sender: [*c]cores.Core, data: ?*anyopaque, event: [*c]events.Event) callconv(.c) void,
    on_mousedown_resizebar: ?*const fn (sender: [*c]cores.Core, data: ?*anyopaque, event: [*c]events.Event) callconv(.c) void,
    flags: Flags,

    pub const Flags = extern struct {
        /// Focused, not focused, or the owner of the focused window.
        state: u8,
        justification: u8,
        need_texture_remake: bool,
        hide_left_button: bool,
        hide_right_button: bool,
        /// Only used with -Dmodelock.
        hide_language_button: bool,
        /// At least once.
        painted: bool,
        lbutton_dont_fit: bool,
        rbutton_dont_fit: bool,
        /// Only used with -Dmodelock.
        languagebutton_dont_fit: bool,
        is_client_window_frame: bool,
        incomplete_title: bool,
    };
};

/// Parts of a frame, as flags.
pub const features = struct {
    pub const titlebar: c_int = 1 << 0;
    pub const left_button: c_int = 1 << 1;
    pub const right_button: c_int = 1 << 2;
    pub const resizebar: c_int = 1 << 3;
    pub const border: c_int = 1 << 4;
    pub const language_button: c_int = 1 << 6;
    pub const selected: c_int = 1 << 7;
    pub const is_shaded: c_int = 1 << 16;
};

/// There is a texture and a colour of the title bar for each of them.
pub const look = struct {
    pub const focused: c_int = 0;
    pub const unfocused: c_int = 1;
    pub const semi_focused: c_int = 2;
};

const has_language = framepaint.has_language;
const Shown = framepaint.Shown;

const Core = cores.Core;

/// Miniaturizes, changes the keyboard layout (only with -Dmodelock), closes.
const Button = enum {
    left,
    language,
    right,

    const all: []const Button = if (has_language) &.{ .left, .language, .right } else &.{ .left, .right };

    fn flag(comptime button: Button) c_int {
        return switch (button) {
            .left => features.left_button,
            .language => features.language_button,
            .right => features.right_button,
        };
    }

    fn window(comptime button: Button, frame: *Frame) *[*c]Core {
        return &@field(frame, @tagName(button) ++ "_button");
    }

    /// Nobody wants it.
    fn hidden(comptime button: Button, frame: *Frame) *bool {
        return &@field(frame.flags, "hide_" ++ @tagName(button) ++ "_button");
    }

    /// There is no place for it now.
    fn dontFit(comptime button: Button, frame: *Frame) *bool {
        return &@field(frame.flags, switch (button) {
            .left => "lbutton_dont_fit",
            .language => "languagebutton_dont_fit",
            .right => "rbutton_dont_fit",
        });
    }

    fn fits(comptime button: Button, width: c_int, title_height: c_int) bool {
        return width >= title_height * switch (button) {
            .left, .language => @as(c_int, if (isNewStyle()) 4 else 3),
            .right => 2,
        };
    }

    /// The place of a button of this size, if those on its left are there.
    fn place(comptime button: Button, size: c_int, width: c_int) c_int {
        return switch (button) {
            .left => if (isNewStyle()) 0 else 3,
            .language => if (isNewStyle()) size else size + 6,
            .right => if (isNewStyle()) width - size + 1 else width - size - 3,
        };
    }
};

/// The buttons are beside the title bar, not in it.
fn isNewStyle() bool {
    return preferences.new_style == preferences.titlebars.new;
}

/// `like` is the window of a program, which can have other colours than ours, or null.
pub fn wFrameWindowCreate(
    screen: *screens.Screen,
    level: c_int,
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,
    clearance: *c_int,
    title_min: *c_int,
    title_max: *c_int,
    flags: c_int,
    title_texture: [*c][*c]textures.Texture,
    resize_texture: [*c][*c]textures.Texture,
    color: [*c]c.RColor,
    font: *?*fonts.Font,
    like: ?*const x11_client.Info,
) *Frame {
    const frame = gpa.create(Frame) catch common.oom();
    frame.* = std.mem.zeroInit(Frame, .{
        .screen_ptr = screen,
        .title_texture = title_texture,
        .resizebar_texture = resize_texture,
        .title_color = color,
        .title_clearance = clearance,
        .title_min_height = title_min,
        .title_max_height = title_max,
        .font = font,
    });
    if (@hasDecl(c, "KEEP_XKB_LOCK_STATUS")) {
        frame.languagemode = c.XkbGroup1Index;
        frame.last_languagemode = c.XkbGroup2Index;
        keyboard.wLanguageLabel(frame.languagemode, &frame.language_label);
    }

    const border = if (flags & features.border != 0) screen.frame_border_width else 0;
    frame.core = cores.wCoreCreateTopLevel(screen, x, y, width, height, border, like);

    // Programs can ask for any level
    const stacking = gpa.create(cores.Stacking) catch common.oom();
    stacking.* = std.mem.zeroInit(cores.Stacking, .{ .window_level = @as(c_short, @truncate(level)) });
    frame.core.*.stacking = stacking;
    stacking_zig.AddToStackList(frame.core);

    wFrameWindowUpdateBorders(frame, flags);
    return frame;
}

/// Adds and removes the parts, and gives them their size.
pub fn wFrameWindowUpdateBorders(frame: *Frame, flags: c_int) void {
    const screen: *screens.Screen = frame.screen_ptr;
    const width = frame.core.*.width;
    // Without the bars
    const height = if (flags & features.is_shaded != 0) -1 else frame.core.*.height - frame.top_width - frame.bottom_width;

    if (flags & features.titlebar != 0 and titleHeight(frame) > 0) {
        frame.top_width = cast(c_short, titleHeight(frame));
        if (frame.titlebar != null) resizeTitlebar(frame) else addTitlebar(frame, flags);
        frame.flags.need_texture_remake = true;
    } else if (frame.titlebar != null) {
        inline for (Button.all) |button| destroy(button.window(frame));
        destroy(&frame.titlebar);
        frame.top_width = 0;
    }
    checkTitleSize(frame);

    if (flags & features.resizebar != 0) {
        frame.bottom_width = c.RESIZEBAR_HEIGHT;
        if (frame.resizebar == null) {
            frame.resizebar = cores.wCoreCreate(frame.core, 0, height + frame.top_width, width, c.RESIZEBAR_HEIGHT);
            frame.resizebar_corner_width = if (width < c.RESIZEBAR_CORNER_WIDTH * 2 + c.RESIZEBAR_MIN_WIDTH)
                @intCast(@max(0, @divTrunc(width - c.RESIZEBAR_MIN_WIDTH, 2)))
            else
                c.RESIZEBAR_CORNER_WIDTH;
            cores.wCoreMap(frame.resizebar);
            cores.wCoreLower(frame.resizebar);
            frame.flags.need_texture_remake = true;
        } else if (height + frame.top_width + frame.bottom_width != frame.core.*.height) {
            cores.wCoreConfigure(frame.resizebar, 0, height + frame.top_width, width, c.RESIZEBAR_HEIGHT);
        }
    } else {
        frame.bottom_width = 0;
        destroy(&frame.resizebar);
    }

    const whole = height + frame.top_width + frame.bottom_width;
    if (whole != frame.core.*.height and flags & features.is_shaded == 0) wFrameWindowResize(frame, width, whole);

    cores.wCoreSetBorderWidth(frame.core, if (flags & features.border != 0) @bitCast(screen.frame_border_width) else 0);

    receiveClicks(frame, frame.titlebar, titlebarPressed);
    receiveClicks(frame, frame.resizebar, resizebarPressed);
    inline for (Button.all) |button| receiveClicks(frame, button.window(frame).*, buttonPressed);

    checkTitleSize(frame);
    wFrameWindowShowBorder(frame, @intFromBool(flags & features.selected != 0));
    repaint(frame);
}

fn addTitlebar(frame: *Frame, flags: c_int) void {
    const width = frame.core.*.width;
    const height: c_int = frame.top_width;
    const size = buttonSize(height);

    frame.titlebar = cores.wCoreCreate(frame.core, 0, 0, width + 1, height);
    const parent = if (isNewStyle()) frame.core else frame.titlebar;
    inline for (Button.all) |button| {
        if (flags & button.flag() != 0) {
            const window = cores.wCoreCreate(parent, button.place(size, width), @divTrunc(height - size, 2), size, size);
            button.window(frame).* = window;
            button.dontFit(frame).* = !button.fits(width, height);
            // It can be hidden since there was a title bar before
            if (!button.dontFit(frame).* and !button.hidden(frame).*) cores.wCoreMapRaised(window);
        }
    }
    if (isNewStyle()) updateTitlebar(frame);
    cores.wCoreMapRaised(frame.titlebar);
}

fn resizeTitlebar(frame: *Frame) void {
    const size = buttonSize(frame.top_width);
    const y = @divTrunc(frame.top_width - size, 2);
    inline for (Button.all) |button| {
        const window = button.window(frame).*;
        if (window != null) {
            const x = if (button == .language and isNewStyle() and !Shown.of(frame).left)
                0
            else
                button.place(size, frame.core.*.width);
            cores.wCoreConfigure(window, x, y, size, size);
        }
    }
    updateTitlebar(frame);
}

fn destroy(window: *[*c]Core) void {
    if (window.* == null) return;
    cores.wCoreDestroy(window.*);
    window.* = null;
}

const Handler = fn ([*c]objects.Object, [*c]events.Event) callconv(.c) void;

fn receiveClicks(frame: *Frame, window: [*c]Core, comptime handler: Handler) void {
    if (window == null) return;
    const descriptor = &window.*.descriptor;
    descriptor.parent = frame;
    descriptor.parent_type = .frame;
    descriptor.handle_expose = exposed;
    descriptor.handle_mousedown = handler;
}

/// In the color that says whether it is selected or has the focus.
pub fn wFrameWindowShowBorder(frame: *Frame, selected: c.Bool) void {
    const screen: *screens.Screen = frame.screen_ptr;
    cores.wCoreSetBorder(frame.core, if (selected != 0)
        screen.frame_selected_border_color
    else if (frame.flags.state == look.focused)
        screen.frame_focused_border_color
    else
        screen.frame_border_color);
}

pub fn wFrameWindowDestroy(frame: *Frame) void {
    inline for (Button.all) |button| destroy(button.window(frame));
    destroy(&frame.resizebar);
    destroy(&frame.titlebar);
    stacking_zig.RemoveFromStackList(frame.core);
    cores.wCoreDestroy(frame.core);
    if (frame.title != null) common.free(frame.title);

    // Those of the client
    for ([_][*c]pixmaps.Pixmap{ frame.lbutton_image, frame.rbutton_image }) |image| {
        if (image != null and !image.*.shared) pixmaps.wPixmapDestroy(image);
    }
    gpa.destroy(frame);
}

pub fn wFrameWindowChangeState(frame: *Frame, state: c_int) void {
    if (frame.flags.state == state) return;
    frame.flags.state = @intCast(state);
    wFrameWindowShowBorder(frame, c.False);
    framepaint.wFrameWindowPaint(frame);
}

/// After a change of the size. A frame that was never on the screen is painted
/// when it gets there.
fn repaint(frame: *Frame) void {
    if (frame.flags.painted and frame.flags.need_texture_remake) framepaint.wFrameWindowPaint(frame);
}

/// As high as the settings allow. There is no title bar if that is nothing.
fn titleHeight(frame: *const Frame) c_int {
    return heightFor(frame.font.*, frame.title_clearance.*, frame.title_min_height.*, frame.title_max_height.*);
}

/// The title bar of a window that has no frame yet. Zero if there will be none.
pub fn newTitleHeight(screen: *const screens.Screen) c_int {
    return heightFor(screen.title_font, preferences.window_title_clearance, preferences.window_title_min_height, preferences.window_title_max_height);
}

fn heightFor(title_font: ?*fonts.Font, clearance: c_int, least: c_int, most: c_int) c_int {
    const height = fonts.get(title_font).height + (clearance + c.TITLEBAR_EXTEND_SPACE) * 2;
    return @max(0, @min(height, most), least);
}

/// In a title bar of this height.
fn buttonSize(title_height: c_int) c_int {
    return @max(1, switch (preferences.new_style) {
        preferences.titlebars.new => title_height,
        preferences.titlebars.old => title_height - 7,
        else => title_height - 8,
    });
}

/// The title bar and the button for the language get the place that the other
/// buttons leave.
fn updateTitlebar(frame: *Frame) void {
    const shown: Shown = .of(frame);
    const new_style = isNewStyle();
    const height = titleHeight(frame);
    const left = if (shown.left) frame.left_button.*.width else 0;

    if (has_language and frame.language_button != null) {
        const size = frame.language_button.*.width;
        const x = if (new_style) left else if (shown.left) left + 6 else 3;
        const y = if (new_style) 0 else @divTrunc(height - buttonSize(height), 2);
        cores.wCoreConfigure(frame.language_button, x, y, size, size);
    }

    var x: c_int = 0;
    var width = frame.core.*.width + 1;
    if (new_style) {
        x = left;
        if (has_language and shown.language) x += frame.language_button.*.width;
        width -= x;
        if (shown.right) width -= frame.right_button.*.width;
    }
    if (new_style or frame.titlebar.*.width != width) frame.flags.need_texture_remake = true;
    cores.wCoreConfigure(frame.titlebar, x, 0, width, height);
}

pub fn wFrameWindowHideButton(frame: *Frame, flags: c_int) void {
    inline for (Button.all) |button| {
        const window = button.window(frame).*;
        if (flags & button.flag() != 0 and window != null) {
            cores.wCoreUnmap(window);
            button.hidden(frame).* = true;
        }
    }
    buttonsChanged(frame);
}

pub fn wFrameWindowShowButton(frame: *Frame, flags: c_int) void {
    inline for (Button.all) |button| {
        const window = button.window(frame).*;
        if (flags & button.flag() != 0 and window != null and button.hidden(frame).*) {
            if (!button.dontFit(frame).*) cores.wCoreMap(window);
            button.hidden(frame).* = false;
        }
    }
    buttonsChanged(frame);
}

fn buttonsChanged(frame: *Frame) void {
    if (frame.titlebar == null) return;
    updateTitlebar(frame);
    if (frame.flags.painted) framepaint.wFrameWindowPaint(frame);
    checkTitleSize(frame);
}

pub fn wFrameWindowConfigure(frame: *Frame, x: c_int, y: c_int, width: c_int, height: c_int) void {
    cores.wCoreMoveResize(frame.core, x, y, @bitCast(width), @bitCast(height));
    resized(frame, width, height);
}

pub fn wFrameWindowResize(frame: *Frame, width: c_int, height: c_int) void {
    cores.wCoreResize(frame.core, @bitCast(width), @bitCast(height));
    resized(frame, width, height);
}

fn resized(frame: *Frame, width: c_int, height: c_int) void {
    const wider = frame.core.*.width != width;
    if (wider) frame.flags.need_texture_remake = true;
    frame.core.*.width = width;
    frame.core.*.height = height;

    if (frame.titlebar != null and wider) {
        inline for (Button.all) |button| {
            const window = button.window(frame).*;
            const fits = button.fits(width, frame.top_width);
            if (window != null and fits == button.dontFit(frame).*) {
                if (!button.hidden(frame).*) if (fits) cores.wCoreMap(window) else cores.wCoreUnmap(window);
                button.dontFit(frame).* = !fits;
            }
        }
        if (frame.right_button != null) {
            const button: *Core = frame.right_button;
            const y = if (isNewStyle()) 0 else @divTrunc(frame.titlebar.*.height - button.height, 2);
            cores.wCoreMove(button, Button.right.place(button.width, width), y);
        }
        updateTitlebar(frame);
        checkTitleSize(frame);
    }

    if (frame.resizebar != null) {
        const bar: *Core = frame.resizebar;
        cores.wCoreConfigure(bar, 0, height - bar.height, width, bar.height);
        frame.resizebar_corner_width = if (width < c.RESIZEBAR_CORNER_WIDTH * 2 + c.RESIZEBAR_MIN_WIDTH)
            @intCast(@divTrunc(width, 2))
        else
            c.RESIZEBAR_CORNER_WIDTH;
    }
    repaint(frame);
}

/// Returns whether it is another one.
pub fn wFrameWindowChangeTitle(frame: *Frame, title: ?[*:0]const u8) c_int {
    const new = title orelse return 0;
    if (frame.title != null) {
        if (std.mem.orderZ(u8, frame.title, new) == .eq) return 0;
        common.free(frame.title);
    }
    frame.title = common.copyText(new);
    if (frame.titlebar != null) framepaint.wFrameWindowPaint(frame);
    checkTitleSize(frame);
    return 1;
}

/// The balloon shows titles that do not fit.
fn checkTitleSize(frame: *Frame) void {
    frame.flags.incomplete_title = frame.title != null and
        (frame.titlebar == null or fonts.get(frame.font.*).width(std.mem.span(@as([*:0]const u8, frame.title))) > titleSpace(frame));
}

fn titleSpace(frame: *Frame) c_int {
    var width = frame.titlebar.*.width - 6 - 6;
    if (isNewStyle()) return width;
    const shown: Shown = .of(frame);
    inline for (Button.all) |button| {
        if (@field(shown, @tagName(button))) width -= button.window(frame).*.*.width + 3;
    }
    return width;
}

/// The server repaints what it already has.
fn exposed(descriptor: [*c]objects.Object, _: [*c]events.Event) callconv(.c) void {
    const frame = frameOf(descriptor);
    if (frame.flags.need_texture_remake) framepaint.wFrameWindowPaint(frame);
}

fn frameOf(descriptor: [*c]objects.Object) *Frame {
    return @ptrCast(@alignCast(descriptor.*.parent));
}

fn windowOf(descriptor: [*c]objects.Object) *Core {
    return @ptrCast(@alignCast(descriptor.*.self));
}

fn titlebarPressed(descriptor: [*c]objects.Object, event: [*c]events.Event) callconv(.c) void {
    const frame = frameOf(descriptor);
    const callback = if (clicks.IsDoubleClick(frame.core.*.screen_ptr, event) != 0) frame.on_dblclick_titlebar else frame.on_mousedown_titlebar;
    if (callback) |call| call(windowOf(descriptor), frame.child, event);
}

fn resizebarPressed(descriptor: [*c]objects.Object, event: [*c]events.Event) callconv(.c) void {
    const frame = frameOf(descriptor);
    if (frame.on_mousedown_resizebar) |call| call(windowOf(descriptor), frame.child, event);
}

fn buttonPressed(descriptor: [*c]objects.Object, event: [*c]events.Event) callconv(.c) void {
    const frame = frameOf(descriptor);
    const window = windowOf(descriptor);
    const pressed = event.*.button;

    if (clicks.IsDoubleClick(frame.core.*.screen_ptr, event) != 0) {
        if (window == @as(?*Core, frame.right_button)) {
            if (frame.on_dblclick_right) |call| call(window, frame.child, event);
        }
        return;
    }
    const is_language = has_language and window == @as(?*Core, frame.language_button);
    if (is_language and preferences.modelock == 0) return;

    var inside = true;
    framepaint.wFrameWindowPaintButton(frame, window, c.True);
    var next: events.Event = undefined;
    while (true) {
        events.wWaitForEvent(c.LeaveWindowMask | c.EnterWindowMask | c.ButtonReleaseMask | c.ButtonPressMask | c.ExposureMask, &next);
        switch (next.type) {
            c.EnterNotify, c.LeaveNotify => {
                inside = next.type == c.EnterNotify;
                framepaint.wFrameWindowPaintButton(frame, window, @intFromBool(inside));
            },
            c.ButtonPress => {},
            c.ButtonRelease => if (next.button == pressed) break,
            else => events.wHandleEvent(&next),
        }
    }
    framepaint.wFrameWindowPaintButton(frame, window, c.False);
    if (!inside) return;

    const callback = if (window == @as(?*Core, frame.left_button))
        frame.on_click_left
    else if (window == @as(?*Core, frame.right_button))
        frame.on_click_right
    else if (is_language)
        frame.on_click_language
    else
        null;
    if (callback) |call| call(window, frame.child, &next);
}
