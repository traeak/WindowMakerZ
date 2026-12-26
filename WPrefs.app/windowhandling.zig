//! Where new windows appear, and what happens while windows are moved, resized and maximized.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const settings = @import("settings.zig");
const render = @import("render");
const ui = @import("ui");
const c = common.c;
const tr = common.tr;
const N_ = common.N_;
const Rect = render.Rect;
const Widget = ui.Widget;

export fn InitWindowHandling(parent: ?*anyopaque) *c.Panel {
    return host_zig.Section(WindowHandling).add(parent);
}

const WindowHandling = struct {
    placement: *Widget,
    /// A small screen with a window on it, between the sliders that move it.
    preview: *Widget,
    preview_window: ?*render.Image,
    origin_x: *Widget,
    origin_y: *Widget,
    origin: *Widget,
    origin_text: [32]u8,
    resistance: Distance,
    resists: *Widget,
    attracts: *Widget,
    resize_step: Distance,
    spares_icons: *Widget,
    spares_dock: *Widget,
    opaque_move: *Widget,
    opaque_resize: *Widget,
    opaque_keyboard: *Widget,
    drag_maximized: *Widget,

    pub const title = N_("Window Handling Preferences");
    pub const description = N_("Window handling options. Initial placement style\nedge resistance, opaque move etc.");
    pub const icon = "whandling";

    /// The value of a setting, and what it is called here.
    const Choice = [2][:0]const u8;

    const placements = [_]Choice{
        .{ "auto", N_("Automatic") },
        .{ "random", N_("Random") },
        .{ "manual", N_("Manual") },
        .{ "cascade", N_("Cascade") },
        .{ "smart", N_("Smart") },
        .{ "center", N_("Center") },
    };

    const drags_of_maximized = [_]Choice{
        .{ "Move", N_("...changes its position (normal behavior)") },
        .{ "RestoreGeometry", N_("...restores its unmaximized geometry") },
        .{ "Unmaximize", N_("...considers the window now unmaximized") },
        .{ "NoMove", N_("...does not move the window") },
    };

    pub fn create(handling: *WindowHandling, host: *host_zig.Host) error{OutOfMemory}!void {
        try handling.createPlacement(host);

        const resistance = try host.addFrame(.{ .x = 238, .y = 6, .w = 127, .h = 92 }, N_("Edge Resistance"));
        resistance.frame.hint = tr("Edge resistance will make windows `resist'\nbeing moved further for the defined threshold\nwhen moved against other windows or the edges\nof the screen.");
        try handling.resistance.create(host, resistance.at(9, 20, 80, 15), 80, resistance.at(90, 22, 30, 15));
        handling.resists = try resistance.addRadio(resistance.at(9, 39, 107, 23), 0, N_("Resist"));
        handling.attracts = try resistance.addRadio(resistance.at(9, 62, 107, 23), 0, N_("Attract"));

        const resizing = try host.addFrame(.{ .x = 238, .y = 103, .w = 127, .h = 66 }, N_("Mod+Wheel"));
        _ = try host.panel.addLabel(resizing.at(5, 16, 118, 20), .{ .text = tr("Resize increment:"), .font = host.font });
        try handling.resize_step.create(host, resizing.at(9, 40, 80, 15), 100, resizing.at(90, 40, 30, 15));

        const maximizing = try host.addFrame(.{ .x = 372, .y = 6, .w = 140, .h = 92 }, N_("When maximizing..."));
        _ = try host.panel.addLabel(maximizing.at(10, 16, 120, 20), .{ .text = tr("...do not cover:"), .font = host.font });
        handling.spares_icons = try maximizing.addSwitch(maximizing.at(10, 36, 120, 25), N_("Icons"));
        handling.spares_dock = try maximizing.addSwitch(maximizing.at(10, 61, 120, 25), N_("The dock"));

        const contents = try host.addFrame(.{ .x = 372, .y = 103, .w = 140, .h = 118 }, N_("Opaque Move/Resize"));
        contents.frame.hint = tr("Whether the window contents or only a frame should\nbe displayed during a move or resize.\n");
        handling.opaque_move = try contents.addToggle(contents.at(11, 22, 54, 54), loadBoth(host, "nonopaque", "opaque"), "");
        handling.opaque_resize = try contents.addToggle(contents.at(75, 22, 54, 54), loadBoth(host, "noopaqueresize", "opaqueresize"), "");
        handling.opaque_keyboard = try contents.addSwitch(contents.at(11, 85, 122, 25), N_("by keyboard"));
        handling.opaque_keyboard.hint = tr("When selected, moving or resizing windows\nusing keyboard shortcuts will also display its\ncontent instead of just a frame.");

        const dragging = try host.addFrame(.{ .x = 8, .y = 172, .w = 357, .h = 49 }, N_("Dragging a maximized window..."));
        handling.drag_maximized = try addPopUp(dragging, dragging.at(15, 18, 328, 20), &drags_of_maximized);
    }

    fn createPlacement(handling: *WindowHandling, host: *host_zig.Host) error{OutOfMemory}!void {
        const group = try host.addFrame(.{ .x = 8, .y = 6, .w = 222, .h = 163 }, N_("Window Placement"));
        group.frame.hint = tr("How to place windows when they are first put\non screen.");
        handling.placement = try addPopUp(group, group.at(9, 19, 90, 20), &placements);
        _ = try host.panel.addLabel(group.at(100, 19, 50, 20), .{ .text = tr("Origin:"), .font = host.font, .alignment = .right });
        handling.origin = try host.panel.addLabel(group.at(150, 19, 69, 20), .{ .font = host.font, .alignment = .center });

        // The largest rectangle that looks like the screen and leaves space for the sliders
        const thickness = 12;
        const space: Rect = .{ .x = 9, .y = 45, .w = 204 - thickness - 1, .h = 109 - thickness - 1 };
        const number = c.XDefaultScreen(host.display);
        const screen_w = c.XDisplayWidth(host.display, number);
        const screen_h = c.XDisplayHeight(host.display, number);
        var w = @divTrunc(screen_w * space.h, screen_h);
        var h = space.h;
        if (w > space.w) {
            w = space.w;
            h = @divTrunc(screen_h * space.w, screen_w);
        }
        const x = space.x + @divTrunc(space.w - w, 2);
        const y = space.y + @divTrunc(space.h - h, 2);

        handling.preview_window = host.loadImage("smallwindow");
        handling.origin_x = try host.panel.addSlider(group.at(x, y + h + 1, w, thickness), .{ .min = 0, .max = screen_w, .value = 0 }, .init(handling, onOrigin));
        handling.origin_y = try host.panel.addSlider(group.at(x + w + 1, y, thickness, h), .{ .min = 0, .max = screen_h, .value = 0 }, .init(handling, onOrigin));
        handling.preview = try host.panel.addDrawing(group.at(x, y, w, h), .{ .context = handling, .paint = paintPreview });
    }

    fn addPopUp(group: host_zig.Group, place: Rect, comptime choices: []const Choice) error{OutOfMemory}!*Widget {
        var items: [choices.len]ui.PopUp.Item = undefined;
        for (&items, choices) |*item, choice| item.* = .{ .text = tr(choice[1]) };
        return group.host.panel.addPopUp(place, .{ .font = group.host.font, .items = &items }, null);
    }

    fn loadBoth(host: *host_zig.Host, normal: [*:0]const u8, selected: [*:0]const u8) ui.Button.Images {
        return .{ .normal = host.loadImage(normal), .selected = host.loadImage(selected), .edge = .sunken };
    }

    fn paintPreview(context: *anyopaque, canvas: render.Canvas, r: Rect) void {
        const handling: *const WindowHandling = @ptrCast(@alignCast(context));
        canvas.fill(r, .{ .red = 0x51, .green = 0x51, .blue = 0x71, .alpha = 255 });
        ui.drawRelief(canvas, r, .sunken);
        const x = r.x + 2 + inPreview(handling.origin_x, r.w);
        const y = r.y + 2 + inPreview(handling.origin_y, r.h);
        if (handling.preview_window) |image| {
            canvas.fill(.{ .x = x, .y = y, .w = image.width, .h = image.height }, ui.colors.gray);
            canvas.draw(image, x, y);
        } else {
            const window: Rect = .{ .x = x, .y = y, .w = 16, .h = 16 };
            canvas.fill(window, ui.colors.gray);
            ui.drawRelief(canvas, window, .raised);
        }
    }

    fn inPreview(slider: *const Widget, size: i32) i32 {
        return @divTrunc(slider.value() * (size - 3), slider.kind.slider.max);
    }

    fn onOrigin(handling: *WindowHandling, _: *Widget) void {
        const place = .{ handling.origin_x.value(), handling.origin_y.value() };
        handling.origin.setLabel(std.fmt.bufPrint(&handling.origin_text, "({d},{d})", place) catch unreachable);
        handling.preview.paint();
    }

    pub fn load(handling: *WindowHandling) error{OutOfMemory}!void {
        handling.placement.choose(wantedPlacement());

        const origin = originOfWindows() catch blk: {
            common.warning(@src(), tr("invalid data in option WindowPlaceOrigin. Using default (0,0)"), .{});
            break :blk .{ 0, 0 };
        };
        handling.origin_x.setValue(origin[0]);
        handling.origin_y.setValue(origin[1]);
        onOrigin(handling, handling.origin_x);

        handling.resistance.load("EdgeResistance");
        (if (settings.boolean("Attraction")) handling.attracts else handling.resists).select();
        handling.resize_step.load("ResizeIncrement");
        handling.drag_maximized.choose(wantedDrag());

        handling.opaque_move.setSelected(settings.boolean("OpaqueMove"));
        handling.opaque_resize.setSelected(settings.boolean("OpaqueResize"));
        handling.opaque_keyboard.setSelected(settings.boolean("OpaqueMoveResizeKeyboard"));
        handling.spares_icons.setSelected(settings.boolean("NoWindowOverIcons"));
        handling.spares_dock.setSelected(settings.boolean("NoWindowOverDock"));
    }

    fn originOfWindows() error{Invalid}![2]c_int {
        const texts = try settings.texts(2, "WindowPlaceOrigin") orelse return .{ 0, 0 };
        var origin: [2]c_int = undefined;
        for (&origin, texts) |*value, text| value.* = c.atoi(text orelse return error.Invalid);
        return origin;
    }

    fn wantedPlacement() usize {
        const wanted = settings.string("WindowPlacement") orelse return 0;
        return indexOf(&placements, wanted) orelse {
            common.warning(@src(), tr("bad option value %s in WindowPlacement. Using default value"), .{wanted.ptr});
            return 0;
        };
    }

    fn wantedDrag() usize {
        const name = "DragMaximizedWindow";
        const wanted = settings.string(name) orelse return 0;
        return indexOf(&drags_of_maximized, wanted) orelse {
            common.warning(@src(), tr("bad value %s for option %s"), .{ wanted.ptr, name });
            return 0;
        };
    }

    fn indexOf(choices: []const Choice, wanted: []const u8) ?usize {
        for (choices, 0..) |choice, i| if (settings.eql(choice[0], wanted)) return i;
        return null;
    }

    pub fn store(handling: *WindowHandling) void {
        settings.setBoolean("NoWindowOverIcons", handling.spares_icons.isSelected());
        settings.setBoolean("NoWindowOverDock", handling.spares_dock.isSelected());
        settings.setBoolean("OpaqueMove", handling.opaque_move.isSelected());
        settings.setBoolean("OpaqueResize", handling.opaque_resize.isSelected());
        settings.setBoolean("OpaqueMoveResizeKeyboard", handling.opaque_keyboard.isSelected());

        settings.setString("WindowPlacement", placements[handling.placement.choice()][0]);
        var x: [16]u8 = undefined;
        var y: [16]u8 = undefined;
        settings.setTexts("WindowPlaceOrigin", &.{
            std.fmt.bufPrintSentinel(&x, "{d}", .{handling.origin_x.value()}, 0) catch unreachable,
            std.fmt.bufPrintSentinel(&y, "{d}", .{handling.origin_y.value()}, 0) catch unreachable,
        });

        settings.setInteger("EdgeResistance", handling.resistance.slider.value());
        settings.setBoolean("Attraction", handling.attracts.isSelected());
        settings.setInteger("ResizeIncrement", handling.resize_step.slider.value());
        settings.setString("DragMaximizedWindow", drags_of_maximized[handling.drag_maximized.choice()][0]);
    }
};

/// A slider with its value beside it.
const Distance = struct {
    slider: *Widget,
    label: *Widget,
    text: [16]u8,

    fn create(distance: *Distance, host: *host_zig.Host, place: Rect, max: i32, label_place: Rect) error{OutOfMemory}!void {
        distance.slider = try host.panel.addSlider(place, .{ .min = 0, .max = max, .value = 0 }, .init(distance, onChange));
        distance.label = try host.panel.addLabel(label_place, .{ .font = host.font });
    }

    fn load(distance: *Distance, name: [*:0]const u8) void {
        distance.slider.setValue(settings.integer(name));
        onChange(distance, distance.slider);
    }

    fn onChange(distance: *Distance, slider: *Widget) void {
        const value = slider.value();
        distance.label.setLabel(if (value == 0) tr("OFF") else std.fmt.bufPrint(&distance.text, "{d}", .{value}) catch unreachable);
    }
};
