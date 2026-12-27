//! The window in which a texture is created or changed.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const render = @import("render");
const textures = @import("textures.zig");
const ui = @import("ui");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const N_ = common.N_;
const Direction = textures.Direction;
const Image = render.Image;

/// In the order of the pop-up button. The panel has a page for each.
const Kind = enum {
    solid,
    gradient,
    simple_gradient,
    textured_gradient,
    image,

    fn pages(kinds: []const Kind) ui.Pages {
        var result: ui.Pages = .empty;
        for (kinds) |kind| result.set(@backingInt(kind));
        return result;
    }
};

const kind_texts = [_][:0]const u8{
    N_("Solid Color"),
    N_("Gradient Texture"),
    N_("Simple Gradient Texture"),
    N_("Textured Gradient"),
    N_("Image Texture"),
};

/// How an image fills the space.
const fits = [_]struct { type: [:0]const u8, text: [:0]const u8 }{
    .{ .type = "tpixmap", .text = N_("Tile") },
    .{ .type = "spixmap", .text = N_("Scale") },
    .{ .type = "cpixmap", .text = N_("Center") },
    .{ .type = "mpixmap", .text = N_("Maximize") },
    .{ .type = "fpixmap", .text = N_("Fill") },
};

const w = 325;
const h = 423;

pub const TexturePanel = struct {
    window: *c.WMWindow,
    host: *host_zig.Host,
    name: *ui.Widget,
    kind: *ui.Widget,
    default_color: *host_zig.Well,

    // The gradient with many colors
    list: *ui.Widget,
    colors: std.ArrayList(c.RColor) = .empty,
    /// All of them, as high as the rows of the list together.
    strip: ?*Image = null,
    hue: *ui.Widget,
    saturation: *ui.Widget,
    brightness: *ui.Widget,

    /// In the order of the enum.
    directions: [all_directions.len]*ui.Widget,

    // The gradients with two colors
    from: *host_zig.Well,
    to: *host_zig.Well,
    opacity: *ui.Widget,

    view: *ui.Widget,
    file_field: *ui.Widget,
    fit: *ui.Widget,
    image: ?*Image = null,
    /// The path of the image, or its name if it is in one of the directories.
    file: ?[:0]const u8 = null,
    /// The directories with images.
    paths: ?*c.WMPropList = null,

    ok: *ui.Widget,
    on_ok: Callback = .{},
    on_cancel: Callback = .{},

    const all_directions = std.enums.values(Direction);

    const Callback = struct {
        call: ?*const c.WMCallback = null,
        data: ?*anyopaque = null,

        fn run(callback: Callback) void {
            if (callback.call) |call| call(callback.data);
        }
    };

    pub fn create(owner: *c.WMWindow) error{OutOfMemory}!*TexturePanel {
        const window = c.WMCreatePanelWithStyleForWindow(owner, "texturePanel", c.WMTitledWindowMask | c.WMClosableWindowMask) orelse
            return error.OutOfMemory;
        c.WMResizeWidget(window, w, h);
        c.WMSetWindowTitle(window, tr("Texture Panel"));
        const texture = try gpa.create(TexturePanel);
        const host = try gpa.create(host_zig.Host);
        try host.initWindow(window);
        try texture.addWidgets(window, host);
        c.WMSetWindowCloseAction(window, onClose, texture);
        c.WMRealizeWidget(window);
        c.WMMapWidget(host.box);
        host.finish();
        try texture.changeColor(.hue);
        try texture.changeColor(.saturation);
        host.update();
        return texture;
    }

    fn addWidgets(texture: *TexturePanel, window: *c.WMWindow, host: *host_zig.Host) error{OutOfMemory}!void {
        const panel = &host.panel;
        const font = host.font;
        var kinds: [kind_texts.len]ui.PopUp.Item = undefined;
        for (&kinds, kind_texts) |*item, text| item.* = .{ .text = tr(text) };
        var fit_items: [fits.len]ui.PopUp.Item = undefined;
        for (&fit_items, fits) |*item, fit| item.* = .{ .text = tr(fit.text) };

        const name = try host.addFrame(.{ .x = 15, .y = 10, .w = 185, .h = 50 }, N_("Texture Name"));
        panel.adding_to = Kind.pages(&.{ .solid, .gradient, .image });
        const default_color = try host.addFrame(.{ .x = 210, .y = 10, .w = 100, .h = 75 }, N_("Default Color"));
        const default_well = try host.addWell(default_color.at(20, 20, 60, 45));

        panel.adding_to = Kind.pages(&.{.gradient});
        const colors = try host.addFrame(.{ .x = 15, .y = 95, .w = 295, .h = 205 }, N_("Gradient Colors"));
        _ = try panel.addButton(colors.at(10, 170, 64, 24), .{ .text = tr("Add"), .font = font }, .init(texture, onAdd));
        _ = try panel.addButton(colors.at(75, 170, 64, 24), .{ .text = tr("Delete"), .font = font }, .init(texture, onDelete));
        var color_list: ui.List = .init(font);
        color_list.painter = .{ .context = @ptrCast(texture), .call = paintColor };
        const list = try panel.addList(colors.at(10, 25, 130, 140), color_list, .init(texture, onColor));
        const hue = try panel.addSlider(colors.at(150, 100, 130, 16), .{ .min = 0, .max = 359, .value = 50, .knob = 8 }, .init(texture, onHue));
        const other: ui.Slider = .{ .min = 0, .max = 255, .value = 50, .knob = 8 };
        const saturation = try panel.addSlider(colors.at(150, 125, 130, 16), other, .init(texture, onSaturation));
        const brightness = try panel.addSlider(colors.at(150, 150, 130, 16), other, .init(texture, onBrightness));

        panel.adding_to = Kind.pages(&.{ .gradient, .simple_gradient, .textured_gradient });
        const direction_frame = try host.addFrame(.{ .x = 15, .y = 305, .w = 295, .h = 75 }, N_("Direction"));
        var buttons: [all_directions.len]*ui.Widget = undefined;
        for (&buttons, 0..) |*button, i| {
            button.* = try direction_frame.addPicture(direction_frame.at(10 + 92 * @as(i32, @intCast(i)), 20, 90, 40), 0, .{ .normal = null, .edge = .white }, null);
        }

        panel.adding_to = Kind.pages(&.{ .simple_gradient, .textured_gradient });
        const gradient = try host.addFrame(.{ .x = 210, .y = 10, .w = 100, .h = 135 }, N_("Gradient"));
        const from = try host.addWell(gradient.at(20, 25, 60, 45));
        const to = try host.addWell(gradient.at(20, 75, 60, 45));

        panel.adding_to = Kind.pages(&.{.textured_gradient});
        const opacity = try host.addFrame(.{ .x = 15, .y = 95, .w = 185, .h = 50 }, N_("Gradient Opacity"));
        const opacity_slider = try panel.addSlider(
            opacity.at(15, 20, 155, 18),
            .{ .min = 0, .max = 255, .value = 200, .continuous = false, .image = try paintPercents(host.fontOfSize(12)) },
            .init(texture, onOpacity),
        );

        panel.adding_to = Kind.pages(&.{ .textured_gradient, .image });
        const image = try host.addFrame(.{ .x = 15, .y = 150, .w = 295, .h = 150 }, N_("Image"));
        _ = try panel.addButton(image.at(190, 50, 90, 24), .{ .text = tr("Browse..."), .font = font }, .init(texture, onBrowse));
        const view = try panel.addView(image.at(15, 20, 165, 115));
        const file_field = try panel.addField(image.at(190, 25, 90, 20), font, "", true);
        const fit = try panel.addPopUp(image.at(190, 120, 90, 20), .{ .font = font, .items = &fit_items }, null);

        panel.adding_to = null;
        _ = try panel.addButton(.{ .x = 130, .y = 390, .w = 84, .h = 24 }, .{ .text = tr("Cancel"), .font = font }, .init(texture, onCancel));
        texture.* = .{
            .window = window,
            .host = host,
            .name = try panel.addField(name.at(12, 18, 160, 20), font, "", true),
            .kind = try panel.addPopUp(.{ .x = 15, .y = 65, .w = 185, .h = 20 }, .{ .font = font, .items = &kinds }, .init(texture, onKind)),
            .default_color = default_well,
            .list = list,
            .hue = hue,
            .saturation = saturation,
            .brightness = brightness,
            .directions = buttons,
            .from = from,
            .to = to,
            .opacity = opacity_slider,
            .view = view,
            .file_field = file_field,
            .fit = fit,
            .ok = try panel.addButton(.{ .x = 225, .y = 390, .w = 84, .h = 24 }, .{ .text = tr("OK"), .font = font }, .init(texture, onOk)),
        };
        from.onChange(texture, showDirections);
        to.onChange(texture, showDirections);
    }

    fn paintPercents(font: *render.Font) error{OutOfMemory}!*Image {
        const image = try Image.create(155, 18, .rgb);
        image.fill(ui.colors.dark_gray);
        const canvas: render.Canvas = .init(image);
        canvas.text(font, 2, 1, "0%", ui.colors.white);
        canvas.text(font, 153 - font.width("100%"), 1, "100%", ui.colors.white);
        return image;
    }

    // For the section

    pub fn show(texture: *TexturePanel) void {
        const display = texture.host.display;
        const screen = c.XDefaultScreen(display);
        c.WMSetWindowInitialPosition(
            texture.window,
            @divTrunc(c.XDisplayWidth(display, screen) - w, 2),
            @divTrunc(c.XDisplayHeight(display, screen) - h, 2),
        );
        c.WMMapWidget(texture.window);
    }

    pub fn hide(texture: *TexturePanel) void {
        c.WMUnmapWidget(texture.window);
    }

    /// Valid until the user changes it.
    pub fn nameText(texture: *const TexturePanel) []const u8 {
        return texture.name.text();
    }

    pub fn setName(texture: *TexturePanel, name: []const u8) error{OutOfMemory}!void {
        try texture.name.setText(name);
        texture.host.update();
    }

    /// It has to be complete.
    pub fn setTexture(texture: *TexturePanel, wanted: *c.WMPropList) error{OutOfMemory}!void {
        const kind = textures.textAt(wanted, 0).?;
        const ends_with = std.ascii.endsWithIgnoreCase;
        var direction: ?Direction = null;
        if (std.ascii.eqlIgnoreCase(kind, "solid")) {
            texture.kind.choose(@backingInt(Kind.solid));
            texture.setWell(texture.default_color, wanted, 1);
        } else if (ends_with(kind, "pixmap")) {
            texture.kind.choose(@backingInt(Kind.image));
            for (fits, 0..) |fit, i| if (std.ascii.eqlIgnoreCase(kind, fit.type)) texture.fit.choose(i);
            texture.setWell(texture.default_color, wanted, 2);
            try texture.setFile(kind, textures.textAt(wanted, 1).?);
        } else if (ends_with(kind, "gradient")) {
            const letter = kind[kind.len - "gradient".len - 1];
            direction = Direction.of(letter) orelse .diagonal;
            if (kind.len == "?gradient".len) {
                texture.kind.choose(@backingInt(Kind.simple_gradient));
                texture.setWell(texture.from, wanted, 1);
                texture.setWell(texture.to, wanted, 2);
            } else if (std.ascii.toLower(kind[0]) == 't') {
                texture.kind.choose(@backingInt(Kind.textured_gradient));
                const text = textures.textAt(wanted, 2).?;
                var end: [*c]u8 = null;
                const opacity = c.strtol(text, &end, 0);
                texture.opacity.setValue(if (end == @constCast(text.ptr)) 180 else std.math.lossyCast(i32, opacity));
                texture.setWell(texture.from, wanted, 3);
                texture.setWell(texture.to, wanted, 4);
                try texture.setFile(kind, textures.textAt(wanted, 1).?);
            } else {
                texture.kind.choose(@backingInt(Kind.gradient));
                texture.setWell(texture.default_color, wanted, 1);
                try texture.setColors(wanted);
            }
        }
        texture.showKind();
        if (direction) |chosen| {
            if (texture.currentKind() == .gradient) texture.showColors() else texture.showDirections();
            texture.directions[@backingInt(chosen)].select();
        }
        texture.host.update();
    }

    /// The caller has to release it.
    pub fn getTexture(texture: *const TexturePanel) *c.WMPropList {
        const default = describe(texture.default_color);
        defer c.wfree(default);
        const from = describe(texture.from);
        defer c.wfree(from);
        const to = describe(texture.to);
        defer c.wfree(to);
        switch (texture.currentKind()) {
            .solid => return textures.listOf(&.{ "solid", default }),
            .image => return textures.listOf(&.{ fits[texture.fit.choice()].type, texture.file.?, default }),
            .simple_gradient => return textures.listOf(&.{ texture.gradientType(.{ "vgradient", "hgradient", "dgradient" }), from, to }),
            .textured_gradient => {
                var buffer: [16]u8 = undefined;
                const opacity = std.fmt.bufPrintSentinel(&buffer, "{d}", .{texture.opacity.value()}, 0) catch unreachable;
                return textures.listOf(&.{ texture.gradientType(.{ "tvgradient", "thgradient", "tdgradient" }), texture.file.?, opacity, from, to });
            },
            .gradient => {
                const result = textures.listOf(&.{ texture.gradientType(.{ "mvgradient", "mhgradient", "mdgradient" }), default });
                for (texture.colors.items) |color| {
                    var buffer: [8]u8 = undefined;
                    textures.append(result, std.fmt.bufPrintSentinel(&buffer, "#{x:0>2}{x:0>2}{x:0>2}", .{ color.red, color.green, color.blue }, 0) catch unreachable);
                }
                return result;
            },
        }
    }

    /// The caller has to free it.
    fn describe(well: *const host_zig.Well) [*:0]u8 {
        return c.WMGetColorRGBDescription(well.color());
    }

    fn chosenDirection(texture: *const TexturePanel) ?Direction {
        for (texture.directions, all_directions) |button, which| if (button.isSelected()) return which;
        return null;
    }

    fn gradientType(texture: *const TexturePanel, types: [all_directions.len][:0]const u8) [:0]const u8 {
        return types[@backingInt(texture.chosenDirection() orelse .horizontal)];
    }

    fn setWell(texture: *TexturePanel, well: *host_zig.Well, array: *c.WMPropList, index: usize) void {
        const screen = texture.host.screen;
        const color = c.WMCreateNamedColor(screen, textures.textAt(array, index) orelse "black", c.False) orelse c.WMBlackColor(screen).?;
        defer c.WMReleaseColor(color);
        well.setColor(color);
    }

    // What it shows

    fn currentKind(texture: *const TexturePanel) Kind {
        return @fromBackingInt(@as(u3, @intCast(texture.kind.choice())));
    }

    /// Of the kind that is chosen.
    fn showKind(texture: *TexturePanel) void {
        const kind = texture.currentKind();
        const panel = &texture.host.panel;
        if (panel.page != @backingInt(kind)) {
            panel.showPage(@backingInt(kind));
            switch (kind) {
                .solid => {},
                .gradient => texture.showColors(),
                .simple_gradient => texture.showDirections(),
                .textured_gradient, .image => texture.showImage(),
            }
        }
        texture.updateOk();
    }

    /// Only if the texture is complete.
    fn updateOk(texture: *TexturePanel) void {
        texture.ok.setEnabled(switch (texture.currentKind()) {
            .solid, .simple_gradient => true,
            .gradient => texture.colors.items.len > 1,
            .textured_gradient, .image => texture.image != null,
        });
    }

    /// The buttons for the directions, with the two colors.
    fn showDirections(texture: *TexturePanel) void {
        const from = textures.colorOf(texture.from.color());
        const to = textures.colorOf(texture.to.color());
        for (texture.directions, all_directions) |button, which| button.setButtonImage(textures.gradient(80, 30, from, to, which));
    }

    /// With all colors of the list.
    fn showColors(texture: *TexturePanel) void {
        if (texture.colors.items.len == 0) return;
        for (texture.directions, all_directions) |button, which| button.setButtonImage(textures.multiGradient(80, 30, texture.colors.items, which));
    }

    // The colors of the list

    fn setColors(texture: *TexturePanel, array: *c.WMPropList) error{OutOfMemory}!void {
        const list = &texture.list.kind.list;
        list.clear();
        texture.colors.clearRetainingCapacity();
        const host = texture.host;
        for (2..@intCast(c.WMGetPropListItemCount(array))) |i| {
            var color = std.mem.zeroes(c.XColor);
            _ = c.XParseColor(host.display, host.context.cmap, textures.textAt(array, i) orelse "black", &color);
            try texture.colors.append(gpa, .{ .red = @truncate(color.red >> 8), .green = @truncate(color.green >> 8), .blue = @truncate(color.blue >> 8), .alpha = 255 });
            try list.append("");
            try texture.showNumbers(i - 2);
        }
        try texture.changeColor(.hue);
    }

    fn showNumbers(texture: *TexturePanel, row: usize) error{OutOfMemory}!void {
        const color = texture.colors.items[row];
        var buffer: [8]u8 = undefined;
        const text = std.fmt.bufPrint(&buffer, "{x:0>2},{x:0>2},{x:0>2}", .{ color.red, color.green, color.blue }) catch unreachable;
        try texture.list.kind.list.replace(row, text);
    }

    fn slidersColor(texture: *const TexturePanel) c.RHSVColor {
        return .{
            .hue = @intCast(texture.hue.value()),
            .saturation = @intCast(texture.saturation.value()),
            .value = @intCast(texture.brightness.value()),
        };
    }

    fn setSliders(texture: *TexturePanel, row: usize) c.RHSVColor {
        var color: c.RHSVColor = undefined;
        c.RRGBtoHSV(&texture.colors.items[row], &color);
        texture.hue.setValue(color.hue);
        texture.saturation.setValue(color.saturation);
        texture.brightness.setValue(color.value);
        return color;
    }

    /// The color that is chosen gets the values of the sliders. This one was moved.
    fn changeColor(texture: *TexturePanel, moved: enum { hue, saturation, brightness }) error{OutOfMemory}!void {
        const list = &texture.list.kind.list;
        const colors = texture.colors.items;
        var color = texture.slidersColor();
        if (list.selected == null and colors.len > 0) {
            list.selected = 0;
            color = texture.setSliders(0);
        }
        if (list.selected) |row| {
            c.RHSVtoRGB(&color, &colors[row]);
            try texture.showNumbers(row);
        }

        const font = texture.host.fontOfSize(12);
        texture.hue.setImage(try paintHues(font, color));
        if (moved != .saturation) texture.saturation.setImage(try paintRange(font, color, .saturation));
        if (moved != .brightness) texture.brightness.setImage(try paintRange(font, color, .brightness));

        if (colors.len > 0) {
            if (texture.strip) |old| old.release();
            texture.strip = textures.multiGradient(30, @as(i32, @intCast(colors.len)) * list.row_h, colors, .vertical);
            texture.showColors();
        }
        texture.list.paint();
    }

    const slider_w = 130;
    const slider_h = 16;

    fn paintHues(font: *render.Font, color: c.RHSVColor) error{OutOfMemory}!*Image {
        var colors: [7]c.RColor = undefined;
        for (&colors, 0..) |*rgb, i| {
            var other = color;
            other.hue = @intCast(60 * i);
            c.RHSVtoRGB(&other, rgb);
        }
        const image = textures.multiGradient(slider_w, slider_h, &colors, .horizontal);
        return paintLabel(image, font, tr("Hue"), color.value < 128);
    }

    fn paintRange(font: *render.Font, color: c.RHSVColor, which: enum { saturation, brightness }) error{OutOfMemory}!*Image {
        var ends: [2]c.RColor = undefined;
        for (&ends, [_]u8{ 0, 255 }) |*rgb, value| {
            var other = color;
            if (which == .saturation) other.saturation = value else other.value = value;
            c.RHSVtoRGB(&other, rgb);
        }
        const image = textures.gradient(slider_w, slider_h, ends[0], ends[1], .horizontal);
        return if (which == .saturation)
            paintLabel(image, font, tr("Saturation"), color.value < 128)
        else
            paintLabel(image, font, tr("Brightness"), true);
    }

    fn paintLabel(image: *Image, font: *render.Font, text: []const u8, is_dark: bool) *Image {
        const color = if (is_dark) ui.colors.white else ui.colors.black;
        render.Canvas.init(image).text(font, 2, @divTrunc(slider_h - font.height, 2) - 1, text, color);
        return image;
    }

    fn paintColor(context: *anyopaque, canvas: render.Canvas, place: render.Rect, row: usize, text: []const u8) void {
        const texture: *TexturePanel = @ptrCast(@alignCast(context));
        if (texture.strip) |strip| {
            const part: render.Rect = .{ .x = place.x + 5, .y = place.y, .w = strip.width, .h = place.h };
            canvas.clipped(part).copy(strip, part.x, part.y - @as(i32, @intCast(row)) * place.h);
        }
        canvas.text(texture.host.fontOfSize(12), place.x + 40, place.y + 1, text, ui.colors.black);
    }

    // The image

    /// It becomes an absolute path if it is found.
    fn setFile(texture: *TexturePanel, kind: [:0]const u8, name: [:0]const u8) error{OutOfMemory}!void {
        if (texture.image) |old| old.release();
        texture.image = null;
        texture.view.setImage(null);
        try texture.file_field.setText(name);
        const path = c.wfindfileinarray(texture.paths, name);
        defer if (path != null) c.wfree(path);
        const old = texture.file;
        texture.file = try gpa.dupeSentinel(u8, if (path != null) std.mem.span(@as([*:0]const u8, path)) else name, 0);
        if (old) |text| gpa.free(text);
        if (path == null) {
            common.warning(@src(), tr("could not find file '%s' for texture type %s"), .{ name.ptr, kind.ptr });
            return;
        }
        texture.loadImage(texture.file.?);
    }

    fn loadImage(texture: *TexturePanel, path: [:0]const u8) void {
        const image = c.RLoadImage(texture.host.context, path, 0) orelse {
            const reason: [*:0]const u8 = c.RMessageForError(c.RErrorCode);
            const message = std.fmt.allocPrintSentinel(gpa, "{s}{s}", .{ tr("Could not load the selected file: "), reason }, 0) catch common.oom();
            defer gpa.free(message);
            texture.alert(message);
            texture.updateOk();
            return;
        };
        if (texture.image) |old| old.release();
        texture.image = @ptrCast(image);
        texture.ok.setEnabled(true);
        texture.showImage();
    }

    fn alert(texture: *TexturePanel, message: [:0]const u8) void {
        _ = c.WMRunAlertPanel(texture.host.screen, texture.window, tr("Error"), message, tr("OK"), null, null);
    }

    /// With the gradient on it, if there is one.
    fn showImage(texture: *TexturePanel) void {
        const image = texture.image orelse return;
        if (texture.currentKind() == .image) {
            const copy = textures.made(c.RCloneImage(@ptrCast(image)));
            host_zig.Host.removeShades(copy);
            texture.view.setImage(copy);
            return;
        }
        const below = textures.made(if (image.width < 141 or image.height < 91)
            c.RMakeTiledImage(@ptrCast(image), 141, 91)
        else
            c.RCloneImage(@ptrCast(image)));
        const from = textures.colorOf(texture.from.color());
        const to = textures.colorOf(texture.to.color());
        const above = textures.gradient(below.width, below.height, from, to, texture.chosenDirection() orelse .diagonal);
        defer above.release();
        textures.combine(below, above, texture.opacity.value());
        host_zig.Host.removeShades(below);
        texture.view.setImage(below);
    }

    // What the user does

    fn onOk(texture: *TexturePanel, _: *ui.Widget) void {
        texture.on_ok.run();
    }

    fn onCancel(texture: *TexturePanel, _: *ui.Widget) void {
        texture.on_cancel.run();
    }

    fn onClose(_: ?*c.WMWidget, data: ?*anyopaque) callconv(.c) void {
        const texture: *TexturePanel = @ptrCast(@alignCast(data));
        texture.on_cancel.run();
    }

    fn onKind(texture: *TexturePanel, _: *ui.Widget) void {
        texture.showKind();
    }

    fn onAdd(texture: *TexturePanel, _: *ui.Widget) void {
        const list = &texture.list.kind.list;
        const row = if (list.selected) |selected| selected + 1 else 0;
        texture.colors.insert(gpa, row, std.mem.zeroes(c.RColor)) catch common.oom();
        list.insert(row, "") catch common.oom();
        list.selected = row;
        texture.changeColor(.hue) catch common.oom();
        texture.updateOk();
    }

    fn onColor(texture: *TexturePanel, _: *ui.Widget) void {
        _ = texture.setSliders(texture.list.kind.list.selected orelse return);
        texture.changeColor(.hue) catch common.oom();
    }

    fn onDelete(texture: *TexturePanel, _: *ui.Widget) void {
        const list = &texture.list.kind.list;
        const row = list.selected orelse return;
        _ = texture.colors.orderedRemove(row);
        list.remove(texture.list.place, row);
        list.selected = if (list.rows.items.len > 0) row -| 1 else null;
        texture.list.paint();
        texture.onColor(texture.list);
        texture.updateOk();
    }

    fn onHue(texture: *TexturePanel, _: *ui.Widget) void {
        texture.changeColor(.hue) catch common.oom();
    }

    fn onSaturation(texture: *TexturePanel, _: *ui.Widget) void {
        texture.changeColor(.saturation) catch common.oom();
    }

    fn onBrightness(texture: *TexturePanel, _: *ui.Widget) void {
        texture.changeColor(.brightness) catch common.oom();
    }

    fn onOpacity(texture: *TexturePanel, _: *ui.Widget) void {
        texture.showImage();
    }

    /// The last file that was chosen, as the file panel opens its directory again.
    var last_file: ?[:0]const u8 = null;

    fn onBrowse(texture: *TexturePanel, _: *ui.Widget) void {
        texture.browse() catch common.oom();
    }

    fn browse(texture: *TexturePanel) error{OutOfMemory}!void {
        const panel = c.WMGetOpenPanel(texture.host.screen);
        c.WMSetFilePanelCanChooseDirectories(panel, c.False);
        c.WMSetFilePanelCanChooseFiles(panel, c.True);
        const start: [*:0]const u8 = if (last_file) |path| path else c.wgethomedir();
        if (c.WMRunModalFilePanelForDirectory(panel, texture.window, @constCast(start), tr("Open Image"), null) == 0) return;
        const chosen = c.WMGetFilePanelFileName(panel) orelse return;
        defer c.wfree(chosen);
        const path = try gpa.dupeSentinel(u8, std.mem.span(chosen), 0);
        if (last_file) |old| gpa.free(old);
        last_file = path;

        if (c.RGetImageFileFormat(path) == null) return texture.alert(tr("The selected file does not contain a supported image."));
        texture.loadImage(path);
        // Only its name if that is enough to find it
        const name = std.fs.path.basename(path);
        const found = c.wfindfileinarray(texture.paths, path[path.len - name.len ..]);
        defer if (found != null) c.wfree(found);
        const is_found = found != null and std.mem.eql(u8, std.mem.span(@as([*:0]const u8, found)), path);
        const new = try gpa.dupeSentinel(u8, if (is_found) name else path, 0);
        if (texture.file) |old| gpa.free(old);
        texture.file = new;
        try texture.file_field.setText(new);
    }
};

// For Appearance.c

export fn CreateTexturePanel(owner: *c.WMWindow) *TexturePanel {
    return TexturePanel.create(owner) catch common.oom();
}

export fn ShowTexturePanel(texture: *TexturePanel) void {
    texture.show();
}

export fn HideTexturePanel(texture: *TexturePanel) void {
    texture.hide();
}

export fn SetTexturePanelTexture(texture: *TexturePanel, name: [*:0]const u8, wanted: ?*c.WMPropList) void {
    texture.setName(std.mem.span(name)) catch common.oom();
    if (wanted) |array| texture.setTexture(array) catch common.oom();
}

export fn GetTexturePanelTextureName(texture: *TexturePanel) [*:0]u8 {
    return gpa.dupeSentinel(u8, texture.nameText(), 0) catch common.oom();
}

export fn GetTexturePanelTexture(texture: *TexturePanel) *c.WMPropList {
    return texture.getTexture();
}

export fn SetTexturePanelOkAction(texture: *TexturePanel, call: *const c.WMCallback, data: ?*anyopaque) void {
    texture.on_ok = .{ .call = call, .data = data };
}

export fn SetTexturePanelCancelAction(texture: *TexturePanel, call: *const c.WMCallback, data: ?*anyopaque) void {
    texture.on_cancel = .{ .call = call, .data = data };
}

export fn SetTexturePanelPixmapPath(texture: *TexturePanel, array: ?*c.WMPropList) void {
    texture.paths = array;
}
