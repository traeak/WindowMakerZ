//! How fast animations are, what title bars look like, and other options.

const common = @import("common.zig");
const host_zig = @import("host.zig");
const settings = @import("settings.zig");
const ui = @import("ui");
const c = common.c;
const tr = common.tr;
const N_ = common.N_;
const Widget = ui.Widget;

export fn InitConfigurations(parent: ?*anyopaque) *c.Panel {
    return host_zig.Section(Configurations).add(parent);
}

const Configurations = struct {
    slide_speeds: [5]*Widget,
    shade_speeds: [5]*Widget,
    /// In the order of `styles`.
    title_bars: [styles.len]*Widget,
    animates: *Widget,
    superfluous: *Widget,
    smooth: *Widget,
    no_dithering: *Widget,

    pub const title = N_("Other Configurations");
    pub const description = N_("Animation speeds, titlebar styles, various option\ntoggling and dithering.");
    pub const icon = "configs";

    /// The settings and the pictures.
    const styles = [_][2][:0]const u8{ .{ "old", "oldstyle" }, .{ "new", "newstyle" }, .{ "next", "nextstyle" } };
    const default_style = 1;

    const RadioGroup = enum { slide, shade, title_bar };

    pub fn create(configurations: *Configurations, host: *host_zig.Host) error{OutOfMemory}!void {
        const slide = try host.addFrame(.{ .x = 15, .y = 10, .w = 212, .h = 45 }, N_("Icon Slide Speed"));
        const shade = try host.addFrame(.{ .x = 15, .y = 65, .w = 212, .h = 45 }, N_("Shade Animation Speed"));
        for (&configurations.slide_speeds, &configurations.shade_speeds, 0..) |*slide_speed, *shade_speed, i| {
            const x: i32 = @intCast(2 + 40 * i);
            slide_speed.* = try slide.addPicture(slide.at(x, 15, 40, 24), @backingInt(RadioGroup.slide), host.loadChoice("speed", i), null);
            shade_speed.* = try shade.addPicture(shade.at(x, 15, 40, 24), @backingInt(RadioGroup.shade), host.loadChoice("speed", i), null);
        }

        const smooth = try host.addFrame(.{ .x = 420, .y = 10, .w = 94, .h = 100 }, N_("Smooth Scaling"));
        configurations.smooth = try smooth.addToggle(smooth.at(15, 23, 64, 64), try loadSmooth(host), "");
        configurations.smooth.hint = tr("Smooth scaled background images, neutralizing\nthe `pixelization' effect. This will slow\ndown loading of background images considerably.");

        const title_bar = try host.addFrame(.{ .x = 15, .y = 120, .w = 212, .h = 97 }, N_("Titlebar Style"));
        for (&configurations.title_bars, styles, 0..) |*button, style, i| {
            const x: i32 = @intCast(16 + 60 * i);
            button.* = try title_bar.addPicture(title_bar.at(x, 32, 60, 40), @backingInt(RadioGroup.title_bar), .{ .normal = host.loadImage(style[1]), .edge = .white }, null);
        }

        const animations = try host.addFrame(.{ .x = 237, .y = 10, .w = 173, .h = 100 }, N_("Animations"));
        configurations.animates = try animations.addToggle(animations.at(15, 23, 64, 64), try host.loadToggle("animations"), N_("Animations"));
        configurations.animates.hint = tr("Disable/enable animations such as those shown\nfor window miniaturization, shading etc.");
        configurations.superfluous = try animations.addToggle(animations.at(94, 23, 64, 64), try host.loadToggle("moreanim"), N_("Superfluous"));
        configurations.superfluous.hint = tr("Disable/enable `superfluous' features and\nanimations. These include the `ghosting' of the\ndock when it's being moved to another side and\nthe explosion animation when undocking icons.");

        const dithering = try host.addFrame(.{ .x = 237, .y = 120, .w = 277, .h = 97 }, N_("Dithering"));
        dithering.frame.hint = tr("Mix pixels to show more colors on screens\nwith 15 or 16 bits per pixel.");
        configurations.no_dithering = try dithering.addSwitch(dithering.at(15, 15, 235, 32), N_("Disable dithering in any visual/depth"));
    }

    /// The picture shows what it does: it is scaled in both ways.
    fn loadSmooth(host: *host_zig.Host) error{OutOfMemory}!ui.Button.Images {
        const image: *c.RImage = @ptrCast(host.loadImage("smooth") orelse return .{ .normal = null, .edge = .sunken });
        defer c.RReleaseImage(image);
        return .{
            .normal = @ptrCast(c.RScaleImage(image, 61, 61) orelse return error.OutOfMemory),
            .selected = @ptrCast(c.RSmoothScaleImage(image, 61, 61) orelse return error.OutOfMemory),
            .edge = .sunken,
        };
    }

    pub fn load(configurations: *Configurations) error{OutOfMemory}!void {
        configurations.slide_speeds[settings.speed("IconSlideSpeed")].select();
        configurations.shade_speeds[settings.speed("ShadeSpeed")].select();
        const wanted = settings.string("NewStyle") orelse "";
        configurations.title_bars[
            for (styles, 0..) |style, i| {
                if (settings.eql(style[0], wanted)) break i;
            } else default_style
        ].select();
        configurations.animates.setSelected(!settings.boolean("DisableAnimations"));
        configurations.superfluous.setSelected(settings.boolean("Superfluous"));
        configurations.smooth.setSelected(settings.boolean("SmoothWorkspaceBack"));
        configurations.no_dithering.setSelected(settings.boolean("DisableDithering"));
    }

    pub fn store(configurations: *Configurations) void {
        for (configurations.slide_speeds, 0..) |button, i| if (button.isSelected()) settings.setSpeed("IconSlideSpeed", i);
        for (configurations.shade_speeds, 0..) |button, i| if (button.isSelected()) settings.setSpeed("ShadeSpeed", i);
        for (configurations.title_bars, styles) |button, style| if (button.isSelected()) settings.setString("NewStyle", style[0]);
        settings.setBoolean("DisableAnimations", !configurations.animates.isSelected());
        settings.setBoolean("Superfluous", configurations.superfluous.isSelected());
        settings.setBoolean("SmoothWorkspaceBack", configurations.smooth.isSelected());
        settings.setBoolean("DisableDithering", configurations.no_dithering.isSelected());
    }
};
