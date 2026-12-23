//! Icons from files, for dialogs.

const common = @import("common.zig");
const c = common.c;
const render = @import("render");

/// Not larger than this, on a background of this color.
pub fn load(context: *c.RContext, path: [*:0]const u8, color: render.Color, w: i32, h: i32) ?*render.Image {
    var image = c.RLoadImage(context, path, 0) orelse return null;
    const old_w: i32 = image.*.width;
    const old_h: i32 = image.*.height;
    if (old_w > w or old_h > h) {
        var new_w = old_w;
        var new_h = old_h;
        if (new_w > w) {
            new_w = w;
            new_h = @divTrunc(w * old_h, old_w);
        }
        if (new_h > h) {
            new_w = @divTrunc(h * old_w, old_h);
            new_h = h;
        }
        const scaled = c.RScaleImage(image, @intCast(@max(1, new_w)), @intCast(@max(1, new_h)));
        c.RReleaseImage(image);
        image = scaled orelse return null;
    }
    const background: c.RColor = .{ .red = color.red, .green = color.green, .blue = color.blue, .alpha = 0 };
    c.RCombineImageWithColor(image, &background);
    return @ptrCast(image);
}
