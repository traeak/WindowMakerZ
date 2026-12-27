//! The textures and colors of windows, menus and icons.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const preview_zig = @import("preview.zig");
const render = @import("render");
const settings = @import("settings.zig");
const texturepanel = @import("texturepanel.zig");
const textures = @import("textures.zig");
const ui = @import("ui");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const N_ = common.N_;
const Colored = preview_zig.Colored;
const MenuStyle = preview_zig.MenuStyle;
const Part = preview_zig.Part;
const Parts = preview_zig.Parts;
const Preview = preview_zig.Preview;
const Rect = render.Rect;
const Widget = ui.Widget;

export fn InitAppearance(parent: ?*anyopaque) *c.Panel {
    return host_zig.Section(Appearance).add(parent);
}

const PartOption = struct {
    setting: [:0]const u8,
    /// Of a texture with only this color.
    default: [:0]const u8,
    /// The name of its texture in the list.
    texture: [:0]const u8,
    label: [:0]const u8,
};

const part_options: std.enums.EnumArray(Part, PartOption) = .init(.{
    .focused = .{ .setting = "FTitleBack", .default = "black", .texture = N_("[Focused]"), .label = N_("Titlebar of Focused Window") },
    .unfocused = .{ .setting = "UTitleBack", .default = "gray", .texture = N_("[Unfocused]"), .label = N_("Titlebar of Unfocused Windows") },
    .owner = .{ .setting = "PTitleBack", .default = "#616161", .texture = N_("[Owner of Focused]"), .label = N_("Titlebar of Focused Window's Owner") },
    .resizebar = .{ .setting = "ResizebarBack", .default = "gray", .texture = N_("[Resizebar]"), .label = N_("Window Resizebar") },
    .menu_title = .{ .setting = "MenuTitleBack", .default = "black", .texture = N_("[Menu Title]"), .label = N_("Titlebar of Menus") },
    .menu_items = .{ .setting = "MenuTextBack", .default = "gray", .texture = N_("[Menu Item]"), .label = N_("Menu Items") },
    .icon = .{ .setting = "IconBack", .default = "gray", .texture = N_("[Icon]"), .label = N_("Icon Background") },
    .background = .{ .setting = "WorkspaceBack", .default = "black", .texture = N_("[Background]"), .label = N_("Workspace Background") },
});

const ColorOption = struct { setting: [:0]const u8, default: [:0]const u8, label: [:0]const u8 };

const color_options: std.enums.EnumArray(Colored, ColorOption) = .init(.{
    .focused_title = .{ .setting = "FTitleColor", .default = "white", .label = N_("Focused Window Title") },
    .unfocused_title = .{ .setting = "UTitleColor", .default = "black", .label = N_("Unfocused Window Title") },
    .owner_title = .{ .setting = "PTitleColor", .default = "white", .label = N_("Owner of Focused Window Title") },
    .menu_title = .{ .setting = "MenuTitleColor", .default = "white", .label = N_("Menu Title") },
    .item = .{ .setting = "MenuTextColor", .default = "black", .label = N_("Menu Item Text") },
    .disabled_item = .{ .setting = "MenuDisabledColor", .default = "#616161", .label = N_("Disabled Menu Item Text") },
    .highlight = .{ .setting = "HighlightColor", .default = "white", .label = N_("Menu Highlight Color") },
    .highlighted_item = .{ .setting = "HighlightTextColor", .default = "black", .label = N_("Highlighted Menu Text Color") },
    .focused_border = .{ .setting = "FrameFocusedBorderColor", .default = "black", .label = N_("Focused Window Border Color") },
    .border = .{ .setting = "FrameBorderColor", .default = "black", .label = N_("Window Border Color") },
    .selected_border = .{ .setting = "FrameSelectedBorderColor", .default = "white", .label = N_("Selected Window Border Color") },
    .icon_title = .{ .setting = "IconTitleColor", .default = "white", .label = N_("Miniwindow Title") },
    .icon_title_back = .{ .setting = "IconTitleBack", .default = "black", .label = N_("Miniwindow Title Back") },
    .clip_title = .{ .setting = "ClipTitleColor", .default = "black", .label = N_("Clip Title") },
    .collapsed_clip_title = .{ .setting = "CClipTitleColor", .default = "#454045", .label = N_("Collapsed Clip Title") },
});

const menu_styles: std.enums.EnumArray(MenuStyle, struct { value: [:0]const u8, icon: [:0]const u8 }) = .init(.{
    .normal = .{ .value = "normal", .icon = "msty1" },
    .single_texture = .{ .value = "singletexture", .icon = "msty2" },
    .flat = .{ .value = "flat", .icon = "msty3" },
});

const alignments: std.enums.EnumArray(ui.Align, struct { value: [:0]const u8, label: [:0]const u8 }) = .init(.{
    .left = .{ .value = "left", .label = N_("Left") },
    .center = .{ .value = "center", .label = N_("Center") },
    .right = .{ .value = "right", .label = N_("Right") },
});

/// To drag from, unless the user has others.
const sample_colors = [_][:0]const u8{
    "black",   "#292929", "#525252", "#848484",
    "#adadad", "#d6d6d6", "white",   "#d6d68c",
    "#d6a57b", "#8cd68c", "#8cd6ce", "#d68c8c",
    "#8c9cd6", "#bd86d6", "#d68cbd", "#d64a4a",
    "#4a5ad6", "#4ad6ce", "#4ad65a", "#ced64a",
    "#d6844a", "#8ad631", "#ce29c6", "#ce2973",
};

/// Every part has one for its setting, in the order of the enum. Those of the user are after them.
const Texture = struct {
    name: [:0]const u8,
    value: *c.WMPropList,
    /// The value, as the list shows it.
    text: [*:0]u8,
    image: *render.Image,
    /// Of the copy of the image. Only those of the user have one.
    file: ?[:0]const u8 = null,
    /// What shows it now.
    users: Parts = .empty,

    const w = 40;
    const h = 24;

    /// Takes the value and the file.
    fn create(context: *c.RContext, name: []const u8, value: *c.WMPropList, file: ?[:0]const u8, restored: ?*render.Image) error{OutOfMemory}!*Texture {
        const texture = try gpa.create(Texture);
        texture.* = .{
            .name = try gpa.dupeSentinel(u8, name, 0),
            .value = value,
            .text = c.WMGetPropListDescription(value, c.False),
            .image = restored orelse textures.draw(context, value, w, h, .none, file),
            .file = file,
        };
        return texture;
    }

    fn setName(texture: *Texture, name: []const u8) error{OutOfMemory}!void {
        const own = try gpa.dupeSentinel(u8, name, 0);
        gpa.free(texture.name);
        texture.name = own;
    }

    fn setValue(texture: *Texture, context: *c.RContext, value: *c.WMPropList) void {
        c.WMReleasePropList(texture.value);
        c.wfree(texture.text);
        texture.image.release();
        texture.value = value;
        texture.text = c.WMGetPropListDescription(value, c.False);
        texture.image = textures.draw(context, value, w, h, .none, texture.file);
    }

    /// Also its file.
    fn destroy(texture: *Texture) void {
        if (texture.file) |path| {
            if (c.remove(path) < 0 and std.c._errno().* != c.ENOENT) common.failure(@src(), tr("could not remove file %s"), .{path.ptr});
            gpa.free(path);
        }
        gpa.free(texture.name);
        c.WMReleasePropList(texture.value);
        c.wfree(texture.text);
        texture.image.release();
        gpa.destroy(texture);
    }
};

const Page = enum { texture, color, options };

const Appearance = struct {
    host: *host_zig.Host,
    preview: Preview,
    picture: *Widget,

    // The page for textures
    part: *Widget,
    list: *Widget,
    edit: *Widget,
    delete: *Widget,
    textures: std.ArrayList(*Texture) = .empty,
    /// The place in the list of the one that a part has.
    used: std.enums.EnumArray(Part, usize) = .initUndefined(),
    panel: *texturepanel.TexturePanel,
    /// What is in the panel, unless it is a new one.
    edited: ?*Texture = null,
    /// Where the files are.
    directory: [:0]const u8,
    led: *render.Image,
    /// Of those that another part has.
    dark_led: *render.Image,

    // The page for colors
    colored: *Widget,
    well: *host_zig.Well,
    samples: [sample_colors.len]*host_zig.Well,

    // The page for options
    menu_style: std.enums.EnumArray(MenuStyle, *Widget),
    alignment: std.enums.EnumArray(ui.Align, *Widget),

    page: Page = .texture,
    /// Where the hand is on the pages.
    hand_part: Part = .focused,
    hand_colored: Colored = .focused_title,

    pub const title = N_("Appearance Preferences");
    pub const description = N_("Background texture configuration for windows,\nmenus and icons.");
    pub const icon = "appearance";

    pub fn create(appearance: *Appearance, host: *host_zig.Host) error{OutOfMemory}!void {
        const panel = &host.panel;
        const font = host.font;
        const small = host.fontOfSize(10);
        const configuration: [*:0]const u8 = c.wuserconfigpath();
        const directory = try std.fmt.allocPrintSentinel(gpa, "{s}/Textures/", .{configuration}, 0);
        _ = c.wmkdirhier(directory);

        // The widget draws it at once
        const preview: Preview = try .init(host);
        appearance.preview = preview;
        const picture = try panel.addDrawing(
            .{ .x = 15, .y = 10, .w = 240, .h = 215 },
            .{ .context = @ptrCast(appearance), .paint = paintPreview, .press = onPreview },
        );
        const tabs = try panel.addTabs(.{ .x = 265, .y = 10, .w = 245, .h = 215 }, font, &.{ tr("Texture"), tr("Color"), tr("Options") });
        tabs.action = .init(appearance, onPage);
        const page = tabs.kind.tabs.inside(tabs.place);

        panel.adding_to = ui.onPage(@backingInt(Page.texture));
        var part_items: [part_options.values.len]ui.PopUp.Item = undefined;
        for (&part_items, part_options.values) |*item, option| item.* = .{ .text = tr(option.label) };
        const part = try panel.addPopUp(inside(page, 7, 7, 228, 20), .{ .font = font, .items = &part_items }, .init(appearance, onPart));
        var rows: ui.List = .init(font);
        rows.row_h = 35;
        rows.painter = .{ .context = @ptrCast(appearance), .call = paintTexture };
        const list = try panel.addList(inside(page, 70, 33, 165, 155), rows, .init(appearance, onTexture));
        list.on_double = .init(appearance, onUse);
        list.hint = tr("Double click in the texture you want to use\nfor the selected item.");

        const new = try panel.addButton(inside(page, 7, 33, 57, 39), command(host, small, N_("New"), "tnew"), .init(appearance, onNew));
        new.hint = tr("Create a new texture.");
        // Nobody has written it yet
        const extract = try panel.addButton(inside(page, 7, 72, 57, 39), command(host, small, N_("Extract..."), "textr"), null);
        extract.hint = tr("Extract texture(s) from a theme or a style file.");
        extract.setEnabled(false);
        const edit = try panel.addButton(inside(page, 7, 111, 57, 39), command(host, small, N_("Edit"), "tedit"), .init(appearance, onEdit));
        edit.hint = tr("Edit the highlighted texture.");
        const delete = try panel.addButton(inside(page, 7, 150, 57, 38), command(host, small, N_("Delete"), "tdel"), .init(appearance, onDelete));
        delete.hint = tr("Delete the highlighted texture.");

        panel.adding_to = ui.onPage(@backingInt(Page.color));
        var colored_items: [color_options.values.len]ui.PopUp.Item = undefined;
        for (&colored_items, color_options.values) |*item, option| item.* = .{ .text = tr(option.label) };
        const colored = try panel.addPopUp(inside(page, 7, 7, 228, 20), .{ .font = font, .items = &colored_items }, .init(appearance, onColored));
        const well = try host.addWell(inside(page, 30, 75, 65, 50));
        well.onChange(appearance, onColor);
        var samples: [sample_colors.len]*host_zig.Well = undefined;
        for (&samples, 0..) |*sample, i| {
            const n: i32 = @intCast(i);
            sample.* = try host.addWell(inside(page, 134 + 22 * @mod(n, 4), 45 + 22 * @divTrunc(n, 4), 22, 22));
            c.WSetColorWellBordered(sample.*.widget, c.False);
        }

        panel.adding_to = ui.onPage(@backingInt(Page.options));
        const style_frame = try host.addFrame(inside(page, 15, 10, 215, 85), N_("Menu Style"));
        var styles: std.enums.EnumArray(MenuStyle, *Widget) = .initUndefined();
        for (&styles.values, menu_styles.values, 0..) |*button, style, i| {
            const place = style_frame.at(15 + 65 * @as(i32, @intCast(i)), 20, 54, 54);
            button.* = try style_frame.addPicture(place, 1, .{ .normal = host.loadImage(style.icon), .edge = .white }, .init(appearance, onMenuStyle));
        }
        const alignment_frame = try host.addFrame(inside(page, 15, 100, 110, 80), N_("Title Alignment"));
        var choices: std.enums.EnumArray(ui.Align, *Widget) = .initUndefined();
        for (&choices.values, alignments.values, 0..) |*button, alignment, i| {
            button.* = try alignment_frame.addRadio(alignment_frame.at(10, 15 + 20 * @as(i32, @intCast(i)), 90, 18), 2, alignment.label);
            button.*.action = .init(appearance, onAlignment);
        }
        panel.adding_to = null;

        appearance.* = .{
            .host = host,
            .preview = preview,
            .picture = picture,
            .part = part,
            .list = list,
            .edit = edit,
            .delete = delete,
            .panel = try .create(c.GetWindow().?),
            .directory = directory,
            .led = host.imageOf(&led_xpm),
            .dark_led = host.imageOf(&dark_led_xpm),
            .colored = colored,
            .well = well,
            .samples = samples,
            .menu_style = styles,
            .alignment = choices,
        };
    }

    fn inside(page: Rect, x: i32, y: i32, w: i32, h: i32) Rect {
        return .{ .x = page.x + x, .y = page.y + y, .w = w, .h = h };
    }

    fn command(host: *host_zig.Host, font: *render.Font, text: [*:0]const u8, image: [*:0]const u8) ui.Button {
        return .{ .text = tr(text), .font = font, .images = .{ .normal = host.loadShades(image) } };
    }

    // The settings

    pub fn load(appearance: *Appearance) error{OutOfMemory}!void {
        const host = appearance.host;
        const preview = &appearance.preview;
        if (settings.string("MenuStyle")) |text| for (std.enums.values(MenuStyle)) |style| {
            if (settings.eql(text, menu_styles.get(style).value)) preview.menu_style = style;
        };
        if (settings.string("TitleJustify")) |text| for (std.enums.values(ui.Align)) |alignment| {
            if (settings.eql(text, alignments.get(alignment).value)) preview.alignment = alignment;
        };
        appearance.menu_style.get(preview.menu_style).select();
        appearance.alignment.get(preview.alignment).select();

        for (std.enums.values(Colored)) |colored| {
            const option = color_options.get(colored);
            const name = settings.string(option.setting) orelse option.default;
            preview.colors.set(colored, c.WMCreateNamedColor(host.screen, name, c.False) orelse c.WMBlackColor(host.screen).?);
        }
        appearance.well.setColor(preview.colors.get(.focused_title));

        for (std.enums.values(Part)) |part| {
            const option = part_options.get(part);
            const texture = try Texture.create(host.context, tr(option.texture), textureOf(option), null, null);
            texture.users.insert(part);
            appearance.used.set(part, try appearance.append(texture));
        }
        appearance.drawParts(.full);
        appearance.showPart();
        try appearance.loadTextures();
        appearance.loadSamples();
        appearance.list.paint();
    }

    /// The caller has to release it.
    fn textureOf(option: PartOption) *c.WMPropList {
        const value: ?*c.WMPropList = c.GetObjectForKey(option.setting);
        if (textures.isComplete(value)) return c.WMRetainPropList(value).?;
        if (value) |wrong| textures.warnAbout(wrong);
        return textures.listOf(&.{ "solid", option.default });
    }

    pub fn store(appearance: *Appearance) void {
        const preview = &appearance.preview;
        for (std.enums.values(Part)) |part| c.SetObjectForKey(appearance.textureFor(part).value, part_options.get(part).setting);
        for (std.enums.values(Colored)) |colored| {
            const text = c.WMGetColorRGBDescription(preview.colors.get(colored)) orelse continue;
            defer c.wfree(text);
            settings.setString(color_options.get(colored).setting, text);
        }
        settings.setString("MenuStyle", menu_styles.get(preview.menu_style).value);
        settings.setString("TitleJustify", alignments.get(preview.alignment).value);
    }

    // The settings of WPrefs itself: the textures of the user and the colors to drag from

    fn loadTextures(appearance: *Appearance) error{OutOfMemory}!void {
        const array: *c.WMPropList = c.WMGetUDObjectForKey(c.WMGetStandardUserDefaults(), "TextureList") orelse return;
        if (c.WMIsPLArray(array) == 0) return;
        for (0..@intCast(c.WMGetPropListItemCount(array))) |i| {
            const entry: *c.WMPropList = c.WMGetFromPLArray(array, @intCast(i)).?;
            appearance.loadTexture(entry) catch |err| switch (err) {
                error.Invalid => textures.warnAbout(entry),
                error.OutOfMemory => return error.OutOfMemory,
            };
        }
    }

    /// An entry has the name, the texture and the file.
    fn loadTexture(appearance: *Appearance, entry: *c.WMPropList) error{ OutOfMemory, Invalid }!void {
        if (c.WMIsPLArray(entry) == 0 or c.WMGetPropListItemCount(entry) < 3) return error.Invalid;
        const name = textures.textAt(entry, 0) orelse return error.Invalid;
        const value = c.WMGetFromPLArray(entry, 1);
        if (!textures.isComplete(value)) return error.Invalid;
        const file = try gpa.dupeSentinel(u8, textures.textAt(entry, 2) orelse return error.Invalid, 0);
        const image = textures.restore(file) orelse textures.draw(appearance.host.context, value.?, Texture.w, Texture.h, .none, null);
        _ = try appearance.append(try .create(appearance.host.context, name, c.WMRetainPropList(value).?, file, image));
    }

    fn loadSamples(appearance: *Appearance) void {
        const screen = appearance.host.screen;
        const array: ?*c.WMPropList = c.WMGetUDObjectForKey(c.WMGetStandardUserDefaults(), "ColorList");
        for (appearance.samples, sample_colors, 0..) |sample, default, i| {
            const name = if (array) |own| (if (c.WMIsPLArray(own) != 0) textures.textAt(own, i) else null) orelse continue else default;
            const color = c.WMCreateNamedColor(screen, name, c.False) orelse continue;
            defer c.WMReleaseColor(color);
            sample.setColor(color);
        }
    }

    pub fn close(appearance: *Appearance) void {
        const defaults = c.WMGetStandardUserDefaults();
        const list = textures.listOf(&.{});
        defer c.WMReleasePropList(list);
        for (appearance.textures.items[part_options.values.len..]) |texture| {
            const entry = textures.listOf(&.{texture.name});
            defer c.WMReleasePropList(entry);
            c.WMAddToPLArray(entry, texture.value);
            textures.append(entry, texture.file.?);
            c.WMAddToPLArray(list, entry);
        }
        c.WMSetUDObjectForKey(defaults, list, "TextureList");

        const colors = textures.listOf(&.{});
        defer c.WMReleasePropList(colors);
        for (appearance.samples) |sample| {
            const text = c.WMGetColorRGBDescription(sample.color());
            defer c.wfree(text);
            textures.append(colors, text);
        }
        c.WMSetUDObjectForKey(defaults, colors, "ColorList");
        c.WMSynchronizeUserDefaults(defaults);
    }

    // The preview

    fn textureFor(appearance: *const Appearance, part: Part) *Texture {
        return appearance.textures.items[appearance.used.get(part)];
    }

    fn drawParts(appearance: *Appearance, parts: Parts) void {
        for (std.enums.values(Part)) |part| appearance.preview.textures.set(part, appearance.textureFor(part).value);
        // Everything else is on it
        appearance.preview.drawParts(if (parts.contains(.background)) .full else parts);
        appearance.picture.paint();
    }

    fn paintPreview(context: *anyopaque, canvas: render.Canvas, place: Rect) void {
        const appearance: *Appearance = @ptrCast(@alignCast(context));
        canvas.copy(appearance.preview.image, place.x + 2, place.y + 2);
        ui.drawRelief(canvas, place, .sunken);
    }

    fn onPreview(context: *anyopaque, _: *Widget, point: ui.Event.Point) void {
        const appearance: *Appearance = @ptrCast(@alignCast(context));
        const x = point.x - appearance.picture.place.x;
        const y = point.y - appearance.picture.place.y;
        switch (appearance.page) {
            .texture => for (std.enums.values(Part)) |part| {
                // The background is the last one
                if (part != .background and !part.place().contains(x, y)) continue;
                appearance.part.choose(@backingInt(part));
                return appearance.showPart();
            },
            .color => for (std.enums.values(Colored)) |colored| {
                const place = colored.place() orelse continue;
                if (!place.contains(x, y)) continue;
                // There, the text is that of an item that is not highlighted
                appearance.colored.choose(@backingInt(@as(Colored, if (colored == .highlighted_item) .item else colored)));
                return appearance.showColored();
            },
            .options => {},
        }
    }

    // The pages

    fn onPage(appearance: *Appearance, _: *Widget) void {
        switch (appearance.page) {
            .texture => appearance.preview.removeHand(appearance.hand_part.hand()),
            .color => appearance.preview.removeHand(appearance.hand_colored.hand()),
            .options => {},
        }
        appearance.page = @fromBackingInt(@as(u2, @intCast(appearance.host.panel.page)));
        switch (appearance.page) {
            .texture => appearance.showPart(),
            .color => appearance.showColored(),
            .options => appearance.picture.paint(),
        }
    }

    fn chosenPart(appearance: *const Appearance) Part {
        return @fromBackingInt(@as(u3, @intCast(appearance.part.choice())));
    }

    fn chosenColored(appearance: *const Appearance) Colored {
        return @fromBackingInt(@as(u4, @intCast(appearance.colored.choice())));
    }

    /// Selects the texture that it has.
    fn showPart(appearance: *Appearance) void {
        const part = appearance.chosenPart();
        const row = appearance.used.get(part);
        const list = &appearance.list.kind.list;
        list.selected = row;
        list.setTop(appearance.list.place, row -| 2);
        appearance.list.paint();
        appearance.updateButtons();

        appearance.preview.removeHand(appearance.hand_part.hand());
        appearance.hand_part = part;
        appearance.preview.drawHand(part.hand());
        appearance.picture.paint();
    }

    fn showColored(appearance: *Appearance) void {
        const colored = appearance.chosenColored();
        appearance.preview.removeHand(appearance.hand_colored.hand());
        appearance.hand_colored = colored;
        appearance.preview.drawHand(colored.hand());
        // The icon shows only one of them
        switch (colored) {
            .icon_title, .icon_title_back, .clip_title, .collapsed_clip_title => appearance.preview.drawColored(.initOne(colored)),
            else => {},
        }
        appearance.well.setColor(appearance.preview.colors.get(colored));
        appearance.picture.paint();
    }

    fn onPart(appearance: *Appearance, _: *Widget) void {
        appearance.showPart();
    }

    fn onColored(appearance: *Appearance, _: *Widget) void {
        appearance.showColored();
    }

    fn onColor(appearance: *Appearance) void {
        const colored = appearance.chosenColored();
        const color = c.WMRetainColor(appearance.well.color());
        c.WMReleaseColor(appearance.preview.colors.get(colored));
        appearance.preview.colors.set(colored, color.?);
        appearance.preview.drawColored(.initOne(colored));
        appearance.picture.paint();
    }

    fn onMenuStyle(appearance: *Appearance, button: *Widget) void {
        for (std.enums.values(MenuStyle)) |style| {
            if (appearance.menu_style.get(style) == button) appearance.preview.menu_style = style;
        }
        appearance.drawParts(.initOne(.menu_items));
    }

    fn onAlignment(appearance: *Appearance, button: *Widget) void {
        for (std.enums.values(ui.Align)) |alignment| {
            if (appearance.alignment.get(alignment) == button) appearance.preview.alignment = alignment;
        }
        appearance.drawParts(.initMany(&.{ .focused, .unfocused, .owner }));
    }

    // The textures

    /// Returns its place.
    fn append(appearance: *Appearance, texture: *Texture) error{OutOfMemory}!usize {
        try appearance.textures.append(gpa, texture);
        try appearance.list.kind.list.append("");
        return appearance.textures.items.len - 1;
    }

    fn paintTexture(context: *anyopaque, canvas: render.Canvas, place: Rect, row: usize, _: []const u8) void {
        const appearance: *Appearance = @ptrCast(@alignCast(context));
        const texture = appearance.textures.items[row];
        const x = place.x + Texture.w;
        canvas.clipped(.{ .x = place.x + 5, .y = place.y + 5, .w = Texture.w, .h = Texture.h }).copy(texture.image, place.x + 5, place.y + 5);
        if (texture.users.contains(appearance.chosenPart())) {
            canvas.draw(appearance.led, x + 10, place.y + 6);
        } else if (texture.users.count() > 0) {
            canvas.draw(appearance.dark_led, x + 10, place.y + 6);
        }
        canvas.text(appearance.host.boldFontOfSize(12), x + 22, place.y + 2, texture.name, ui.colors.black);
        canvas.text(appearance.host.fontOfSize(10), x + 14, place.y + 18, std.mem.span(texture.text), ui.colors.black);
    }

    fn selected(appearance: *const Appearance) ?*Texture {
        return appearance.textures.items[appearance.list.kind.list.selected orelse return null];
    }

    /// Only what is possible with the texture that is selected.
    fn updateButtons(appearance: *Appearance) void {
        const texture = appearance.selected();
        appearance.delete.setEnabled(if (texture) |one| one.file != null else false);
        // The texture panel does not know this kind
        appearance.edit.setEnabled(if (texture) |one| !settings.eql(textures.textAt(one.value, 0).?, "igradient") else false);
    }

    fn onTexture(appearance: *Appearance, _: *Widget) void {
        appearance.updateButtons();
    }

    fn onUse(appearance: *Appearance, _: *Widget) void {
        const row = appearance.list.kind.list.selected orelse return;
        const part = appearance.chosenPart();
        appearance.textureFor(part).users.remove(part);
        appearance.textures.items[row].users.insert(part);
        appearance.used.set(part, row);
        appearance.list.paint();
        appearance.drawParts(.initOne(part));
    }

    fn onNew(appearance: *Appearance, _: *Widget) void {
        appearance.edited = null;
        appearance.panel.open("New Texture", null, .init(appearance, addTexture)) catch common.oom();
    }

    fn onEdit(appearance: *Appearance, _: *Widget) void {
        const texture = appearance.selected() orelse return;
        appearance.edited = texture;
        appearance.panel.open(texture.name, texture.value, .init(appearance, changeTexture)) catch common.oom();
    }

    fn addTexture(appearance: *Appearance) void {
        const panel = appearance.panel;
        const file = appearance.newFile() catch common.oom();
        const texture = Texture.create(appearance.host.context, panel.nameText(), panel.getTexture(), file, null) catch common.oom();
        _ = appearance.append(texture) catch common.oom();
        appearance.list.kind.list.scrollToEnd(appearance.list.place);
        appearance.list.paint();
        appearance.host.update();
    }

    /// Its name is the time. Waits for the next second if there is a file already.
    fn newFile(appearance: *const Appearance) error{OutOfMemory}![:0]const u8 {
        while (true) {
            const time: u64 = @intCast(c.time(null));
            const path = try std.fmt.allocPrintSentinel(gpa, "{s}{x:0>8}.cache", .{ appearance.directory, time }, 0);
            if (c.access(path, c.F_OK) != 0) return path;
            gpa.free(path);
        }
    }

    /// Another one may be selected by now.
    fn changeTexture(appearance: *Appearance) void {
        const texture = appearance.edited.?;
        // The others keep the name of what they are for
        if (texture.file != null) texture.setName(appearance.panel.nameText()) catch common.oom();
        texture.setValue(appearance.host.context, appearance.panel.getTexture());
        if (texture.users.count() > 0) appearance.drawParts(texture.users);
        appearance.showPart();
        appearance.host.update();
    }

    fn onDelete(appearance: *Appearance, _: *Widget) void {
        const list = &appearance.list.kind.list;
        const row = list.selected orelse return;
        const texture = appearance.textures.items[row];
        if (texture.file == null) return;
        if (texture == appearance.edited) {
            appearance.panel.hide();
            appearance.edited = null;
        }
        // What uses it gets back the texture that it had at first
        for (std.enums.values(Part)) |part| {
            const used = appearance.used.getPtr(part);
            if (used.* == row) {
                used.* = @backingInt(part);
                appearance.textures.items[used.*].users.insert(part);
            } else if (used.* > row) used.* -= 1;
        }
        const parts = texture.users;
        _ = appearance.textures.orderedRemove(row);
        texture.destroy();
        list.remove(appearance.list.place, row);
        list.selected = @min(row, appearance.textures.items.len - 1);
        appearance.updateButtons();
        appearance.list.paint();
        if (parts.count() == 0) return;
        appearance.drawParts(parts);
        if (parts.contains(.background)) {
            appearance.preview.drawHand(appearance.hand_part.hand());
            appearance.picture.paint();
        }
    }
};

const led_xpm = [_][*:0]const u8{
    "8 8 17 1",
    " \tc None",
    ".\tc #020204",
    "+\tc #16B6FC",
    "@\tc #176AFC",
    "#\tc #163AFC",
    "$\tc #72D2FC",
    "%\tc #224CF4",
    "&\tc #76D6FC",
    "*\tc #16AAFC",
    "=\tc #CEE9FC",
    "-\tc #229EFC",
    ";\tc #164CFC",
    ">\tc #FAFEFC",
    ",\tc #2482FC",
    "'\tc #1652FC",
    ")\tc #1E76FC",
    "!\tc #1A60FC",
    "  ....  ",
    " .=>-@. ",
    ".=>$@@'.",
    ".=$@!;;.",
    ".!@*+!#.",
    ".#'*+*,.",
    " .@)@,. ",
    "  ....  ",
};

const dark_led_xpm = [_][*:0]const u8{
    "     8     8       17            1",
    ". c None",
    "# c #090909",
    "a c #4b63a4",
    "b c #011578",
    "c c #264194",
    "d c #04338c",
    "e c #989dac",
    "f c #011a7c",
    "g c #465c9c",
    "h c #03278a",
    "i c #6175ac",
    "j c #011e74",
    "k c #043a90",
    "l c #042f94",
    "m c #0933a4",
    "n c #022184",
    "o c #012998",
    "..####..",
    ".#aimn#.",
    "#aechnf#",
    "#gchnjf#",
    "#jndknb#",
    "#bjdddl#",
    ".#nono#.",
    "..####..",
};
