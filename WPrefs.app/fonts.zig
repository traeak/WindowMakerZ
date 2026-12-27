//! The fonts of titles, menus and everything else that shows text.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const families_zig = @import("fontfamilies.zig");
const render = @import("render");
const settings = @import("settings.zig");
const ui = @import("ui");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const N_ = common.N_;
const Family = families_zig.Family;
const Style = families_zig.Style;
const Widget = ui.Widget;

export fn InitFontSimple(parent: ?*anyopaque) *c.Panel {
    return host_zig.Section(Fonts).add(parent);
}

const Option = struct {
    setting: [:0]const u8,
    label: [:0]const u8,
    kind: enum { window_manager, system, bold_system } = .window_manager,
};

const options = [_]Option{
    .{ .setting = "WindowTitleFont", .label = N_("Window Title") },
    .{ .setting = "MenuTitleFont", .label = N_("Menu Title") },
    .{ .setting = "MenuTextFont", .label = N_("Menu Text") },
    .{ .setting = "IconTitleFont", .label = N_("Icon Title") },
    .{ .setting = "ClipTitleFont", .label = N_("Clip Title") },
    .{ .setting = "LargeDisplayFont", .label = N_("Desktop Caption") },
    .{ .setting = "SystemFont", .label = N_("System Font"), .kind = .system },
    .{ .setting = "BoldSystemFont", .label = N_("Bold System Font"), .kind = .bold_system },
};

/// In pixels.
const sizes = [_]c_int{ 6, 8, 9, 10, 11, 12, 13, 14, 15, 16, 18, 20, 22, 24, 28, 32, 36, 48, 64, 72 };

const Fonts = struct {
    host: *host_zig.Host,
    option: *Widget,
    sample: *Widget,
    family: *Widget,
    style: *Widget,
    size: *Widget,
    families: []const Family,
    /// What the list shows. They stay there while no family is chosen.
    styles: []const Style = &.{},
    /// Of each option.
    names: [options.len]?[:0]const u8 = @splat(null),
    /// That of the sample, unless it is the usual one.
    font: ?*render.Font = null,

    pub const title = N_("Font Configuration");
    pub const description = N_("Configure fonts for Window Maker titlebars, menus etc.");
    pub const icon = "fonts";

    const sample_text = "The Lazy Fox Jumped Ipsum Foobar 1234 - 56789";

    pub fn create(fonts: *Fonts, host: *host_zig.Host) error{OutOfMemory}!void {
        const panel = &host.panel;
        const font = host.font;
        const families = try families_zig.read();
        var items: [options.len]ui.PopUp.Item = undefined;
        for (&items, options) |*item, option| item.* = .{ .text = tr(option.label) };
        _ = try panel.addLabel(.{ .x = 151, .y = 8, .w = 80, .h = 40 }, .{ .text = tr("Sample Text"), .font = font, .alignment = .right });
        try host.addTitle(.{ .x = 11, .y = 56, .w = 240, .h = 20 }, N_("Family"));
        try host.addTitle(.{ .x = 255, .y = 56, .w = 190, .h = 20 }, N_("Style"));
        try host.addTitle(.{ .x = 449, .y = 56, .w = 60, .h = 20 }, N_("Size"));
        fonts.* = .{
            .host = host,
            .option = try panel.addPopUp(.{ .x = 11, .y = 20, .w = 130, .h = 20 }, .{ .font = font, .items = &items }, .init(fonts, onOption)),
            .sample = try panel.addField(.{ .x = 233, .y = 8, .w = 276, .h = 40 }, font, sample_text, true),
            .family = try panel.addList(.{ .x = 11, .y = 78, .w = 240, .h = 140 }, .init(font), .init(fonts, onFamily)),
            .style = try panel.addList(.{ .x = 255, .y = 78, .w = 190, .h = 140 }, .init(font), .init(fonts, onOther)),
            .size = try panel.addList(.{ .x = 449, .y = 78, .w = 60, .h = 140 }, .init(font), .init(fonts, onOther)),
            .families = families,
        };
        for (families) |family| try fonts.family.kind.list.append(family.name);
        for (sizes) |size| {
            var buffer: [8]u8 = undefined;
            try fonts.size.kind.list.append(std.fmt.bufPrint(&buffer, "{d}", .{size}) catch unreachable);
        }
    }

    pub fn load(fonts: *Fonts) error{OutOfMemory}!void {
        const screen = fonts.host.screen;
        for (options, 0..) |option, i| switch (option.kind) {
            .window_manager => if (settings.string(option.setting)) |name| try fonts.setName(i, name),
            .system, .bold_system => {
                const font = (if (option.kind == .system) c.WMDefaultSystemFont(screen) else c.WMDefaultBoldSystemFont(screen)).?;
                defer c.WMReleaseFont(font);
                try fonts.setName(i, std.mem.span(@as([*:0]const u8, c.WMGetFontName(font))));
            },
        };
        fonts.family.paint();
        fonts.size.paint();
        fonts.showOption();
    }

    pub fn store(fonts: *Fonts) void {
        for (options, fonts.names) |option, name| {
            const own = name orelse continue;
            if (own.len == 0) continue;
            if (option.kind == .window_manager) {
                settings.setString(option.setting, own);
            } else {
                const path = c.wdefaultspathfordomain("WMGLOBAL");
                defer c.wfree(path);
                const defaults = c.WMGetDefaultsFromPath(path);
                c.WMSetUDStringForKey(defaults, own, option.setting);
                c.WMSaveUserDefaults(defaults);
            }
        }
    }

    fn setName(fonts: *Fonts, option: usize, name: []const u8) error{OutOfMemory}!void {
        const own = try gpa.dupeSentinel(u8, name, 0);
        if (fonts.names[option]) |old| gpa.free(old);
        fonts.names[option] = own;
    }

    // What the user chooses

    fn onOption(fonts: *Fonts, _: *Widget) void {
        fonts.showOption();
    }

    fn onFamily(fonts: *Fonts, _: *Widget) void {
        fonts.showStyles() catch common.oom();
    }

    fn onOther(fonts: *Fonts, _: *Widget) void {
        fonts.useSelected() catch common.oom();
    }

    /// Selects what is nearest to its font, and takes that then.
    fn showOption(fonts: *Fonts) void {
        const name = fonts.names[fonts.option.choice()] orelse return;
        const pattern = c.FcNameParse(name) orelse {
            common.warning(@src(), "Can't parse font '%s'", .{name.ptr});
            return fonts.showSample();
        };
        defer c.FcPatternDestroy(pattern);
        c.FcDefaultSubstitute(pattern);
        fonts.selectNearest(pattern) catch common.oom();
    }

    fn selectNearest(fonts: *Fonts, pattern: *c.FcPattern) error{OutOfMemory}!void {
        const name = families_zig.nameOf(pattern) orelse "sans serif";
        fonts.family.kind.list.selected = for (fonts.families, 0..) |family, i| {
            if (!std.ascii.eqlIgnoreCase(family.name, name)) continue;
            fonts.family.kind.list.setTop(fonts.family.place, i);
            break i;
        } else null;
        fonts.family.paint();
        try fonts.showStyles();

        const wanted: Style = .of(pattern, c.FC_WEIGHT_NORMAL);
        var nearest: usize = 0;
        for (fonts.styles, 0..) |style, i| {
            if (style.distance(wanted) < fonts.styles[nearest].distance(wanted)) nearest = i;
        }
        select(fonts.style, nearest);

        var size: f64 = 0;
        if (c.FcPatternGetDouble(pattern, c.FC_PIXEL_SIZE, 0, &size) != c.FcResultMatch) size = 10;
        nearest = 0;
        for (sizes, 0..) |other, i| {
            if (distance(size, other) < distance(size, sizes[nearest])) nearest = i;
        }
        select(fonts.size, nearest);
        try fonts.useSelected();
    }

    /// In whole pixels.
    fn distance(size: f64, other: c_int) i32 {
        return std.math.lossyCast(i32, @abs(size - @as(f64, @floatFromInt(other))));
    }

    fn select(widget: *Widget, row: usize) void {
        const list = &widget.kind.list;
        if (row < list.rows.items.len) list.selected = row;
        list.setTop(widget.place, row);
        widget.paint();
    }

    /// Those of the family that is chosen. The one that is most like the old one is chosen then.
    fn showStyles(fonts: *Fonts) error{OutOfMemory}!void {
        const row = fonts.family.kind.list.selected orelse return;
        const list = &fonts.style.kind.list;
        const old = if (list.selected) |i| fonts.styles[i] else null;
        fonts.styles = fonts.families[row].styles;
        list.clear();
        var best: usize = 0;
        var best_score: u32 = 0;
        for (fonts.styles, 0..) |style, i| {
            var buffer: [Style.longest_name]u8 = undefined;
            try list.append(style.describe(&buffer));
            const score = if (old) |other| style.score(other) else 0;
            if (score > best_score) {
                best = i;
                best_score = score;
            }
        }
        list.selected = best;
        fonts.style.paint();
        try fonts.useSelected();
    }

    /// Changes the font of the option. What the lists do not have stays the same in its name.
    fn useSelected(fonts: *Fonts) error{OutOfMemory}!void {
        const option = fonts.option.choice();
        const old = if (fonts.names[option]) |name| c.FcNameParse(name) else null;
        const pattern = old orelse c.FcPatternCreate() orelse return error.OutOfMemory;
        defer c.FcPatternDestroy(pattern);
        if (fonts.family.kind.list.selected) |row| {
            _ = c.FcPatternDel(pattern, c.FC_FAMILY);
            _ = c.FcPatternAddString(pattern, c.FC_FAMILY, fonts.families[row].name);
        }
        if (fonts.style.kind.list.selected) |row| {
            const style = fonts.styles[row];
            replaceInteger(pattern, c.FC_WEIGHT, style.weight);
            replaceInteger(pattern, c.FC_WIDTH, style.width);
            replaceInteger(pattern, c.FC_SLANT, style.slant);
        }
        if (fonts.size.kind.list.selected) |row| {
            _ = c.FcPatternDel(pattern, c.FC_PIXEL_SIZE);
            _ = c.FcPatternAddDouble(pattern, c.FC_PIXEL_SIZE, @floatFromInt(sizes[row]));
        }
        const name: [*:0]u8 = c.FcNameUnparse(pattern) orelse return error.OutOfMemory;
        defer c.free(name);
        try fonts.setName(option, std.mem.span(name));
        fonts.showSample();
    }

    fn replaceInteger(pattern: *c.FcPattern, property: [*:0]const u8, value: c_int) void {
        _ = c.FcPatternDel(pattern, property);
        _ = c.FcPatternAddInteger(pattern, property, value);
    }

    fn showSample(fonts: *Fonts) void {
        const name = fonts.names[fonts.option.choice()] orelse return;
        const font = fonts.host.openFont(name) orelse return;
        fonts.sample.setFont(font);
        if (fonts.font) |old| old.close();
        fonts.font = font;
    }
};
