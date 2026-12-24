//! JPEG XL files, with libjxl.

const std = @import("std");
const c = @import("formats_c");
const Image = @import("image.zig").Image;

/// Libjxl returns this for all errors, without saying more.
fn check(status: c.JxlDecoderStatus) error{BadImage}!void {
    if (status != c.JXL_DEC_SUCCESS) return error.BadImage;
}

/// Of an animation, only the first image.
pub fn load(file: []const u8) error{ OutOfMemory, BadImage }!*Image {
    const decoder = c.JxlDecoderCreate(null) orelse return error.OutOfMemory;
    defer c.JxlDecoderDestroy(decoder);
    try check(c.JxlDecoderSubscribeEvents(decoder, c.JXL_DEC_BASIC_INFO | c.JXL_DEC_FULL_IMAGE));
    try check(c.JxlDecoderSetInput(decoder, file.ptr, file.len));

    if (c.JxlDecoderProcessInput(decoder) != c.JXL_DEC_BASIC_INFO) return error.BadImage;
    var info: c.JxlBasicInfo = undefined;
    try check(c.JxlDecoderGetBasicInfo(decoder, &info));

    if (c.JxlDecoderProcessInput(decoder) != c.JXL_DEC_NEED_IMAGE_OUT_BUFFER) return error.BadImage;
    const image = try Image.create(info.xsize, info.ysize, if (info.alpha_bits > 0) .rgba else .rgb);
    errdefer image.release();
    const format: c.JxlPixelFormat = .{
        .num_channels = @intCast(image.channels()),
        .data_type = c.JXL_TYPE_UINT8,
        .endianness = c.JXL_NATIVE_ENDIAN,
        .@"align" = 0,
    };
    const bytes = image.bytes();
    try check(c.JxlDecoderSetImageOutBuffer(decoder, &format, bytes.ptr, bytes.len));

    if (c.JxlDecoderProcessInput(decoder) != c.JXL_DEC_FULL_IMAGE) return error.BadImage;
    return image;
}

test "load" {
    // One pixel, lossless
    const file = "\x00\x00\x00\x0c\x4a\x58\x4c\x20\x0d\x0a\x87\x0a\x00\x00\x00\x14\x66\x74\x79\x70\x6a\x78\x6c\x20\x00\x00\x00\x00\x6a\x78\x6c\x20\x00\x00\x00\x09\x6a\x78\x6c\x6c\x0a\x00\x00\x00\x26\x6a\x78\x6c\x63\xff\x0a\x00\x10\xfc\x40\x02\x08\x00\x01\x00\x44\x00\x4b\x18\x8b\x15\x42\x8a\x74\x2f\x1e\x60\x2f\x32\x52\x8c\x9c\xa5\x05";
    const image = try load(file);
    defer image.release();
    try std.testing.expectEqual(1, image.width);
    try std.testing.expectEqual(.rgb, image.format);
    try std.testing.expectEqualSlices(u8, &.{ 0xc8, 0x64, 0x32 }, image.bytes());
    for ([_]usize{ 0, 2, 10, file.len - 4 }) |len| try std.testing.expectError(error.BadImage, load(file[0..len]));
}
