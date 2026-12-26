//! What happens when the mouse goes to a corner of the screen.

const std = @import("std");
const common = @import("common.zig");
const host_zig = @import("host.zig");
const settings = @import("settings.zig");
const render = @import("render");
const ui = @import("ui");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const N_ = common.N_;
const Widget = ui.Widget;

export fn InitHotCornerShortcuts(parent: ?*anyopaque) *c.Panel {
    return host_zig.Section(HotCorners).add(parent);
}

const HotCorners = struct {
    is_on: *Widget,
    size: *Widget,
    size_label: *Widget,
    size_text: [64]u8,
    delay_buttons: [delays.len]*Widget,
    delay: *Widget,
    /// It comes from one of the buttons.
    delay_is_chosen: bool,
    /// The commands, in the order of the setting: from the left to the right, then the lower ones.
    actions: [4]*Widget,

    pub const title = N_("Hot Corner Shortcut Preferences");
    pub const description = N_("Choose actions to perform when you move the\nmouse pointer to the screen corners.");
    pub const icon = "hotcorners";

    /// In milliseconds.
    const delays = [_]c_int{ 0, 250, 500, 750, 1000 };
    const default_delay = 250;

    /// For a corner without a command.
    const no_action = "None";

    pub fn create(corners: *HotCorners, host: *host_zig.Host) error{OutOfMemory}!void {
        corners.delay_is_chosen = false;

        const main = try host.addFrame(.{ .x = 15, .y = 17, .w = 240, .h = 53 }, "");
        corners.is_on = try main.addSwitch(main.at(15, 12, 150, 30), N_("Enable Hot Corners"));

        const size = try host.addFrame(.{ .x = 15, .y = 77, .w = 240, .h = 40 }, N_("Hot Corner Edge"));
        corners.size = try host.panel.addSlider(size.at(15, 18, 80, 15), .{ .min = 2, .max = 10, .value = 2 }, .init(corners, onSize));
        corners.size_label = try host.panel.addLabel(size.at(105, 18, 100, 15), .{ .font = host.font });

        const instructions = try host.addFrame(.{ .x = 15, .y = 130, .w = 240, .h = 95 }, "");
        _ = try host.panel.addLabel(instructions.at(15, 10, 200, 70), .{
            .text = tr("Instructions:\n\n - assign command to corner\n - or leave it empty\n"),
            .font = host.font,
        });

        const delay = try host.addFrame(.{ .x = 265, .y = 10, .w = 245, .h = 60 }, N_("Hot Corner Delay"));
        for (&corners.delay_buttons, 0..) |*button, i| {
            const x: i32 = @intCast(12 + 30 * i);
            button.* = try delay.addPicture(delay.at(x, 25, 25, 25), 0, host.loadChoice("timer", i), .init(corners, onDelayButton));
        }
        corners.delay = try host.panel.addField(delay.at(165, 28, 36, 20), host.font, "", true);
        corners.delay.action = .init(corners, onDelayTyped);
        _ = try host.panel.addLabel(delay.at(205, 32, 36, 16), .{ .text = tr("ms"), .font = host.fontOfSize(10), .color = ui.colors.dark_gray });

        const actions = try host.addFrame(.{ .x = 265, .y = 77, .w = 245, .h = 148 }, N_("Hot Corner Actions"));
        const picture = host.loadImage(icon);
        defer if (picture) |image| image.release();
        for (&corners.actions, 0..) |*field, i| {
            const y: i32 = @intCast(30 * i);
            _ = try host.panel.addLabel(actions.at(10, 18 + y, 24, 24), .{ .font = host.font, .image = if (picture) |image| try quarterOf(image, i) else null });
            // The last one is a bit higher
            const top: i32 = if (i == 3) 107 else 20 + y;
            field.* = try host.panel.addField(actions.at(50, top, 180, 20), host.font, "", true);
        }
    }

    fn quarterOf(image: *render.Image, corner: usize) error{OutOfMemory}!*render.Image {
        const w = @divTrunc(image.width, 2);
        const h = @divTrunc(image.height, 2);
        const x = if (corner % 2 == 0) 0 else w;
        const y = if (corner < 2) 0 else h;
        return @ptrCast(c.RGetSubImage(@ptrCast(image), x, y, @intCast(w), @intCast(h)) orelse return error.OutOfMemory);
    }

    fn onSize(corners: *HotCorners, _: *Widget) void {
        const size = corners.size.value();
        const buffer = &corners.size_text;
        // Some languages have different words for few and for many
        const format = if (size <= 4) tr("%i pixels") else tr("%i pixels ");
        _ = c.snprintf(buffer, buffer.len, format, size);
        corners.size_label.setLabel(std.mem.sliceTo(buffer, 0));
    }

    pub fn load(corners: *HotCorners) error{OutOfMemory}!void {
        const delay = if (settings.isSet("HotCornerDelay")) settings.integer("HotCornerDelay") else default_delay;
        try corners.showDelay(delay);
        for (delays, corners.delay_buttons) |value, button| if (value == delay) {
            button.select();
            button.click();
        };

        corners.size.setValue(settings.integer("HotCornerEdge"));
        onSize(corners, corners.size);
        corners.is_on.setSelected(settings.boolean("HotCorners"));

        const actions = settings.texts(corners.actions.len, "HotCornerActions") catch return warnOfActions();
        for (corners.actions, actions orelse return) |field, action| {
            const command = action orelse {
                warnOfActions();
                continue;
            };
            if (!settings.eql(command, no_action)) try field.setText(command);
        }
    }

    fn warnOfActions() void {
        common.warning(@src(), tr("invalid data in option HotCornerActions."), .{});
    }

    fn showDelay(corners: *HotCorners, delay: c_int) error{OutOfMemory}!void {
        var buffer: [16]u8 = undefined;
        try corners.delay.setText(std.fmt.bufPrint(&buffer, "{d}", .{delay}) catch unreachable);
    }

    fn onDelayButton(corners: *HotCorners, pushed: *Widget) void {
        corners.delay_is_chosen = true;
        for (delays, corners.delay_buttons) |delay, button| {
            if (button == pushed) corners.showDelay(delay) catch common.oom();
        }
    }

    fn onDelayTyped(corners: *HotCorners, _: *Widget) void {
        if (!corners.delay_is_chosen) return;
        for (corners.delay_buttons) |button| button.setSelected(false);
        corners.delay_is_chosen = false;
    }

    pub fn store(corners: *HotCorners) void {
        settings.setBoolean("HotCorners", corners.is_on.isSelected());
        settings.setInteger("HotCornerDelay", settings.parse(corners.delay.text()));
        settings.setInteger("HotCornerEdge", corners.size.value());
        var commands: [4][*:0]const u8 = undefined;
        for (&commands, corners.actions) |*command, field| {
            const text = if (field.text().len > 0) field.text() else no_action;
            command.* = gpa.dupeSentinel(u8, text, 0) catch common.oom();
        }
        defer for (commands) |command| gpa.free(std.mem.span(command));
        settings.setTexts("HotCornerActions", &commands);
    }
};
