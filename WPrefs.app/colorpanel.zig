//! The window in which the user chooses colors. There is only one, which goes away when it is closed.

const std = @import("std");
const alert = @import("alert.zig");
const colorwheel = @import("colorwheel.zig");
const common = @import("common.zig");
const filepanel = @import("filepanel.zig");
const host_zig = @import("host.zig");
const magnifier = @import("magnifier.zig");
const palettes = @import("palettes.zig");
const render = @import("render");
const textures = @import("textures.zig");
const ui = @import("ui");
const x11colors = @import("x11colors.zig");
const Palette = palettes.Palette;
const Point = colorwheel.Point;
const Rect = render.Rect;
const Well = @import("well.zig").Well;
const Wheel = colorwheel.Wheel;
const c = common.c;
const forWings = common.forWings;
const gpa = common.gpa;
const round = colorwheel.round;
const wingsText = common.wingsText;

const w = 194;
const h = 266;

/// Each has a page.
const Mode = enum {
    wheel,
    gray,
    rgb,
    cmyk,
    hsb,
    palette,
    list,

    fn isSliders(mode: Mode) bool {
        return switch (mode) {
            .gray, .rgb, .cmyk, .hsb => true,
            .wheel, .palette, .list => false,
        };
    }
};

/// Where the pictures are in the file of WINGs.
const magnify_picture: Rect = .{ .x = 24, .y = 0, .w = 40, .h = 32 };
const pictures: std.EnumArray(Mode, Rect) = .init(.{
    .wheel = .{ .x = 0, .y = 25, .w = 24, .h = 24 },
    .gray = .{ .x = 65, .y = 0, .w = 40, .h = 24 },
    .rgb = .{ .x = 25, .y = 33, .w = 40, .h = 24 },
    .cmyk = .{ .x = 65, .y = 25, .w = 40, .h = 24 },
    .hsb = .{ .x = 0, .y = 57, .w = 40, .h = 24 },
    .palette = .{ .x = 81, .y = 57, .w = 40, .h = 24 },
    .list = .{ .x = 41, .y = 57, .w = 40, .h = 24 },
});

/// The items of the menu of the palettes.
const MenuItem = enum { new, rename, remove, copy, paste };

var shared: ?*ColorPanel = null;

/// Shows the panel, with this color. What the user chooses goes to the well.
pub fn open(well: *Well) error{OutOfMemory}!void {
    if (shared == null) {
        const new = try gpa.create(ColorPanel);
        try new.create(well.host.screen);
        shared = new;
        if (!try new.readPalettes()) {
            // Nobody sees how the mouse lets go of it
            well.host.panel.releaseMouse();
            new.complain(forWings("Could not create ColorPanel configuration directory"));
        }
    }
    const panel = shared.?;
    if (well == panel.own) return;
    panel.connect(well);
    panel.setColor(well.color);
    if (panel.mode != .wheel) panel.setMode(.wheel);
    panel.host.update();
    c.WMMapWidget(panel.window);
}

/// The color as the user has chosen it. The other part has to be calculated.
const Chosen = struct {
    rgb: render.Color = ui.colors.black,
    hsv: c.RHSVColor = .{ .hue = 0, .saturation = 0, .value = 0 },
    kind: enum { rgb, hsv } = .rgb,

    fn setRgb(chosen: *Chosen, rgb: render.Color) void {
        chosen.rgb = rgb;
        chosen.kind = .rgb;
    }

    fn setHsv(chosen: *Chosen, hsv: c.RHSVColor) void {
        chosen.hsv = hsv;
        chosen.rgb = fromHsv(hsv);
        chosen.kind = .hsv;
    }

    fn fromHsv(hsv: c.RHSVColor) render.Color {
        var rgb = std.mem.zeroes(c.RColor);
        c.RHSVtoRGB(&hsv, &rgb);
        return .{ .red = rgb.red, .green = rgb.green, .blue = rgb.blue, .alpha = 255 };
    }

    /// A gray keeps the hue that was there before, as the user may want to go back to it.
    fn findHsv(chosen: *Chosen) void {
        if (chosen.kind == .hsv) return;
        const old = chosen.hsv.hue;
        c.RRGBtoHSV(&textures.colorOf(chosen.rgb), &chosen.hsv);
        if (chosen.rgb.red == chosen.rgb.green and chosen.rgb.red == chosen.rgb.blue) chosen.hsv.hue = old;
    }
};

/// A slider with a field beside it.
const Channel = struct {
    slider: *ui.Widget,
    field: *ui.Widget,

    fn value(channel: Channel) i32 {
        return channel.slider.kind.slider.value;
    }

    fn set(channel: Channel, new: i32, base: Base) void {
        channel.slider.kind.slider.set(new);
        channel.slider.paint();
        channel.write(new, base);
    }

    /// Only the field.
    fn write(channel: Channel, new: i32, base: Base) void {
        var buffer: [16]u8 = undefined;
        const text = switch (base) {
            .decimal => std.fmt.bufPrint(&buffer, "{d}", .{new}),
            .hexadecimal => std.fmt.bufPrint(&buffer, "{X}", .{@as(u32, @bitCast(new))}),
        } catch unreachable;
        channel.field.setText(text) catch common.oom();
    }

    /// What is in the field.
    fn typed(channel: Channel, base: Base) i32 {
        const text = gpa.dupeSentinel(u8, channel.field.text(), 0) catch common.oom();
        defer gpa.free(text);
        const number = c.strtol(text, null, switch (base) {
            .decimal => 10,
            .hexadecimal => 16,
        });
        return std.math.lossyCast(i32, number);
    }

    /// Moves the slider to what is in the field, or to the nearest that is possible.
    fn accept(channel: Channel, base: Base) void {
        const slider = channel.slider.kind.slider;
        channel.set(std.math.clamp(channel.typed(base), slider.min, slider.max), base);
    }
};

const Base = enum { decimal, hexadecimal };

const slider_w = 141;
const slider_h = 16;

/// The frames of the sliders are here.
const sliders_x = 4;
const sliders_y = 80 + 34;

const ColorPanel = struct {
    window: *c.WMWindow,
    host: host_zig.Host,
    /// The one that has opened the panel at last, which gets the color. There is always one while the
    /// panel is visible.
    connected: ?*Well = null,
    /// Shows the color. Another one can be dropped there.
    own: *Well,
    chosen: Chosen = .{},
    mode: Mode = .wheel,
    /// Where the color was chosen, so this shows it already.
    last_changed: ?Mode = null,
    /// The mouse has not finished to choose in the wheel or the palette.
    dragging: bool = false,
    /// How many questions and the like wait for the user. The panel cannot go away meanwhile.
    busy: usize = 0,
    /// It has to go away after that.
    closing: bool = false,

    magnify: *ui.Widget,
    /// For the wheel, the sliders, the palettes and the list.
    mode_buttons: [4]*ui.Widget,
    sliders_mode: Mode = .rgb,
    slider_buttons: [slider_modes.len]*ui.Widget,
    slider_images: [slider_modes.len]?*render.Image,

    wheel: Wheel,
    wheel_view: *ui.Widget,
    wheel_point: Point = .{ .x = 0, .y = 0 },
    wheel_brightness: *ui.Widget,

    gray: Channel,
    gray_presets: [7]*ui.Widget,
    rgb: [3]Channel,
    rgb_max: *ui.Widget,
    rgb_base: Base = .decimal,
    rgb_hexadecimal: *ui.Widget,
    cmyk: [4]Channel,
    /// Hue, saturation and brightness.
    hsb: [3]Channel,

    palette: Palette,
    /// The item that it belongs to.
    palette_number: usize = 0,
    palette_names: *ui.Widget,
    palette_view: *ui.Widget,
    palette_point: Point = .{ .x = Palette.w / 2, .y = Palette.h / 2 },
    palette_menu: *ui.Widget,
    /// Where the files are, with a slash at its end.
    directory: [:0]const u8,
    /// Where the user has found the last one.
    last_directory: ?[]const u8 = null,

    list: *ui.Widget,
    list_menus: [2]*ui.Widget,

    const slider_modes = [_]Mode{ .gray, .rgb, .cmyk, .hsb };

    fn create(panel: *ColorPanel, screen: *c.WMScreen) error{OutOfMemory}!void {
        const style = c.WMTitledWindowMask | c.WMClosableWindowMask | c.WMResizableWindowMask;
        const window = c.WMCreateWindowWithStyle(screen, "colorPanel", style) orelse return error.OutOfMemory;
        c.WMResizeWidget(window, w, h);
        c.WMSetWindowTitle(window, wingsText("Colors"));
        panel.* = .{
            .window = window,
            .host = undefined,
            .own = undefined,
            .magnify = undefined,
            .mode_buttons = undefined,
            .slider_buttons = undefined,
            .slider_images = undefined,
            .wheel = undefined,
            .wheel_view = undefined,
            .wheel_brightness = undefined,
            .gray = undefined,
            .gray_presets = undefined,
            .rgb = undefined,
            .rgb_max = undefined,
            .rgb_hexadecimal = undefined,
            .cmyk = undefined,
            .hsb = undefined,
            .palette = try .spectrum(),
            .palette_names = undefined,
            .palette_view = undefined,
            .palette_menu = undefined,
            .directory = try std.mem.concatWithSentinel(gpa, u8, &.{ std.mem.span(@as([*:0]const u8, c.wuserconfigpath())), "/Colors/" }, 0),
            .list = undefined,
            .list_menus = undefined,
        };
        panel.wheel.init();
        try panel.host.initWindow(window);
        try panel.addWidgets();
        c.WMSetWindowCloseAction(window, onClose, panel);
        c.WMRealizeWidget(window);
        c.WMMapWidget(panel.host.box);
        panel.host.finish();
        c.WMCreateEventHandler(host_zig.viewOf(window), c.StructureNotifyMask, onStructure, panel);
    }

    fn destroy(panel: *ColorPanel) void {
        shared = null;
        panel.connect(null);
        panel.host.deinit();
        for (panel.slider_images) |image| if (image) |one| one.release();
        panel.palette.deinit();
        gpa.free(panel.directory);
        if (panel.last_directory) |path| gpa.free(path);
        c.WMUnmapWidget(panel.window);
        c.WMDestroyWidget(panel.window);
        gpa.destroy(panel);
    }

    fn onClose(_: ?*c.WMWidget, data: ?*anyopaque) callconv(.c) void {
        const panel: *ColorPanel = @ptrCast(@alignCast(data));
        if (panel.closing) return;
        if (panel.busy == 0) return panel.destroy();
        panel.closing = true;
    }

    /// Before something that waits for the user, who may close the panel meanwhile.
    fn begin(panel: *ColorPanel) void {
        panel.busy += 1;
    }

    fn end(panel: *ColorPanel) void {
        panel.busy -= 1;
        // Its own event is not finished yet
        if (panel.closing and panel.busy == 0) _ = c.WMAddTimerHandler(0, closeLater, panel);
    }

    fn closeLater(data: ?*anyopaque) callconv(.c) void {
        const panel: *ColorPanel = @ptrCast(@alignCast(data));
        // Else this comes again
        if (panel.busy == 0) panel.destroy();
    }

    fn onStructure(event: ?*c.XEvent, data: ?*anyopaque) callconv(.c) void {
        const panel: *ColorPanel = @ptrCast(@alignCast(data));
        if (event.?.type != c.ConfigureNotify) return;
        const new_w = @max(1, event.?.xconfigure.width);
        const new_h = @max(1, event.?.xconfigure.height);
        const image = panel.host.panel.image;
        if (new_w != image.width or new_h != image.height) panel.host.resize(new_w, new_h) catch common.oom();
    }

    fn complain(panel: *ColorPanel, message: [:0]const u8) void {
        panel.host.update();
        panel.begin();
        defer panel.end();
        _ = alert.ask(panel.host.screen, panel.window, wingsText("File Error"), wingsText(message), .{ wingsText("OK"), null, null });
    }

    // What is in it

    fn addWidgets(panel: *ColorPanel) error{OutOfMemory}!void {
        const host = &panel.host;
        const own = &host.panel;
        const font = host.font;
        const file: ?*c.RImage = c.RLoadImage(host.context, c.WINGS_IMAGES_PATH, 0);
        defer if (file) |image| c.RReleaseImage(image);

        panel.own = try host.addWell(.{ .x = 56, .y = 4, .w = 134, .h = 36 }, false);
        panel.own.onChange(panel, onDrop);
        panel.magnify = try own.addButton(.{ .x = 6, .y = 4, .w = 46, .h = 36 }, .{
            .kind = .@"switch",
            .text = "",
            .font = font,
            .images = .{ .normal = if (file) |all| host_zig.Host.cutImage(all, magnify_picture, ui.colors.gray) else null, .edge = .white },
        }, .init(panel, onMagnify));
        for (&panel.mode_buttons, [_]Mode{ .wheel, .rgb, .palette, .list }, 0..) |*button, mode, i| {
            const place: Rect = .{ .x = 6 + 46 * @as(i32, @intCast(i)), .y = 44, .w = 46, .h = 32 };
            button.* = try own.addButton(place, .{ .kind = .radio, .text = "", .font = font, .images = .{ .normal = cut(file, mode), .edge = .white } }, .init(panel, onMode));
        }

        own.adding_to = onPage(.wheel);
        panel.wheel_view = try own.addDrawing(.{ .x = 5, .y = 80, .w = colorwheel.size, .h = colorwheel.size }, .{
            .context = @ptrCast(panel),
            .paint = paintWheel,
            .press = pressWheel,
            .drag = dragWheel,
            .release = finishDrag,
        });
        panel.wheel_brightness = try own.addSlider(.{ .x = 174, .y = 81, .w = 16, .h = 153 }, .{ .min = 0, .max = 255, .value = 0, .knob = 8 }, .init(panel, onWheelBrightness));

        var slider_pages: ui.Pages = .empty;
        for (slider_modes) |mode| slider_pages.set(@backingInt(mode));
        own.adding_to = slider_pages;
        _ = try own.addLine(.{ .x = sliders_x, .y = 81, .w = 186, .h = 2 }, .pushed);
        for (&panel.slider_buttons, &panel.slider_images, slider_modes, 0..) |*button, *image, mode, i| {
            image.* = cut(file, mode);
            const place: Rect = .{ .x = sliders_x + 1 + 46 * @as(i32, @intCast(i)), .y = 88, .w = 46, .h = 24 };
            button.* = try own.addButton(place, .{ .kind = .radio, .text = "", .font = font, .images = .{ .normal = try copyOf(image.*), .edge = .white } }, .init(panel, onSliderMode));
        }

        own.adding_to = onPage(.gray);
        _ = try panel.addLimits("100");
        panel.gray = try panel.addChannel(0, 100, .init(panel, onGraySlider), .init(panel, onGrayField));
        panel.gray.slider.setImage(try panel.gradient(ui.colors.black, ui.colors.white, forWings("Brightness"), ui.colors.white));
        for (&panel.gray_presets, 0..) |*button, i| {
            const image = try render.Image.create(13, 13, .rgb);
            const shade: u8 = @intCast(255 / 6 * i);
            image.fill(.{ .red = shade, .green = shade, .blue = shade, .alpha = 255 });
            const place: Rect = .{ .x = sliders_x + 2 + 20 * @as(i32, @intCast(i)), .y = sliders_y + 34, .w = 20, .h = 24 };
            button.* = try own.addButton(place, .{ .text = "", .font = font, .images = .{ .normal = image } }, .init(panel, onGrayPreset));
        }

        own.adding_to = onPage(.rgb);
        panel.rgb_max = try panel.addLimits("255");
        const primaries = [3][3]u8{ .{ 255, 0, 0 }, .{ 0, 255, 0 }, .{ 0, 0, 255 } };
        inline for (&panel.rgb, primaries, .{ forWings("Red"), forWings("Green"), forWings("Blue") }, 0..) |*channel, primary, name, i| {
            channel.* = try panel.addChannel(i, 255, .init(panel, onRgbSlider), .init(panel, onRgbField));
            channel.slider.setImage(try panel.gradient(ui.colors.black, colorFrom(primary), name, ui.colors.white));
        }
        const decimal = try own.addButton(.{ .x = sliders_x + 2, .y = sliders_y + 81, .w = 186, .h = 23 }, .{ .kind = .radio, .text = wingsText("Decimal"), .font = font }, .init(panel, onBase));
        decimal.setSelected(true);
        panel.rgb_hexadecimal = try own.addButton(.{ .x = sliders_x + 2, .y = sliders_y + 104, .w = 186, .h = 23 }, .{ .kind = .radio, .text = wingsText("Hexadecimal"), .font = font }, .init(panel, onBase));

        own.adding_to = onPage(.cmyk);
        _ = try panel.addLimits("100");
        const inks = [4][3]u8{ .{ 0, 255, 255 }, .{ 255, 0, 255 }, .{ 255, 255, 0 }, .{ 0, 0, 0 } };
        inline for (&panel.cmyk, inks, .{ forWings("Cyan"), forWings("Magenta"), forWings("Yellow"), forWings("Black") }, 0..) |*channel, ink, name, i| {
            channel.* = try panel.addChannel(i, 100, .init(panel, onCmykSlider), .init(panel, onCmykField));
            channel.slider.setImage(try panel.gradient(ui.colors.white, colorFrom(ink), name, ui.colors.black));
        }

        own.adding_to = onPage(.hsb);
        for (&panel.hsb, [3]i32{ 359, 100, 100 }, 0..) |*channel, max, i| {
            channel.* = try panel.addChannel(i, max, .init(panel, onHsbSlider), .init(panel, onHsbField));
        }

        own.adding_to = onPage(.palette);
        const names: Rect = .{ .x = 5, .y = 80, .w = 186, .h = 20 };
        const contents: Rect = .{ .x = 5, .y = 103, .w = 186, .h = 110 };
        const menu: Rect = .{ .x = 5, .y = 216, .w = 186, .h = 20 };
        var spectrum = [_]ui.PopUp.Item{.{ .text = wingsText("Spectrum") }};
        panel.palette_names = try own.addPopUp(names, .{ .font = font, .items = &spectrum }, .init(panel, onPalette));
        panel.palette_view = try own.addDrawing(contents, .{
            .context = @ptrCast(panel),
            .paint = paintPalette,
            .press = pressPalette,
            .drag = dragPalette,
            .release = finishDrag,
        });
        var commands = [_]ui.PopUp.Item{
            .{ .text = wingsText("New from File...") },
            .{ .text = wingsText("Rename..."), .enabled = false },
            .{ .text = wingsText("Remove"), .enabled = false },
            .{ .text = wingsText("Copy"), .enabled = false },
            .{ .text = wingsText("New from Clipboard"), .enabled = false },
        };
        panel.palette_menu = try own.addPopUp(menu, .{ .font = font, .items = &commands, .title = wingsText("Palette") }, .init(panel, onPaletteMenu));

        own.adding_to = onPage(.list);
        var lists = [_]ui.PopUp.Item{.{ .text = wingsText("X11-Colors") }};
        _ = try own.addPopUp(names, .{ .font = font, .items = &lists }, null);
        var list: ui.List = .init(font);
        list.painter = .{ .context = @ptrCast(panel), .call = paintColor };
        for (x11colors.all) |color| try list.append(color.name);
        panel.list = try own.addList(contents, list, .init(panel, onColor));
        // They have never done anything
        inline for (&panel.list_menus, .{ forWings("Color"), forWings("List") }, .{ forWings("Add..."), forWings("New...") }, .{ 0, 97 }) |*button, title, first, x| {
            var items = [_]ui.PopUp.Item{
                .{ .text = wingsText(first), .enabled = false },
                .{ .text = wingsText("Rename..."), .enabled = false },
                .{ .text = wingsText("Remove"), .enabled = false },
            };
            button.* = try own.addPopUp(.{ .x = 5 + x, .y = 216, .w = 89, .h = 20 }, .{ .font = font, .items = &items, .title = wingsText(title) }, null);
        }
        own.adding_to = null;
    }

    fn onPage(mode: Mode) ui.Pages {
        return ui.onPage(@backingInt(mode));
    }

    fn colorFrom(rgb: [3]u8) render.Color {
        return .{ .red = rgb[0], .green = rgb[1], .blue = rgb[2], .alpha = 255 };
    }

    fn cut(file: ?*c.RImage, mode: Mode) ?*render.Image {
        return host_zig.Host.cutImage(file orelse return null, pictures.get(mode), null);
    }

    fn copyOf(image: ?*render.Image) error{OutOfMemory}!?*render.Image {
        return if (image) |one| try one.clone() else null;
    }

    /// Above the sliders. Returns the second one.
    fn addLimits(panel: *ColorPanel, max: []const u8) error{OutOfMemory}!*ui.Widget {
        const own = &panel.host.panel;
        const font = panel.host.fontOfSize(8);
        _ = try own.addLabel(.{ .x = sliders_x + 2, .y = sliders_y + 2, .w = 20, .h = 10 }, .{ .text = "0", .font = font, .color = ui.colors.dark_gray });
        return own.addLabel(.{ .x = sliders_x + 104, .y = sliders_y + 2, .w = 40, .h = 10 }, .{ .text = max, .font = font, .alignment = .right, .color = ui.colors.dark_gray });
    }

    fn addChannel(panel: *ColorPanel, row: usize, max: i32, on_slider: ui.Action, on_field: ui.Action) error{OutOfMemory}!Channel {
        const own = &panel.host.panel;
        const y = sliders_y + 22 * @as(i32, @intCast(row));
        const slider = try own.addSlider(.{ .x = sliders_x + 2, .y = y + 14, .w = slider_w, .h = slider_h }, .{ .min = 0, .max = max, .value = 0, .knob = 8 }, on_slider);
        const field = try own.addField(.{ .x = sliders_x + 146, .y = y + 13, .w = 40, .h = 18 }, panel.host.font, "", true);
        field.on_finished = on_field;
        return .{ .slider = slider, .field = field };
    }

    /// For a slider, with its name on it.
    fn gradient(panel: *ColorPanel, from: render.Color, to: render.Color, name: [:0]const u8, color: render.Color) error{OutOfMemory}!*render.Image {
        const image = textures.gradient(slider_w, slider_h, textures.colorOf(from), textures.colorOf(to), .horizontal);
        panel.writeName(image, name, color);
        return image;
    }

    fn writeName(panel: *ColorPanel, image: *render.Image, name: [:0]const u8, color: render.Color) void {
        const canvas: render.Canvas = .init(image);
        canvas.text(panel.host.fontOfSize(12), 2, 0, wingsText(name), color);
    }

    // The color

    fn connect(panel: *ColorPanel, new: ?*Well) void {
        if (panel.connected == new) return;
        if (panel.connected) |old| {
            old.setActive(false);
            old.host.update();
        }
        if (new) |well| well.setActive(true);
        panel.connected = new;
    }

    fn onDrop(panel: *ColorPanel) void {
        panel.setColor(panel.own.color);
        panel.send();
    }

    /// For what does not come from the panel itself.
    fn setColor(panel: *ColorPanel, color: render.Color) void {
        panel.own.setColor(color);
        panel.chosen.setRgb(color);
        if (panel.last_changed == panel.mode) panel.last_changed = null;
        panel.setMode(panel.mode);
    }

    /// After the user has chosen another one here.
    fn useChosen(panel: *ColorPanel, mode: Mode) void {
        panel.last_changed = mode;
        panel.own.setColor(panel.chosen.rgb);
        if (!panel.dragging) panel.send();
    }

    fn send(panel: *ColorPanel) void {
        if (panel.connected) |well| well.receive(panel.own.color);
    }

    fn chooseRgb(panel: *ColorPanel, mode: Mode, rgb: render.Color) void {
        panel.chosen.setRgb(rgb);
        panel.useChosen(mode);
    }

    fn setMode(panel: *ColorPanel, mode: Mode) void {
        panel.mode = mode;
        panel.host.panel.showPage(@backingInt(mode));
        panel.mode_buttons[
            switch (mode) {
                .wheel => 0,
                .gray, .rgb, .cmyk, .hsb => 1,
                .palette => 2,
                .list => 3,
            }
        ].select();
        if (mode.isSliders()) {
            panel.sliders_mode = mode;
            const i = std.mem.findScalar(Mode, &slider_modes, mode).?;
            panel.slider_buttons[i].select();
            panel.mode_buttons[1].setButtonImage(copyOf(panel.slider_images[i]) catch common.oom());
        }
        if (panel.last_changed != mode) panel.showColor();
    }

    /// In the way of the current mode.
    fn showColor(panel: *ColorPanel) void {
        switch (panel.mode) {
            .wheel => panel.showInWheel(),
            .gray => panel.showInGray(),
            .rgb => panel.showInRgb(),
            .cmyk => panel.showInCmyk(),
            .hsb => panel.showInHsb(),
            .palette, .list => {},
        }
    }

    fn onMode(panel: *ColorPanel, button: *ui.Widget) void {
        const i = std.mem.findScalar(*ui.Widget, &panel.mode_buttons, button).?;
        panel.setMode(([_]Mode{ .wheel, panel.sliders_mode, .palette, .list })[i]);
    }

    fn onSliderMode(panel: *ColorPanel, button: *ui.Widget) void {
        panel.setMode(slider_modes[std.mem.findScalar(*ui.Widget, &panel.slider_buttons, button).?]);
    }

    fn onMagnify(panel: *ColorPanel, button: *ui.Widget) void {
        panel.host.update();
        panel.begin();
        defer panel.end();
        if (magnifier.takeColor(&panel.host, &panel.closing)) |color| panel.chooseRgb(panel.mode, color);
        panel.showColor();
        panel.last_changed = panel.mode;
        button.setSelected(false);
    }

    /// Where the color is.
    fn paintMark(canvas: render.Canvas, x: i32, y: i32) void {
        canvas.fill(.{ .x = x - 2, .y = y - 2, .w = 4, .h = 4 }, ui.colors.black);
        canvas.fill(.{ .x = x - 1, .y = y - 1, .w = 2, .h = 2 }, ui.colors.white);
    }

    fn of(context: *anyopaque) *ColorPanel {
        return @ptrCast(@alignCast(context));
    }

    /// The well gets the color only now.
    fn finishDrag(context: *anyopaque, _: *ui.Widget, _: ui.Event.Point) void {
        const panel = of(context);
        if (!panel.dragging) return;
        panel.dragging = false;
        panel.send();
    }

    // The wheel

    fn paintWheel(context: *anyopaque, canvas: render.Canvas, place: Rect) void {
        const panel = of(context);
        panel.wheel.paint(canvas, place);
        paintMark(canvas.clipped(place), place.x + panel.wheel_point.x, place.y + panel.wheel_point.y);
    }

    fn showInWheel(panel: *ColorPanel) void {
        panel.chosen.findHsv();
        var hsv = panel.chosen.hsv;
        panel.wheel_brightness.kind.slider.set(255 - @as(i32, hsv.value));
        panel.wheel_point = Wheel.find(hsv.hue, hsv.saturation);
        panel.wheel.setBrightness(hsv.value);
        hsv.value = 255;
        panel.showBrightness(Chosen.fromHsv(hsv));
        panel.wheel_view.paint();
    }

    /// The slider goes from this one to black.
    fn showBrightness(panel: *ColorPanel, top: render.Color) void {
        panel.wheel_brightness.setImage(textures.gradient(16, 153, textures.colorOf(top), textures.colorOf(ui.colors.black), .vertical));
    }

    fn pressWheel(context: *anyopaque, widget: *ui.Widget, at: ui.Event.Point) void {
        const panel = of(context);
        const point: Point = .{ .x = at.x - widget.place.x, .y = at.y - widget.place.y };
        if (!panel.wheel.contains(point)) return;
        panel.dragging = true;
        panel.chooseInWheel(point);
    }

    fn dragWheel(context: *anyopaque, widget: *ui.Widget, at: ui.Event.Point) void {
        const panel = of(context);
        if (!panel.dragging) return;
        const point: Point = .{ .x = at.x - widget.place.x, .y = at.y - widget.place.y };
        if (panel.wheel.contains(point)) return panel.chooseInWheel(point);
        // The nearest one at the edge
        const hue = Wheel.hueTowards(point);
        panel.chosen.setHsv(.{ .hue = hue, .saturation = 255, .value = @intCast(255 - panel.wheel_brightness.kind.slider.value) });
        panel.wheel_point = Wheel.find(hue, 255);
        panel.useChosen(.wheel);
        panel.showBrightness(panel.chosen.rgb);
        widget.paint();
    }

    fn chooseInWheel(panel: *ColorPanel, point: Point) void {
        panel.wheel_point = point;
        panel.chooseRgb(.wheel, panel.wheel.colorAt(point));
        panel.showBrightness(panel.wheel.brightestAt(point));
        panel.wheel_view.paint();
    }

    fn onWheelBrightness(panel: *ColorPanel, slider: *ui.Widget) void {
        const value: u8 = @intCast(255 - slider.kind.slider.value);
        panel.wheel.setBrightness(value);
        panel.chosen.findHsv();
        var hsv = panel.chosen.hsv;
        hsv.value = value;
        panel.chosen.setHsv(hsv);
        panel.useChosen(.wheel);
        panel.wheel_view.paint();
    }

    // Gray

    fn grayOf(shade: i32) render.Color {
        const value: u8 = @intCast(shade);
        return .{ .red = value, .green = value, .blue = value, .alpha = 255 };
    }

    fn showInGray(panel: *ColorPanel) void {
        panel.chosen.findHsv();
        panel.gray.set(percents(panel.chosen.hsv.value), .decimal);
    }

    fn percents(value: u8) i32 {
        return round(@as(f64, @floatFromInt(value)) / 2.55);
    }

    fn onGraySlider(panel: *ColorPanel, _: *ui.Widget) void {
        const value = panel.gray.value();
        panel.gray.write(value, .decimal);
        panel.chooseRgb(.gray, grayOf(round(2.55 * @as(f64, @floatFromInt(value)))));
    }

    fn onGrayField(panel: *ColorPanel, _: *ui.Widget) void {
        panel.gray.accept(.decimal);
        panel.chooseRgb(.gray, grayOf(round(255.0 * @as(f64, @floatFromInt(panel.gray.value())) / 100.0)));
    }

    fn onGrayPreset(panel: *ColorPanel, button: *ui.Widget) void {
        const i: f64 = @floatFromInt(std.mem.findScalar(*ui.Widget, &panel.gray_presets, button).?);
        panel.gray.set(round(100.0 * i / 6.0), .decimal);
        panel.chooseRgb(.gray, grayOf(round(255.0 * i / 6.0)));
    }

    // Red, green and blue

    fn showInRgb(panel: *ColorPanel) void {
        for (panel.rgb, panel.chosen.rgb.rgb()) |channel, value| channel.set(value, panel.rgb_base);
    }

    fn onRgbSlider(panel: *ColorPanel, _: *ui.Widget) void {
        for (panel.rgb) |channel| channel.write(channel.value(), panel.rgb_base);
        panel.useRgbSliders();
    }

    fn onRgbField(panel: *ColorPanel, _: *ui.Widget) void {
        for (panel.rgb) |channel| channel.accept(panel.rgb_base);
        panel.useRgbSliders();
    }

    fn useRgbSliders(panel: *ColorPanel) void {
        var rgb: [3]u8 = undefined;
        for (&rgb, panel.rgb) |*value, channel| value.* = @intCast(channel.value());
        panel.chooseRgb(.rgb, colorFrom(rgb));
    }

    fn onBase(panel: *ColorPanel, _: *ui.Widget) void {
        const new: Base = if (panel.rgb_hexadecimal.isSelected()) .hexadecimal else .decimal;
        if (new == panel.rgb_base) return;
        panel.rgb_max.setLabel(if (new == .hexadecimal) "FF" else "255");
        for (panel.rgb) |channel| channel.write(channel.typed(panel.rgb_base), new);
        panel.rgb_base = new;
    }

    // Cyan, magenta, yellow and black

    fn showInCmyk(panel: *ColorPanel) void {
        for (panel.cmyk[0..3], panel.chosen.rgb.rgb()) |channel, value| channel.set(percents(255 - value), .decimal);
        panel.cmyk[3].set(0, .decimal);
    }

    fn onCmykSlider(panel: *ColorPanel, _: *ui.Widget) void {
        for (panel.cmyk) |channel| channel.write(channel.value(), .decimal);
        panel.useCmykSliders();
    }

    fn onCmykField(panel: *ColorPanel, _: *ui.Widget) void {
        for (panel.cmyk) |channel| channel.accept(.decimal);
        panel.useCmykSliders();
    }

    fn useCmykSliders(panel: *ColorPanel) void {
        const scale = 2.55 * (1.0 - @as(f64, @floatFromInt(panel.cmyk[3].value())) / 100.0);
        var rgb: [3]u8 = undefined;
        for (&rgb, panel.cmyk[0..3]) |*value, channel| value.* = @intCast(round((100.0 - @as(f64, @floatFromInt(channel.value()))) * scale));
        panel.chooseRgb(.cmyk, colorFrom(rgb));
    }

    // Hue, saturation and brightness

    fn showInHsb(panel: *ColorPanel) void {
        panel.chosen.findHsv();
        const hsv = panel.chosen.hsv;
        panel.hsb[0].set(hsv.hue, .decimal);
        panel.hsb[1].set(percents(hsv.saturation), .decimal);
        panel.hsb[2].set(percents(hsv.value), .decimal);
        panel.showHsbImages(null);
    }

    fn onHsbSlider(panel: *ColorPanel, slider: *ui.Widget) void {
        for (panel.hsb) |channel| channel.write(channel.value(), .decimal);
        panel.useHsbSliders();
        panel.showHsbImages(slider);
    }

    fn onHsbField(panel: *ColorPanel, _: *ui.Widget) void {
        for (panel.hsb) |channel| channel.accept(.decimal);
        panel.useHsbSliders();
        panel.showHsbImages(null);
    }

    fn useHsbSliders(panel: *ColorPanel) void {
        panel.chosen.setHsv(.{
            .hue = @intCast(panel.hsb[0].value()),
            .saturation = bytes(panel.hsb[1].value()),
            .value = bytes(panel.hsb[2].value()),
        });
        panel.useChosen(.hsb);
    }

    /// From percents.
    fn bytes(value: i32) u8 {
        return @intFromFloat(@as(f64, @floatFromInt(value)) * 2.55);
    }

    /// What each slider would choose, except this one, which has not changed that.
    fn showHsbImages(panel: *ColorPanel, moved: ?*ui.Widget) void {
        const hsv = panel.chosen.hsv;
        const color = if (hsv.value < 128) ui.colors.white else ui.colors.black;
        if (panel.hsb[0].slider != moved) {
            var hues: [7]c.RColor = undefined;
            for (&hues, 0..) |*rgb, i| rgb.* = textures.colorOf(Chosen.fromHsv(.{ .hue = @intCast(60 * i), .saturation = hsv.saturation, .value = hsv.value }));
            const image = textures.multiGradient(slider_w, slider_h, &hues, .horizontal);
            panel.writeName(image, forWings("Hue"), color);
            panel.hsb[0].slider.setImage(image);
        }
        if (panel.hsb[1].slider != moved) {
            const from = Chosen.fromHsv(.{ .hue = hsv.hue, .saturation = 0, .value = hsv.value });
            const to = Chosen.fromHsv(.{ .hue = hsv.hue, .saturation = 255, .value = hsv.value });
            panel.hsb[1].slider.setImage(panel.gradient(from, to, forWings("Saturation"), color) catch common.oom());
        }
        if (panel.hsb[2].slider != moved) {
            const to = Chosen.fromHsv(.{ .hue = hsv.hue, .saturation = hsv.saturation, .value = 255 });
            panel.hsb[2].slider.setImage(panel.gradient(ui.colors.black, to, forWings("Brightness"), ui.colors.white) catch common.oom());
        }
    }

    // The palettes

    fn paintPalette(context: *anyopaque, canvas: render.Canvas, place: Rect) void {
        const panel = of(context);
        ui.drawRelief(canvas, place, .sunken);
        const r = paletteIn(place);
        canvas.draw(panel.palette.scaled, r.x, r.y);
        paintMark(canvas.clipped(r), r.x + panel.palette_point.x, r.y + panel.palette_point.y);
    }

    /// Without the edge.
    fn paletteIn(place: Rect) Rect {
        return .{ .x = place.x + 2, .y = place.y + 2, .w = Palette.w, .h = Palette.h };
    }

    fn pressPalette(context: *anyopaque, widget: *ui.Widget, at: ui.Event.Point) void {
        const panel = of(context);
        const r = paletteIn(widget.place);
        const point: Point = .{ .x = at.x - r.x, .y = at.y - r.y };
        if (!Palette.contains(point)) return;
        panel.dragging = true;
        panel.chooseInPalette(point);
    }

    fn dragPalette(context: *anyopaque, widget: *ui.Widget, at: ui.Event.Point) void {
        const panel = of(context);
        if (!panel.dragging) return;
        const r = paletteIn(widget.place);
        const point: Point = .{ .x = at.x - r.x, .y = at.y - r.y };
        panel.chooseInPalette(if (Palette.contains(point)) point else Palette.nearest(point));
    }

    fn chooseInPalette(panel: *ColorPanel, point: Point) void {
        panel.palette_point = point;
        panel.chooseRgb(.palette, panel.palette.colorAt(point));
        panel.palette_view.paint();
    }

    fn setPalette(panel: *ColorPanel, new: Palette) void {
        panel.palette.deinit();
        panel.palette = new;
        panel.palette_view.paint();
    }

    /// Returns false if there cannot be any.
    fn readPalettes(panel: *ColorPanel) error{OutOfMemory}!bool {
        if (c.wmkdirhier(panel.directory) == 0) {
            common.failure(@src(), wingsText("Color Panel: Could not create directory %s needed to store configurations"), .{panel.directory.ptr});
            for ([_]*ui.Widget{panel.palette_menu} ++ panel.list_menus) |menu| menu.setEnabled(false);
            return false;
        }
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const names = palettes.list(arena.allocator(), panel.directory) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Unreadable => {
                common.warning(@src(), "%s: %s", .{ wingsText("Color Panel: Could not find file").ptr, panel.directory.ptr });
                return true;
            },
        };
        for (names) |name| {
            const path = try panel.pathOf(name);
            defer gpa.free(path);
            try panel.palette_names.insertItem(panel.countPalettes(), .{ .text = name, .enabled = c.access(path, c.R_OK) == 0 });
        }
        return true;
    }

    fn countPalettes(panel: *const ColorPanel) usize {
        return panel.palette_names.kind.popup.items.len;
    }

    fn nameOfPalette(panel: *const ColorPanel, number: usize) []const u8 {
        return panel.palette_names.kind.popup.items[number].text;
    }

    /// The caller has to free it.
    fn pathOf(panel: *const ColorPanel, name: []const u8) error{OutOfMemory}![:0]u8 {
        return std.mem.concatWithSentinel(gpa, u8, &.{ panel.directory, name }, 0);
    }

    fn onPalette(panel: *ColorPanel, _: *ui.Widget) void {
        panel.loadPalette() catch common.oom();
    }

    /// The one that is chosen, or the first one before it that still exists.
    fn loadPalette(panel: *ColorPanel) error{OutOfMemory}!void {
        while (panel.palette_names.choice() != panel.palette_number) {
            const number = panel.palette_names.choice();
            if (number == 0) {
                panel.setPalette(try .spectrum());
                panel.allowChanges(false);
            } else {
                const path = try panel.pathOf(panel.nameOfPalette(number));
                defer gpa.free(path);
                if (c.access(path, c.F_OK) != 0) {
                    panel.palette_names.choose(number - 1);
                    panel.palette_names.removeItem(number);
                    if (panel.palette_number > number) panel.palette_number -= 1;
                    continue;
                }
                const new = Palette.load(panel.host.context, path) orelse {
                    // After another one was removed there is none to go back to
                    if (panel.palette_number >= panel.countPalettes()) {
                        panel.palette_names.choose(number - 1);
                    } else {
                        panel.palette_names.choose(panel.palette_number);
                        panel.complain(forWings("Invalid file format !"));
                    }
                    continue;
                };
                panel.setPalette(new);
                panel.allowChanges(c.access(path, c.W_OK) == 0);
            }
            panel.palette_number = number;
        }
    }

    fn allowChanges(panel: *ColorPanel, allowed: bool) void {
        for ([_]MenuItem{ .rename, .remove }) |item| panel.palette_menu.enableItem(@backingInt(item), allowed);
    }

    fn onPaletteMenu(panel: *ColorPanel, menu: *ui.Widget) void {
        panel.begin();
        defer panel.end();
        (switch (std.enums.values(MenuItem)[menu.choice()]) {
            .new => panel.addPalette(),
            .rename => panel.renamePalette(),
            .remove => panel.removePalette(),
            .copy, .paste => {},
        }) catch common.oom();
    }

    fn addPalette(panel: *ColorPanel) error{OutOfMemory}!void {
        const start = panel.last_directory orelse std.mem.span(@as([*:0]const u8, c.wgethomedir()));
        const source = try filepanel.choose(panel.host.screen, panel.window, .{ .title = wingsText("Open Palette"), .path = start, .directories = false }) orelse return;
        defer gpa.free(source);
        const base = std.fs.path.basename(source);
        const directory = try gpa.dupe(u8, source[0 .. source.len - base.len]);
        if (panel.last_directory) |old| gpa.free(old);
        panel.last_directory = directory;

        var name = try gpa.dupeSentinel(u8, base, 0);
        defer gpa.free(name);
        var path = try panel.pathOf(name);
        defer gpa.free(path);
        while (c.access(path, c.F_OK) == 0) {
            const next = try palettes.nextName(name);
            gpa.free(name);
            name = next;
            const next_path = try panel.pathOf(name);
            gpa.free(path);
            path = next_path;
        }

        const is_copied = c.wcopy_file(panel.directory, source, name) == 0;
        const new = (if (is_copied) Palette.load(panel.host.context, path) else null) orelse {
            const failed = c.remove(path) != 0 and is_copied;
            panel.complain(forWings("Invalid file format !"));
            if (failed) {
                common.failure(@src(), wingsText("can't remove file %s"), .{path.ptr});
                panel.complain(forWings("Couldn't remove file from Configuration Directory !"));
            }
            return;
        };
        panel.setPalette(new);
        panel.allowChanges(true);
        panel.palette_number = panel.countPalettes();
        try panel.palette_names.insertItem(panel.palette_number, .{ .text = name });
        panel.palette_names.choose(panel.palette_number);
    }

    fn renamePalette(panel: *ColorPanel) error{OutOfMemory}!void {
        const screen = panel.host.screen;
        const names = panel.palette_names;
        const old = panel.nameOfPalette(names.choice());
        const new = try alert.askText(screen, panel.window, wingsText("Rename"), wingsText("Rename palette to:"), old) orelse return;
        defer gpa.free(new);
        if (std.mem.eql(u8, new, old)) return;
        const from = try panel.pathOf(old);
        defer gpa.free(from);
        const to = try panel.pathOf(new);
        defer gpa.free(to);

        if (c.access(to, c.F_OK) == 0) {
            const question = wingsText("Palette already exists !\n\nOverwrite ?");
            if (alert.ask(screen, panel.window, wingsText("Warning"), question, .{ wingsText("No"), wingsText("Yes"), null }) != .alternate) return;
            _ = c.remove(to);
            for (1..panel.countPalettes()) |i| if (std.mem.eql(u8, panel.nameOfPalette(i), new)) {
                names.removeItem(i);
                break;
            };
            panel.palette_number = names.choice();
        }
        if (c.rename(from, to) != 0) {
            const old_name = try gpa.dupeSentinel(u8, old, 0);
            defer gpa.free(old_name);
            common.failure(@src(), wingsText("Couldn't rename palette %s to %s"), .{ old_name.ptr, new.ptr });
            return;
        }
        const number = names.choice();
        try names.insertItem(number, .{ .text = new });
        names.choose(number);
        names.removeItem(number + 1);
    }

    fn removePalette(panel: *ColorPanel) error{OutOfMemory}!void {
        const names = panel.palette_names;
        const number = names.choice();
        const name = panel.nameOfPalette(number);
        const question = try std.mem.concat(gpa, u8, &.{
            wingsText("This will permanently remove the palette "),
            name,
            wingsText(".\n\nAre you sure you want to remove this palette ?"),
        });
        defer gpa.free(question);
        if (alert.ask(panel.host.screen, panel.window, wingsText("Remove"), question, .{ wingsText("Yes"), wingsText("No"), null }) != .default) return;

        const path = try panel.pathOf(name);
        defer gpa.free(path);
        if (c.remove(path) != 0) {
            common.failure(@src(), wingsText("Couldn't remove palette %s"), .{path.ptr});
            return;
        }
        names.choose(number - 1);
        names.removeItem(number);
        // Not the one that is shown, even if it had the same number
        panel.palette_number = std.math.maxInt(usize);
        try panel.loadPalette();
    }

    // The list

    fn paintColor(context: *anyopaque, canvas: render.Canvas, place: Rect, row: usize, name: []const u8) void {
        const panel = of(context);
        canvas.fill(.{ .x = place.x, .y = place.y, .w = 15, .h = place.h }, colorOfRow(row));
        canvas.text(panel.host.fontOfSize(12), place.x + 18, place.y, name, ui.colors.black);
    }

    fn colorOfRow(row: usize) render.Color {
        return colorFrom(@as([3]u8, .{
            @truncate(x11colors.all[row].rgb >> 16),
            @truncate(x11colors.all[row].rgb >> 8),
            @truncate(x11colors.all[row].rgb),
        }));
    }

    fn onColor(panel: *ColorPanel, list: *ui.Widget) void {
        panel.chooseRgb(.list, colorOfRow(list.kind.list.selected orelse return));
    }
};
