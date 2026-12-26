//! Where icons appear, how large they are and what happens when a window becomes one.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const settings = @import("settings.zig");
const ui = @import("ui");
const c = common.c;
const tr = common.tr;
const N_ = common.N_;
const Widget = ui.Widget;

export fn InitIcons(parent: ?*anyopaque) *c.Panel {
    return host_zig.Section(Icons).add(parent);
}

const Icons = struct {
    /// Along the edges of a small screen.
    places: [positions.len]*Widget,
    place: usize,
    screen: *Widget,
    /// The first icons on it.
    row: *Widget,
    size: *Widget,
    preview: *Widget,
    preview_label: *Widget,
    preview_text: [16]u8,
    animation: *Widget,
    arranges: *Widget,
    omnipresent: *Widget,
    single_click: *Widget,
    margin: *Widget,

    pub const title = N_("Icon Preferences");
    pub const description = N_("Icon/Miniwindow handling options. Icon positioning\narea, sizes of icons, miniaturization animation style.");
    pub const icon = "iconprefs";

    /// Bottom or top, right or left, and then in which direction they go on, which are the bits of
    /// the index.
    const positions = [_][:0]const u8{ "tlv", "tlh", "trv", "trh", "blv", "blh", "brv", "brh" };
    const default_position = 5;

    const animations = [_][2][:0]const u8{
        .{ "zoom", N_("Shrinking/Zooming") },
        .{ "twist", N_("Spinning/Twisting") },
        .{ "flip", N_("3D-flipping") },
        .{ "none", N_("None") },
    };

    const smallest = 24;
    const step = 8;
    const sizes = (256 - smallest) / step + 1;

    /// One less than twice the smallest icon, which means that there are no previews.
    const no_preview = 2 * smallest - 1;
    const largest_preview = 512;

    pub fn create(icons: *Icons, host: *host_zig.Host) error{OutOfMemory}!void {
        try icons.createPositions(host);

        const size = try host.addFrame(.{ .x = 12, .y = 168, .w = 100, .h = 52 }, N_("Icon Size"));
        size.frame.hint = tr("The size of the dock/application icon and miniwindows");
        var names: [sizes][8]u8 = undefined;
        var size_items: [sizes]ui.PopUp.Item = undefined;
        for (&size_items, &names, 0..) |*item, *name, i| {
            const pixels = smallest + step * i;
            item.* = .{ .text = std.fmt.bufPrint(name, "{d}x{d}", .{ pixels, pixels }) catch unreachable };
        }
        icons.size = try host.panel.addPopUp(size.at(10, 19, 80, 20), .{ .font = host.font, .items = &size_items }, null);

        const preview = try host.addFrame(.{ .x = 124, .y = 168, .w = 156, .h = 52 }, N_("Mini-Previews for Icons"));
        preview.frame.hint = tr("The Mini-Preview provides a small view of the content of the\nwindow when the mouse is placed over the icon.");
        const range: ui.Slider = .{ .min = no_preview, .max = largest_preview, .value = no_preview };
        icons.preview = try host.panel.addSlider(preview.at(11, 23, 109, 15), range, .init(icons, onPreview));
        icons.preview_label = try host.panel.addLabel(preview.at(120, 23, 33, 15), .{ .font = host.font });

        const animation = try host.addFrame(.{ .x = 292, .y = 6, .w = 215, .h = 52 }, N_("Iconification Animation"));
        var items: [animations.len]ui.PopUp.Item = undefined;
        for (&items, animations) |*item, choice| item.* = .{ .text = tr(choice[1]) };
        icons.animation = try host.panel.addPopUp(animation.at(10, 19, 195, 20), .{ .font = host.font, .items = &items }, null);

        const options = try host.addFrame(.{ .x = 292, .y = 72, .w = 215, .h = 148 }, "");
        icons.arranges = try options.addSwitch(options.at(12, 22, 198, 26), N_("Auto-arrange icons"));
        icons.arranges.hint = tr("Keep icons and miniwindows arranged all the time.");
        icons.omnipresent = try options.addSwitch(options.at(12, 48, 198, 26), N_("Omnipresent miniwindows"));
        icons.omnipresent.hint = tr("Make miniwindows be present in all workspaces.");
        icons.single_click = try options.addSwitch(options.at(12, 74, 198, 26), N_("Single click activation"));
        icons.single_click.hint = tr("Launch applications and restore windows with a single click.");
        icons.margin = try options.addSwitch(options.at(12, 100, 198, 26), N_("Enforce icon margin"));
        icons.margin.hint = tr("Make sure that the icon image does not protrude into the icon frame.");
    }

    /// A small screen with the shape of the real one, and two buttons at each side.
    fn createPositions(icons: *Icons, host: *host_zig.Host) error{OutOfMemory}!void {
        const group = try host.addFrame(.{ .x = 12, .y = 6, .w = 268, .h = 155 }, N_("Icon Positioning"));
        const screen_w = c.XDisplayWidth(host.display, host.context.screen_number);
        const screen_h = c.XDisplayHeight(host.display, host.context.screen_number);
        const button = 14;
        // With one pixel between them and the screen
        const edge = button + 1;
        const most_w = 240 - 2 * edge;
        const most_h = 122 - 2 * edge;
        var w = @divTrunc(screen_w * most_h, screen_h);
        var h: i32 = most_h;
        if (w > most_w) {
            w = most_w;
            h = @divTrunc(screen_h * most_w, screen_w);
        }
        const x = 14 + @divTrunc(most_w - w, 2) + edge;
        const y = 20 + @divTrunc(most_h - h, 2) + edge;
        const half_w = @divTrunc(w, 2);
        const half_h = @divTrunc(h, 2);
        for (&icons.places, 0..) |*place, i| {
            const at_bottom = i & 4 != 0;
            const at_right = i & 2 != 0;
            const r = if (i & 1 != 0)
                group.at(if (at_right) x + half_w else x, if (at_bottom) y + h else y - edge, half_w, button)
            else
                group.at(if (at_right) x + w else x - edge, if (at_bottom) y + half_h else y, button, half_h);
            place.* = try group.addPicture(r, 0, .{ .normal = null, .edge = .white }, .init(icons, onPlace));
        }
        const blue: ui.Color = .{ .red = 0x51, .green = 0x51, .blue = 0x71, .alpha = 255 };
        icons.screen = try host.panel.addLabel(group.at(x, y, w, h), .{ .font = host.font, .background = blue, .relief = .sunken });
        icons.row = try host.panel.addLabel(group.at(x, y, 0, 0), .{ .font = host.font, .relief = .simple });
    }

    fn onPlace(icons: *Icons, pushed: *Widget) void {
        icons.place = std.mem.findScalar(*Widget, &icons.places, pushed).?;
        const screen = icons.screen.place;
        const w: i32, const h: i32 = if (icons.place & 1 != 0) .{ 32, 8 } else .{ 8, 32 };
        icons.row.place = .{
            .x = if (icons.place & 2 != 0) screen.x + screen.w - 2 - w else screen.x + 2,
            .y = if (icons.place & 4 != 0) screen.y + screen.h - 2 - h else screen.y + 2,
            .w = w,
            .h = h,
        };
        icons.screen.paint();
        icons.row.paint();
    }

    /// A multiple of 8 looks better.
    fn previewSize(icons: *const Icons) i32 {
        return icons.preview.value() & ~@as(i32, 7);
    }

    fn onPreview(icons: *Icons, _: *Widget) void {
        const size = icons.previewSize();
        icons.preview_label.setLabel(if (size <= no_preview)
            tr("OFF")
        else
            std.fmt.bufPrint(&icons.preview_text, "{d}", .{size}) catch unreachable);
    }

    pub fn load(icons: *Icons) error{OutOfMemory}!void {
        icons.arranges.setSelected(settings.boolean("AutoArrangeIcons"));
        icons.omnipresent.setSelected(settings.boolean("StickyIcons"));
        icons.single_click.setSelected(settings.boolean("SingleClickLaunch"));
        icons.margin.setSelected(settings.boolean("EnforceIconMargin"));

        const place = icons.places[wantedPosition()];
        place.select();
        place.click();

        const size = @divTrunc(settings.integer("IconSize") -| smallest, step);
        icons.size.choose(@intCast(@max(0, @min(size, sizes - 1))));

        const has_previews = settings.string("MiniwindowPreviewBalloons") != null and settings.boolean("MiniwindowPreviewBalloons");
        icons.preview.setValue(if (has_previews) settings.integer("MiniPreviewSize") else no_preview);
        onPreview(icons, icons.preview);

        icons.animation.choose(wantedAnimation());
    }

    fn wantedPosition() usize {
        const wanted = settings.string("IconPosition") orelse return default_position;
        for (positions, 0..) |position, i| if (std.mem.eql(u8, position, wanted)) return i;
        common.warning(@src(), tr("bad value \"%s\" for option %s, using default \"%s\""), .{ wanted.ptr, "IconPosition", positions[default_position].ptr });
        return default_position;
    }

    fn wantedAnimation() usize {
        const wanted = settings.string("IconificationStyle") orelse return 0;
        for (animations, 0..) |animation, i| if (settings.eql(animation[0], wanted)) return i;
        common.warning(@src(), tr("animation style \"%s\" is unknown, resetting to \"%s\""), .{ wanted.ptr, animations[0][0].ptr });
        return 0;
    }

    pub fn store(icons: *Icons) void {
        settings.setBoolean("AutoArrangeIcons", icons.arranges.isSelected());
        settings.setBoolean("StickyIcons", icons.omnipresent.isSelected());
        settings.setBoolean("SingleClickLaunch", icons.single_click.isSelected());
        settings.setBoolean("EnforceIconMargin", icons.margin.isSelected());
        settings.setInteger("IconSize", @intCast(smallest + step * icons.size.choice()));
        settings.setString("IconPosition", positions[icons.place]);
        const has_previews = icons.preview.value() > no_preview;
        settings.setBoolean("MiniwindowPreviewBalloons", has_previews);
        if (has_previews) settings.setInteger("MiniPreviewSize", icons.previewSize());
        settings.setString("IconificationStyle", animations[icons.animation.choice()][0]);
    }
};
