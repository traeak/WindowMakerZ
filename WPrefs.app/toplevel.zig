//! The windows of WPrefs on the screen, and what the window manager gets to know about them.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const render = @import("render");
const Screen = @import("screen.zig").Screen;
const c = common.c;
const gpa = common.gpa;

/// All that exist.
var windows: std.ArrayList(*TopLevel) = .empty;
/// It is never visible, but all windows with a title belong to it. The window manager takes them as one
/// program by that.
var leader: c.Window = c.None;
/// Of WPrefs. Null if it could not be loaded.
var icon: ?*c.RImage = null;

const program = "WPrefs";

fn atom(display: *c.Display, name: [*:0]const u8) c.Atom {
    return c.XInternAtom(display, name, c.False);
}

/// Has to be called before there are windows. The arguments are those of the program.
pub fn createLeader(display: *c.Display, arguments: []const [*:0]const u8) void {
    leader = c.XCreateSimpleWindow(display, c.XDefaultRootWindow(display), -1, -1, 1, 1, 0, 0, 0);
    setClass(display, leader, "groupLeader");
    _ = c.XSetCommand(display, leader, @ptrCast(@constCast(arguments.ptr)), @intCast(arguments.len));
    setHints(display, leader, .{});
}

fn setClass(display: *c.Display, window: c.Window, name: [*:0]const u8) void {
    var class: c.XClassHint = .{ .res_name = @constCast(name), .res_class = @constCast(program) };
    _ = c.XSetClassHint(display, window, &class);
}

/// The pixmaps have to stay.
fn setHints(display: *c.Display, window: c.Window, picture: struct { image: c.Pixmap = c.None, mask: c.Pixmap = c.None }) void {
    var hints = std.mem.zeroes(c.XWMHints);
    hints.flags = c.WindowGroupHint;
    hints.window_group = leader;
    if (picture.image != c.None) {
        hints.flags |= c.IconPixmapHint | c.IconMaskHint;
        hints.icon_pixmap = picture.image;
        hints.icon_mask = picture.mask;
    }
    _ = c.XSetWMHints(display, window, &hints);
}

/// The window manager shows it for the whole program. Only once.
pub fn setIcon(display: *c.Display, context: *c.RContext, image: *c.RImage) void {
    icon = c.RRetainImage(image);
    var pixmap: c.Pixmap = c.None;
    var mask: c.Pixmap = c.None;
    if (c.RConvertImageMask(context, image, &pixmap, &mask, 128) == 0) return;
    setHints(display, leader, .{ .image = pixmap, .mask = mask });
}

/// Null if there is none. The caller has to release it.
pub fn copyIcon() ?*render.Image {
    return @ptrCast(c.RCloneImage(icon orelse return null));
}

/// The numbers are those of GNUstep.
const titled = 1 << 0;
const closable = 1 << 1;
const miniaturizable = 1 << 2;
const resizable = 1 << 3;
const normal_level = 0;
const submenu_level = 3;

/// Which parts the window manager gives to a window. If the size is fixed, it must not be resizable.
pub const Style = struct {
    closable: bool = false,
    miniaturizable: bool = false,
    resizable: bool = false,

    fn number(style: Style) c_long {
        var sum: c_long = titled;
        if (style.closable) sum |= closable;
        if (style.miniaturizable) sum |= miniaturizable;
        if (style.resizable) sum |= resizable;
        return sum;
    }
};

/// Tells it to Window Maker.
fn setAttributes(display: *c.Display, window: c.Window, style: c_long, level: c_long, extra_flags: ?c_long) void {
    const property = atom(display, "_GNUSTEP_WM_ATTR");
    const has_style = 1 << 0;
    const has_level = 1 << 1;
    const has_extra_flags = 1 << 7;
    var data: [9]c_long = @splat(0);
    data[0] = has_style | has_level;
    data[1] = style;
    data[2] = level;
    if (extra_flags) |flags| {
        data[0] |= has_extra_flags;
        data[8] = flags;
    }
    _ = c.XChangeProperty(display, window, property, property, 32, c.PropModeReplace, @ptrCast(&data), data.len);
}

/// It must not move in memory.
pub const TopLevel = struct {
    screen: *const Screen,
    display: *c.Display,
    context: *c.RContext,
    id: c.Window,
    /// The window manager may change it.
    w: i32,
    h: i32,
    hints: c.XSizeHints = std.mem.zeroes(c.XSizeHints),
    is_mapped: bool = false,
    /// Whoever has it may destroy the window.
    on_close: ?host_zig.Callback,
    /// After the size may have changed.
    on_resize: ?host_zig.Callback = null,

    pub const Options = struct {
        /// For the settings that a window manager has for each window.
        name: [*:0]const u8,
        title: [:0]const u8 = "",
        /// While it is miniaturized.
        icon_title: ?[:0]const u8 = null,
        style: Style = .{},
        w: i32,
        h: i32,
        /// When the user wants to close it. Without this, the window manager cannot ask for it.
        on_close: ?host_zig.Callback = null,
        /// It stays above this one.
        owner: ?*const TopLevel = null,
    };

    /// Not visible yet.
    pub fn create(window: *TopLevel, screen: *const Screen, options: Options) error{OutOfMemory}!void {
        try window.createPlain(screen, options.w, options.h);
        window.on_close = options.on_close;
        const display = window.display;
        setClass(display, window.id, options.name);
        setHints(display, window.id, .{});
        if (options.on_close != null) {
            var protocol = atom(display, "WM_DELETE_WINDOW");
            _ = c.XSetWMProtocols(display, window.id, &protocol, 1);
        }
        // Also the locale and the name of the computer
        c.XmbSetWMProperties(display, window.id, options.title.ptr, if (options.icon_title) |text| text.ptr else null, null, 0, null, null, null);
        setAttributes(display, window.id, options.style.number(), normal_level, 0);
        if (options.owner) |owner| window.setOwner(owner);
        window.setTitle(options.title);
    }

    /// For a menu, which Window Maker shows without a title bar.
    pub fn createMenu(window: *TopLevel, screen: *const Screen, w: i32, h: i32) error{OutOfMemory}!void {
        try window.createPlain(screen, w, h);
        setAttributes(window.display, window.id, 0, submenu_level, null);
    }

    fn createPlain(window: *TopLevel, screen: *const Screen, w: i32, h: i32) error{OutOfMemory}!void {
        const display = screen.display;
        const context = screen.context;
        var attributes: c.XSetWindowAttributes = undefined;
        // Of the widgets, for where they are not yet after the window has grown
        attributes.background_pixel = screen.gray;
        attributes.border_pixel = context.black;
        attributes.colormap = context.cmap;
        attributes.event_mask = c.KeyPressMask | c.KeyReleaseMask | c.FocusChangeMask | c.StructureNotifyMask;
        const id = c.XCreateWindow(
            display,
            c.XRootWindow(display, context.screen_number),
            0,
            0,
            @intCast(w),
            @intCast(h),
            0,
            context.depth,
            c.InputOutput,
            context.visual,
            c.CWBackPixel | c.CWBorderPixel | c.CWColormap | c.CWEventMask,
            &attributes,
        );
        window.* = .{ .screen = screen, .display = display, .context = context, .id = id, .w = w, .h = h, .on_close = null };
        try windows.append(gpa, window);
    }

    /// With all windows inside.
    pub fn destroy(window: *TopLevel) void {
        if (std.mem.findScalar(*TopLevel, windows.items, window)) |i| _ = windows.swapRemove(i);
        _ = c.XDestroyWindow(window.display, window.id);
    }

    pub fn map(window: *TopLevel) void {
        // The user may have miniaturized it
        if (window.is_mapped) return;
        window.is_mapped = true;
        _ = c.XMapRaised(window.display, window.id);
        _ = c.XFlush(window.display);
    }

    pub fn unmap(window: *TopLevel) void {
        if (!window.is_mapped) return;
        window.is_mapped = false;
        _ = c.XUnmapWindow(window.display, window.id);
        _ = c.XFlush(window.display);
    }

    /// The window manager forgets it. It takes the properties as those of a new one the next time.
    pub fn withdraw(window: *TopLevel) void {
        window.unmap();
        _ = c.XWithdrawWindow(window.display, window.id, window.context.screen_number);
    }

    pub fn setTitle(window: *TopLevel, title: [:0]const u8) void {
        const display = window.display;
        var list = [_][*c]u8{@constCast(title.ptr)};
        var property: c.XTextProperty = undefined;
        const result = c.XmbTextListToTextProperty(display, &list, 1, c.XStdICCTextStyle, &property);
        if (result == c.XNoMemory or result == c.XLocaleNotSupported) {
            common.warning(@src(), common.wingsText("window title conversion error... using STRING encoding"), .{});
            _ = c.XStoreName(display, window.id, title.ptr);
        } else {
            c.XSetWMName(display, window.id, &property);
            if (property.value != null) _ = c.XFree(property.value);
        }
        _ = c.XChangeProperty(display, window.id, atom(display, "_NET_WM_NAME"), atom(display, "UTF8_STRING"), 8, c.PropModeReplace, title.ptr, @intCast(title.len));
    }

    /// The window stays above the other one.
    pub fn setOwner(window: *TopLevel, owner: *const TopLevel) void {
        _ = c.XSetTransientForHint(window.display, window.id, owner.id);
    }

    /// The picture for this window, as in the lists of other window managers.
    pub fn setPicture(window: *TopLevel, image: *const render.Image) error{OutOfMemory}!void {
        const data = try gpa.alloc(c_long, 2 + image.w() * image.h());
        defer gpa.free(data);
        data[0] = image.width;
        data[1] = image.height;
        var i: usize = 2;
        for (0..image.h()) |y| for (0..image.w()) |x| {
            const pixel = image.pixel(x, y);
            const alpha: c_long = if (image.format == .rgba) pixel[3] else 0;
            data[i] = alpha << 24 | @as(c_long, pixel[0]) << 16 | @as(c_long, pixel[1]) << 8 | pixel[2];
            i += 1;
        };
        _ = c.XChangeProperty(window.display, window.id, atom(window.display, "_NET_WM_ICON"), c.XA_CARDINAL, 32, c.PropModeReplace, @ptrCast(data.ptr), @intCast(data.len));
    }

    /// So the window manager can tell which process it is.
    pub fn setProcess(window: *TopLevel) void {
        const pid: c_long = c.getpid();
        _ = c.XChangeProperty(window.display, window.id, atom(window.display, "_NET_WM_PID"), c.XA_CARDINAL, 32, c.PropModeReplace, @ptrCast(&pid), 1);
    }

    // The place and the size

    pub fn setMinSize(window: *TopLevel, w: i32, h: i32) void {
        window.hints.flags |= c.PMinSize;
        window.hints.min_width = w;
        window.hints.min_height = h;
        window.writeHints();
    }

    pub fn setMaxSize(window: *TopLevel, w: i32, h: i32) void {
        window.hints.flags |= c.PMaxSize;
        window.hints.max_width = w;
        window.hints.max_height = h;
        window.writeHints();
    }

    /// Where it appears. The window manager may put it elsewhere unless it is the wish of the user.
    pub fn place(window: *TopLevel, x: i32, y: i32, whose: enum { program, user }) void {
        window.hints.flags |= if (whose == .user) c.USPosition else c.PPosition;
        window.hints.x = x;
        window.hints.y = y;
        window.writeHints();
        window.move(x, y);
    }

    fn writeHints(window: *TopLevel) void {
        c.XSetWMNormalHints(window.display, window.id, &window.hints);
    }

    pub fn move(window: *TopLevel, x: i32, y: i32) void {
        _ = c.XMoveWindow(window.display, window.id, x, y);
    }

    pub fn resize(window: *TopLevel, w: i32, h: i32) void {
        window.w = w;
        window.h = h;
        _ = c.XResizeWindow(window.display, window.id, @intCast(w), @intCast(h));
    }

    pub fn raise(window: *TopLevel) void {
        _ = c.XRaiseWindow(window.display, window.id);
    }

    /// Where the window inside is on the screen, without the title bar and the border of the frame. For
    /// this window itself it is the corner of the frame.
    pub fn frameOrigin(window: *const TopLevel, inside: c.Window) [2]c_int {
        const display = window.display;
        var root: c.Window = undefined;
        var offset: [2]c_int = .{ 0, 0 };
        var unused: [4]c_uint = undefined;
        if (c.XGetGeometry(display, window.id, &root, &offset[0], &offset[1], &unused[0], &unused[1], &unused[2], &unused[3]) == 0) offset = .{ 0, 0 };
        var x: c_int = 0;
        var y: c_int = 0;
        _ = c.XTranslateCoordinates(display, inside, c.XRootWindow(display, window.context.screen_number), 0, 0, &x, &y, &root);
        return .{ x - offset[0], y - offset[1] };
    }

    fn handle(window: *TopLevel, event: *const c.XEvent) void {
        switch (event.type) {
            c.ClientMessage => {
                const message = &event.xclient;
                if (message.format != 32 or message.message_type != atom(window.display, "WM_PROTOCOLS")) return;
                if (message.data.l[0] != atom(window.display, "WM_DELETE_WINDOW")) return;
                if (window.on_close) |callback| callback.run();
            },
            c.ConfigureNotify => {
                window.w = event.xconfigure.width;
                window.h = event.xconfigure.height;
                if (window.on_resize) |callback| callback.run();
            },
            else => {},
        }
    }
};

/// What a window has to know, except for the keys.
pub fn handleEvent(event: *const c.XEvent) void {
    for (windows.items) |window| if (window.id == event.xany.window) return window.handle(event);
}
