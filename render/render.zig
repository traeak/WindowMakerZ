//! Draws what the window manager shows into images in memory. Knows nothing about
//! X: how an image gets to the screen is the business of the caller.

const canvas = @import("canvas.zig");
const text = @import("text.zig");
const image = @import("image");

pub const Image = image.Image;
pub const Color = image.Color;
pub const Canvas = canvas.Canvas;
pub const Rect = canvas.Rect;
pub const Font = text.Font;
pub const FontSettings = text.Settings;
pub const setFontSettings = text.setSettings;

test {
    _ = canvas;
    _ = text;
}
