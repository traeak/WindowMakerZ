//! The window with the picture.

const std = @import("std");
const common = @import("../common.zig");
const files_zig = @import("files.zig");
const picture = @import("picture.zig");
const Size = @import("sizes.zig").Size;
const Files = files_zig.Files;
const Way = files_zig.Way;
const c = common.c;
const gpa = common.gpa;

/// Between two pictures of the slideshow, in milliseconds.
const slideshow_delay = 5000;

const zoom_step = 0.2;

pub const Viewer = struct {
    display: *c.Display,
    context: *c.RContext,
    files: Files,
    /// Leaves out the files that are no pictures
    skips_unknown: bool,
    /// Of the monitor
    screen: Size,
    /// Of the frame around the window
    frame: Size = .{ .width = 0, .height = 0 },
    window: c.Window = c.None,
    image: *picture.Image = undefined,
    pixmap: c.Pixmap = c.None,
    /// In addition to the size of the file
    zoom: f32 = 0,
    /// How often the user has turned the picture to the right
    turns: u2 = 0,
    is_fullscreen: bool = false,
    was_fullscreen: bool = false,
    /// When the slideshow goes on
    next_picture: ?i64 = null,

    /// False if there is nothing to show.
    pub fn loadFirst(viewer: *Viewer) bool {
        const path = viewer.files.current();
        if (if (path) |name| picture.load(viewer.context, name) else null) |image| {
            viewer.image = image;
        } else {
            // Without a file the reason is one of wrlib too
            if (path == null) _ = c.RLoadImage(viewer.context, "", 0);
            printReason(path);
            viewer.image = picture.cross(viewer.sizeOfCross()) orelse return false;
            if (path == null) return false;
            if (viewer.skips_unknown and !viewer.change(.next)) return false;
        }
        picture.addBackground(viewer.image);
        return true;
    }

    fn printReason(path: ?[:0]const u8) void {
        const reason = c.RMessageForError(c.RErrorCode);
        if (path) |name| {
            _ = c.fprintf(c.stderr, "Error: %s %s\n", name.ptr, reason);
        } else _ = c.fprintf(c.stderr, "Error: %s\n", reason);
    }

    fn sizeOfCross(viewer: Viewer) Size {
        return viewer.windowSize() orelse .{ .width = 50, .height = 50 };
    }

    pub fn windowSize(viewer: Viewer) ?Size {
        var attributes: c.XWindowAttributes = undefined;
        if (viewer.window == c.None or c.XGetWindowAttributes(viewer.display, viewer.window, &attributes) == 0) return null;
        return .{ .width = attributes.width, .height = attributes.height };
    }

    /// After the window is there.
    pub fn show(viewer: *Viewer) void {
        viewer.fitNew();
        viewer.draw();
        viewer.resizeWindow();
        viewer.forgetOldSizes();
    }

    /// Turned as the user wants it.
    fn load(viewer: Viewer) ?*picture.Image {
        const image = picture.load(viewer.context, viewer.files.current() orelse return null) orelse return null;
        if (viewer.turns == 0) return image;
        defer c.RReleaseImage(image);
        return c.RRotateImage(image, @as(f32, @floatFromInt(viewer.turns)) * 90);
    }

    fn setImage(viewer: *Viewer, image: *picture.Image) void {
        c.RReleaseImage(viewer.image);
        viewer.image = image;
    }

    fn size(viewer: Viewer) Size {
        return picture.sizeOf(viewer.image);
    }

    fn scaled(image: *picture.Image, to: Size) ?*picture.Image {
        return c.RScaleImage(image, @intCast(to.width), @intCast(to.height));
    }

    /// The largest size that a window can have.
    fn room(viewer: Viewer) Size {
        if (viewer.is_fullscreen) return viewer.screen;
        return .{
            .width = @max(viewer.screen.width - viewer.frame.width, 1),
            .height = @max(viewer.screen.height - viewer.frame.height, 1),
        };
    }

    /// Only the middle of the picture is visible.
    fn isCropped(viewer: Viewer) bool {
        return !viewer.size().fits(viewer.room());
    }

    /// Makes the picture smaller if it does not fit on the screen.
    fn fit(viewer: *Viewer) void {
        const wanted = viewer.size().inside(viewer.room());
        if (!wanted.eql(viewer.size())) viewer.setImage(scaled(viewer.image, wanted) orelse return);
        _ = viewer.updatePixmap();
    }

    /// Like `fit`, for a picture that has the size of its file. Zooming goes on from there.
    fn fitNew(viewer: *Viewer) void {
        const original = viewer.size();
        viewer.fit();
        viewer.zoom = viewer.size().zoomFrom(original);
    }

    fn updatePixmap(viewer: *Viewer) bool {
        var pixmap: c.Pixmap = undefined;
        if (c.RConvertImage(viewer.context, viewer.image, &pixmap) == 0) {
            printReason(null);
            return false;
        }
        if (viewer.pixmap != c.None) _ = c.XFreePixmap(viewer.display, viewer.pixmap);
        viewer.pixmap = pixmap;
        return true;
    }

    /// It is in the middle of the screen in full-screen mode, and in the middle of the window if
    /// that can not be large enough.
    pub fn draw(viewer: *Viewer) void {
        const now = viewer.size();
        const space = if (viewer.is_fullscreen)
            viewer.screen
        else if (viewer.isCropped())
            viewer.windowSize() orelse now
        else
            now;
        const x = @divTrunc(space.width, 2) - @divTrunc(now.width, 2);
        const y = @divTrunc(space.height, 2) - @divTrunc(now.height, 2);
        _ = c.XCopyArea(viewer.display, viewer.pixmap, viewer.window, viewer.context.copy_gc, 0, 0, @intCast(now.width), @intCast(now.height), x, y);
    }

    fn resizeWindow(viewer: Viewer) void {
        const now = viewer.size().cut(viewer.room());
        _ = c.XResizeWindow(viewer.display, viewer.window, @intCast(now.width), @intCast(now.height));
    }

    /// Those that the window had until now.
    fn forgetOldSizes(viewer: Viewer) void {
        var event: c.XEvent = undefined;
        _ = c.XSync(viewer.display, c.False);
        while (c.XCheckTypedWindowEvent(viewer.display, viewer.window, c.ConfigureNotify, &event) != 0) {}
    }

    pub fn showTitle(viewer: Viewer) void {
        const path = viewer.files.current() orelse return;
        const title = (if (viewer.skips_unknown)
            std.fmt.allocPrintSentinel(gpa, "wmiv - {s}", .{path}, 0)
        else
            std.fmt.allocPrintSentinel(gpa, "wmiv - {d}/{d} - {s}", .{ viewer.files.position + 1, viewer.files.count(), path }, 0)) catch common.oom();
        defer gpa.free(title);

        var list = [_]?[*]u8{title.ptr};
        var property: c.XTextProperty = undefined;
        if (c.Xutf8TextListToTextProperty(viewer.display, &list, 1, c.XUTF8StringStyle, &property) < 0) return;
        defer _ = c.XFree(property.value);
        c.XSetWMName(viewer.display, viewer.window, &property);
    }

    /// Shows the next file, or the one before. False if there is no picture left.
    pub fn change(viewer: *Viewer, way: Way) bool {
        if (viewer.files.count() == 0) return false;
        const old_size = viewer.size();
        viewer.turns = 0;
        viewer.files.move(way);
        viewer.setImage(while (viewer.files.current()) |path| {
            if (viewer.load()) |image| {
                picture.addBackground(image);
                break image;
            }
            printReason(path);
            if (!viewer.skips_unknown) break viewer.cross();
            viewer.files.removeCurrent(way);
        } else viewer.cross());
        viewer.fitNew();

        if (viewer.window != c.None) {
            if (viewer.is_fullscreen) {
                _ = c.XClearWindow(viewer.display, viewer.window);
                viewer.draw();
            } else if (viewer.size().eql(old_size)) {
                viewer.draw();
            } else viewer.resizeWindow();
            viewer.showTitle();
        }
        return viewer.files.count() > 0;
    }

    fn cross(viewer: Viewer) *picture.Image {
        return picture.cross(viewer.sizeOfCross()) orelse common.oom();
    }

    pub fn showFirst(viewer: *Viewer) void {
        if (viewer.files.count() == 0) return;
        viewer.files.position = viewer.files.count() - 1;
        _ = viewer.change(.next);
    }

    pub fn showLast(viewer: *Viewer) void {
        viewer.files.position = 0;
        _ = viewer.change(.previous);
    }

    /// Shows these instead of the ones that there are.
    pub fn replaceFiles(viewer: *Viewer, files: Files) void {
        viewer.files.deinit();
        viewer.files = files;
        viewer.showFirst();
    }

    pub fn zoomIn(viewer: *Viewer) void {
        viewer.changeZoom(viewer.zoom + zoom_step);
    }

    pub fn zoomOut(viewer: *Viewer) void {
        viewer.changeZoom(viewer.zoom - zoom_step);
    }

    fn changeZoom(viewer: *Viewer, zoom: f32) void {
        const image = viewer.load() orelse return;
        defer c.RReleaseImage(image);
        const wanted = picture.sizeOf(image).zoomed(zoom) orelse return;
        viewer.setImage(scaled(image, wanted) orelse return);
        viewer.zoom = zoom;
        picture.addBackground(viewer.image);
        if (!viewer.updatePixmap()) return;
        if (!viewer.is_fullscreen) viewer.resizeWindow();
        // The window may have the same size as before
        viewer.redraw();
    }

    fn redraw(viewer: *Viewer) void {
        if (viewer.is_fullscreen or viewer.isCropped()) _ = c.XClearWindow(viewer.display, viewer.window);
        viewer.draw();
    }

    /// Actual size, or the end of full-screen mode.
    pub fn onEscape(viewer: *Viewer) void {
        if (viewer.is_fullscreen) return viewer.toggleFullscreen();
        viewer.changeZoom(0);
    }

    pub fn rotate(viewer: *Viewer, way: enum { left, right }) void {
        viewer.setImage(c.RRotateImage(viewer.image, if (way == .right) 90 else -90) orelse return);
        viewer.turns +%= if (way == .right) 1 else 3;
        const old_size = viewer.size();
        viewer.fit();
        viewer.zoom = (1 + viewer.zoom) * (1 + viewer.size().zoomFrom(old_size)) - 1;
        if (!viewer.is_fullscreen) viewer.resizeWindow();
        viewer.redraw();
    }

    pub fn toggleFullscreen(viewer: *Viewer) void {
        viewer.is_fullscreen = !viewer.is_fullscreen;
        if (viewer.is_fullscreen) {
            if (viewer.load()) |image| {
                viewer.setImage(image);
                picture.addBackground(image);
            } else viewer.setImage(viewer.cross());
            viewer.fitNew();
        } else viewer.was_fullscreen = true;

        var event = std.mem.zeroes(c.XEvent);
        event.xclient = .{
            .type = c.ClientMessage,
            .window = viewer.window,
            .message_type = c.XInternAtom(viewer.display, "_NET_WM_STATE", c.True),
            .format = 32,
            .data = .{ .l = .{ @intFromBool(viewer.is_fullscreen), @bitCast(c.XInternAtom(viewer.display, "_NET_WM_STATE_FULLSCREEN", c.True)), 0, 0, 0 } },
        };
        if (c.XSendEvent(viewer.display, c.XDefaultRootWindow(viewer.display), c.False, c.SubstructureNotifyMask, &event) == 0)
            _ = c.fputs("Error: sending fullscreen event to xserver\n", c.stderr);
    }

    /// The window has another size.
    pub fn onResize(viewer: *Viewer, width: c_int, height: c_int) void {
        const wanted: Size = .{ .width = width, .height = height };
        if (viewer.is_fullscreen) return viewer.redraw();
        if (viewer.files.count() == 0) return viewer.resizeWindow();
        if (!viewer.was_fullscreen) {
            if (wanted.eql(viewer.size())) return;
            if (viewer.isCropped()) return viewer.redraw();
        }
        viewer.setImage(viewer.load() orelse return viewer.resizeWindow());
        const original = viewer.size();
        if (viewer.was_fullscreen) {
            // It has the size of the file again
            viewer.was_fullscreen = false;
            _ = c.XClearWindow(viewer.display, viewer.window);
        } else if (scaled(viewer.image, wanted)) |image| viewer.setImage(image);
        picture.addBackground(viewer.image);
        if (!viewer.updatePixmap()) return;
        viewer.showTitle();
        viewer.forgetOldSizes();
        viewer.fit();
        viewer.zoom = viewer.size().zoomFrom(original);
        viewer.resizeWindow();
        viewer.draw();
    }

    pub fn startSlideshow(viewer: *Viewer) void {
        if (viewer.files.count() == 0) {
            _ = c.fputs("Error: can't start slideshow\n", c.stderr);
        } else viewer.continueSlideshow();
    }

    fn continueSlideshow(viewer: *Viewer) void {
        viewer.next_picture = if (viewer.change(.next)) milliseconds() + slideshow_delay else null;
    }

    /// Goes on with the slideshow until there is an event.
    pub fn nextEvent(viewer: *Viewer) c.XEvent {
        var event: c.XEvent = undefined;
        while (c.XPending(viewer.display) == 0) {
            var left: c_int = -1;
            if (viewer.next_picture) |time| {
                left = @intCast(@max(time - milliseconds(), 0));
                if (left == 0) {
                    viewer.continueSlideshow();
                    continue;
                }
            }
            var connection: c.struct_pollfd = .{ .fd = c.XConnectionNumber(viewer.display), .events = c.POLLIN };
            _ = c.poll(&connection, 1, left);
        }
        _ = c.XNextEvent(viewer.display, &event);
        return event;
    }
};

/// Since some time in the past.
fn milliseconds() i64 {
    var now: c.struct_timespec = undefined;
    _ = c.clock_gettime(c.CLOCK_MONOTONIC, &now);
    return now.tv_sec * 1000 + @divTrunc(now.tv_nsec, 1_000_000);
}
