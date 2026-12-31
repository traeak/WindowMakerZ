//! Shows pictures: files, folders and archives.

const std = @import("std");
const common = @import("common.zig");
const archive = @import("wmiv/archive.zig");
const uri = @import("wmiv/uri.zig");
const picture = @import("wmiv/picture.zig");
const Clipboard = @import("wmiv/clipboard.zig").Clipboard;
const Drag = @import("wmiv/drag.zig").Drag;
const Drop = @import("wmiv/drop.zig").Drop;
const Files = @import("wmiv/files.zig").Files;
const Protocol = @import("wmiv/xdnd.zig").Protocol;
const Size = @import("wmiv/sizes.zig").Size;
const Viewer = @import("wmiv/viewer.zig").Viewer;
const c = common.c;
const gpa = common.gpa;

const help =
    "Usage: %s [image(s)|directory|archive]\n" ++
    "Options:\n" ++
    "  -h, --help            display this help and exit\n" ++
    "  -i, --ignore-unknown  ignore unknown image format\n" ++
    "  -v, --version         print version\n" ++
    "\nKeys:\n\n" ++
    "  [+]            zoom in\n" ++
    "  [-]            zoom out\n" ++
    "  [▸]            next image\n" ++
    "  [◂]            previous image\n" ++
    "  [▴]            first image\n" ++
    "  [▾]            last image\n" ++
    "  [Ctrl+C]       copy image to clipboard\n" ++
    "  [D]            start slideshow\n" ++
    "  [Esc]          actual size\n" ++
    "  [F]            toggle full-screen mode\n" ++
    "  [L]            rotate image on the left\n" ++
    "  [Q]            quit\n" ++
    "  [R]            rotate image on the right\n";

fn option(name: [*:0]const u8, value: u8) c.option {
    return .{ .name = name, .has_arg = c.no_argument, .flag = null, .val = value };
}

const options = [_]c.option{
    option("help", 'h'),
    option("ignore-unknown", 'i'),
    option("version", 'v'),
    std.mem.zeroes(c.option),
};

pub export fn main(count: c_int, arguments: [*:null]?[*:0]u8) c_int {
    var skips_unknown = false;
    while (true) switch (c.getopt_long(count, arguments, "hiv", &options, null)) {
        -1 => break,
        'h' => {
            _ = c.printf(help, arguments[0]);
            return 0;
        },
        'v' => {
            _ = c.printf("wmiv version %s\n", c.VERSION);
            return 0;
        },
        'i' => skips_unknown = true,
        else => return 1,
    };

    const display = c.XOpenDisplay(null) orelse return fail("can't open display");
    default_error_handler = c.XSetErrorHandler(ignoreLostWindows);
    const screen = c.XDefaultScreen(display);
    var attributes = std.mem.zeroes(c.RContextAttributes);
    attributes.flags = c.RC_RenderMode | c.RC_DefaultVisual;
    attributes.render_mode = c.RDitheredRendering;
    const context: *c.RContext = c.RCreateContext(display, screen, &attributes) orelse
        return fail(c.RMessageForError(c.RErrorCode));

    _ = c.atexit(archive.removeFolders);
    var files: Files = .{ .gpa = gpa };
    const names = arguments[@intCast(c.optind)..@intCast(count)];
    for (names) |name| add(&files, std.mem.span(name.?)) catch common.oom();
    if (names.len == 0) files.add(".") catch common.oom();

    var viewer: Viewer = .{
        .display = display,
        .context = context,
        .files = files,
        .skips_unknown = skips_unknown,
        .screen = .{ .width = c.XDisplayWidth(display, screen), .height = c.XDisplayHeight(display, screen) },
    };
    if (!viewer.loadFirst()) return 1;

    var program: Program = .init(&viewer);
    program.createWindow(count, arguments);
    program.run();
    _ = c.XCloseDisplay(display);
    return 0;
}

fn fail(reason: [*:0]const u8) c_int {
    _ = c.fprintf(c.stderr, "Error: %s\n", reason);
    return 1;
}

fn add(files: *Files, name: [:0]const u8) !void {
    if (!archive.isArchive(name)) return files.add(name);
    const folder = archive.unpack(name) orelse return;
    defer gpa.free(folder);
    try files.add(folder);
}

var our_window: c.Window = c.None;
var default_error_handler: c.XErrorHandler = null;

/// Windows of other programs can be gone at any time.
fn ignoreLostWindows(display: ?*c.Display, event: ?*c.XErrorEvent) callconv(.c) c_int {
    const failure = event.?;
    if (failure.error_code == c.BadWindow and failure.resourceid != our_window) return 0;
    return default_error_handler.?(display, event);
}

/// The first or, with shift, the second one that the key has.
fn symbolOf(display: *c.Display, code: c.KeyCode, has_shift: bool) c.KeySym {
    var first: c_int = undefined;
    var last: c_int = undefined;
    _ = c.XDisplayKeycodes(display, &first, &last);
    if (code < first or code > last) return c.NoSymbol;

    var count: c_int = undefined;
    const symbols: [*]c.KeySym = c.XGetKeyboardMapping(display, code, 1, &count) orelse return c.NoSymbol;
    defer _ = c.XFree(symbols);
    const index: c_int = @intFromBool(has_shift);
    return if (index < count) symbols[@intCast(index)] else c.NoSymbol;
}

const Program = struct {
    viewer: *Viewer,
    display: *c.Display,
    window: c.Window,
    delete_window: c.Atom,
    clipboard: Clipboard,
    drag: Drag,
    drop: Drop,
    has_focus: bool = true,
    /// Where the first button went down
    pressed_at: ?[2]c_int = null,

    /// The window gets the right size later.
    fn init(viewer: *Viewer) Program {
        const display = viewer.display;
        const window = c.XCreateSimpleWindow(display, c.XDefaultRootWindow(display), 0, 0, 10, 10, 0, 0, c.XBlackPixel(display, c.XDefaultScreen(display)));
        our_window = window;
        viewer.window = window;
        const protocol: Protocol = .init(display, window);
        return .{
            .viewer = viewer,
            .display = display,
            .window = window,
            .delete_window = c.XInternAtom(display, "WM_DELETE_WINDOW", c.False),
            .clipboard = .init(display, window),
            .drag = .{ .protocol = protocol },
            .drop = .{ .protocol = protocol },
        };
    }

    fn createWindow(program: *Program, count: c_int, arguments: [*:null]?[*:0]u8) void {
        const display = program.display;
        const window = program.window;
        _ = c.XSelectInput(display, window, c.KeyPressMask | c.StructureNotifyMask | c.ExposureMask | c.ButtonPressMask |
            c.ButtonReleaseMask | c.PointerMotionMask | c.FocusChangeMask | c.PropertyChangeMask);
        _ = c.XSetWMProtocols(display, window, &program.delete_window, 1);
        program.viewer.showTitle();
        program.drop.protocol.announce();

        var hints = std.mem.zeroes(c.XWMHints);
        hints.flags = c.StateHint | c.InputHint | c.WindowGroupHint;
        hints.initial_state = c.NormalState;
        hints.input = c.True;
        hints.window_group = window;
        const icon: ?*picture.Image = c.RGetImageFromXPMData(program.viewer.context, @ptrCast(&c.wmiv_xpm));
        if (icon) |image| {
            if (c.RConvertImageMask(program.viewer.context, image, &hints.icon_pixmap, &hints.icon_mask, 128) != 0) {
                hints.flags |= c.IconPixmapHint;
                if (hints.icon_mask != c.None) hints.flags |= c.IconMaskHint;
            }
            program.setIcon(image);
            c.RReleaseImage(image);
        }

        var size_hints = std.mem.zeroes(c.XSizeHints);
        var class: c.XClassHint = .{ .res_name = @constCast("wmiv"), .res_class = @constCast("wmiv") };
        var names = [_]?[*]u8{@constCast("wmiv")};
        var icon_name: c.XTextProperty = undefined;
        const has_name = c.XStringListToTextProperty(&names, 1, &icon_name) != 0;
        c.XSetWMProperties(display, window, null, if (has_name) &icon_name else null, @ptrCast(arguments), count, &size_hints, &hints, &class);
        if (has_name) _ = c.XFree(icon_name.value);
        _ = c.XMapWindow(display, window);

        program.viewer.frame = program.waitForFrame();
        if (@hasDecl(c, "USE_RANDR")) if (program.findMonitor()) |size| {
            program.viewer.screen = size;
        };
        program.viewer.show();
    }

    /// The size, and the pixels as ARGB.
    fn setIcon(program: Program, icon: *const picture.Image) void {
        const channels: usize = if (icon.format == c.RRGBAFormat) 4 else 3;
        const count: usize = @intCast(icon.width * icon.height);
        const data = gpa.alloc(c_ulong, 2 + count) catch common.oom();
        defer gpa.free(data);
        data[0] = @intCast(icon.width);
        data[1] = @intCast(icon.height);
        for (data[2..], 0..) |*value, i| {
            const pixel = icon.data[i * channels ..];
            const alpha: u8 = if (channels == 4) pixel[3] else 255;
            value.* = std.mem.readInt(u32, &.{ alpha, pixel[0], pixel[1], pixel[2] }, .big);
        }
        _ = c.XChangeProperty(program.display, program.window, c.XInternAtom(program.display, "_NET_WM_ICON", c.False), c.XA_CARDINAL, 32, c.PropModeReplace, @ptrCast(data.ptr), @intCast(data.len));
    }

    /// The window manager needs some time to put a frame around the window. There may be none.
    fn waitForFrame(program: Program) Size {
        const property = c.XInternAtom(program.display, "_NET_FRAME_EXTENTS", c.False);
        for (0..100) |_| {
            var kind: c.Atom = undefined;
            var bits: c_int = undefined;
            var count: c_ulong = undefined;
            var left: c_ulong = undefined;
            var data: ?[*]u8 = null;
            if (c.XGetWindowProperty(program.display, program.window, property, 0, 4, c.False, c.XA_CARDINAL, &kind, &bits, &count, &left, &data) == c.Success) {
                defer _ = c.XFree(data);
                if (kind == c.XA_CARDINAL and bits == 32 and count == 4) {
                    // Left, right, top and bottom
                    const sides: *const [4]c_ulong = @ptrCast(@alignCast(data.?));
                    return .{ .width = @intCast(sides[0] + sides[1]), .height = @intCast(sides[2] + sides[3]) };
                }
            }
            _ = c.usleep(10_000);
        }
        return .{ .width = 0, .height = 0 };
    }

    /// The size of the one where the window is.
    fn findMonitor(program: Program) ?Size {
        const root = c.XDefaultRootWindow(program.display);
        var x: c_int = undefined;
        var y: c_int = undefined;
        var child: c.Window = undefined;
        _ = c.XTranslateCoordinates(program.display, program.window, root, 0, 0, &x, &y, &child);
        var count: c_int = undefined;
        const monitors = c.XRRGetMonitors(program.display, root, c.True, &count);
        if (monitors == null) return null;
        defer c.XRRFreeMonitors(monitors);
        for (monitors[0..@intCast(@max(count, 0))]) |monitor| {
            if (x >= monitor.x and x < monitor.x + monitor.width and y >= monitor.y and y < monitor.y + monitor.height)
                return .{ .width = monitor.width, .height = monitor.height };
        }
        return null;
    }

    fn run(program: *Program) void {
        const viewer = program.viewer;
        while (true) {
            var event = viewer.nextEvent();
            switch (event.type) {
                c.ClientMessage => {
                    program.drop.onMessage(&event.xclient);
                    if (event.xclient.data.l[0] == @as(c_long, @bitCast(program.delete_window))) return;
                },
                c.SelectionNotify => if (program.drop.onSelection(&event.xselection)) |text| program.onDrop(text),
                c.SelectionRequest => if (!program.drag.answer(&event.xselectionrequest))
                    program.clipboard.answer(&event.xselectionrequest),
                c.SelectionClear => if (event.xselectionclear.selection == program.clipboard.selection) program.clipboard.forget(),
                c.PropertyNotify => if (program.drop.onProperty(&event.xproperty)) |text| {
                    program.onDrop(text);
                } else program.clipboard.onProperty(&event.xproperty),
                c.DestroyNotify => program.clipboard.onDestroyed(event.xdestroywindow.window),
                c.FocusIn => program.has_focus = true,
                c.FocusOut => program.has_focus = false,
                c.Expose => if (event.xexpose.count == 0) viewer.draw(),
                c.ConfigureNotify => viewer.onResize(event.xconfigure.width, event.xconfigure.height),
                c.ButtonPress => program.onPress(&event.xbutton),
                c.ButtonRelease => program.onRelease(&event.xbutton),
                c.MotionNotify => program.onMotion(&event.xmotion),
                c.KeyPress => if (program.onKey(&event.xkey) == .quit) return,
                else => {},
            }
        }
    }

    /// The pictures stay if there are no files in the text.
    fn onDrop(program: *Program, text: []const u8) void {
        var files: Files = .{ .gpa = gpa };
        var lines = std.mem.splitScalar(u8, std.mem.sliceTo(text, 0), '\n');
        while (lines.next()) |line| {
            const encoded = uri.encodedPath(std.mem.cutSuffix(u8, line, "\r") orelse line) orelse continue;
            const path = uri.decode(gpa, encoded) catch common.oom();
            defer gpa.free(path);
            add(&files, path) catch common.oom();
        }
        if (files.count() > 0) program.viewer.replaceFiles(files) else files.deinit();
    }

    fn onPress(program: *Program, event: *const c.XButtonEvent) void {
        const viewer = program.viewer;
        switch (event.button) {
            c.Button1 => program.pressed_at = .{ event.x, event.y },
            c.Button4 => viewer.zoomIn(),
            c.Button5 => viewer.zoomOut(),
            8 => _ = viewer.change(.previous),
            9 => _ = viewer.change(.next),
            else => {},
        }
    }

    /// A click on the right half shows the next picture.
    fn onRelease(program: *Program, event: *const c.XButtonEvent) void {
        if (event.button != c.Button1) return;
        const x, _ = program.pressed_at orelse return;
        program.pressed_at = null;
        const size = program.viewer.windowSize() orelse return;
        if (program.has_focus) _ = program.viewer.change(if (x > @divTrunc(size.width, 2)) .next else .previous);
    }

    /// The file can be dragged to another program.
    fn onMotion(program: *Program, event: *const c.XMotionEvent) void {
        const x, const y = program.pressed_at orelse return;
        const threshold = 5;
        if (@abs(event.x - x) <= threshold and @abs(event.y - y) <= threshold) return;
        program.pressed_at = null;
        if (program.viewer.files.current()) |path| program.drag.run(path, program.viewer, Viewer.draw);
    }

    fn onKey(program: *Program, event: *c.XKeyEvent) enum { stay, quit } {
        const viewer = program.viewer;
        const symbol = symbolOf(program.display, @intCast(event.keycode), event.state & c.ShiftMask != 0);
        const slideshow = viewer.next_picture;
        if (symbol != c.XK_Right) viewer.next_picture = null;
        if (event.state & c.ControlMask != 0 and (symbol == c.XK_c or symbol == c.XK_C)) {
            program.clipboard.copy(viewer.image);
            return .stay;
        }
        switch (symbol) {
            c.XK_Right => _ = viewer.change(.next),
            c.XK_Left => _ = viewer.change(.previous),
            c.XK_Up => viewer.showFirst(),
            c.XK_Down => viewer.showLast(),
            c.XK_F5, c.XK_d => if (slideshow == null) viewer.startSlideshow(),
            c.XK_q => return .quit,
            c.XK_Escape => viewer.onEscape(),
            c.XK_plus => viewer.zoomIn(),
            c.XK_minus => viewer.zoomOut(),
            c.XK_F11, c.XK_f => viewer.toggleFullscreen(),
            c.XK_r => viewer.rotate(.right),
            c.XK_l => viewer.rotate(.left),
            else => {},
        }
        return .stay;
    }
};
