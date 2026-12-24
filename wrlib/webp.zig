//! WebP files, with libwebp.

const std = @import("std");
const c = @import("formats_c");
const common = @import("common.zig");
const Image = @import("image.zig").Image;

const Status = c.VP8StatusCode;

fn describe(status: Status, buffer: *[128]u8) [*:0]const u8 {
    const reason = switch (status) {
        c.VP8_STATUS_OUT_OF_MEMORY => "out of memory",
        c.VP8_STATUS_INVALID_PARAM => "invalid parameter",
        c.VP8_STATUS_BITSTREAM_ERROR => "error in the bitstream",
        c.VP8_STATUS_UNSUPPORTED_FEATURE => "feature is not supported",
        c.VP8_STATUS_SUSPENDED => "operation suspended",
        c.VP8_STATUS_USER_ABORT => "aborted by user",
        c.VP8_STATUS_NOT_ENOUGH_DATA => "not enough data",
        else => {
            _ = c.snprintf(buffer, buffer.len, common.translate("unknown status code %d"), status);
            return @ptrCast(buffer);
        },
    };
    return common.translate(reason);
}

/// The path is for messages.
pub fn load(file: []const u8, path: [*:0]const u8) error{ OutOfMemory, BadImage }!*Image {
    // The start of a file that has an image
    if (file.len < 20) return error.BadImage;

    var features: c.WebPBitstreamFeatures = undefined;
    const status = c.WebPGetFeatures(file.ptr, file.len, &features);
    if (status != c.VP8_STATUS_OK) {
        var buffer: [128]u8 = undefined;
        common.message("wrlib: could not get features from WebP file \"%s\", %s\n", .{ path, describe(status, &buffer) });
        return error.BadImage;
    }

    const alpha = features.has_alpha != 0;
    const image = try Image.create(@intCast(features.width), @intCast(features.height), if (alpha) .rgba else .rgb);
    errdefer image.release();
    const decode = if (alpha) &c.WebPDecodeRGBAInto else &c.WebPDecodeRGBInto;
    const bytes = image.bytes();
    if (decode(file.ptr, file.len, bytes.ptr, bytes.len, @intCast(image.w() * image.channels())) == null) {
        common.message("wrlib: failed to decode WebP from file \"%s\"\n", .{path});
        return error.BadImage;
    }
    return image;
}

test "load" {
    const lossless = "RIFF\x1e\x00\x00\x00WEBPVP8L\x11\x00\x00\x00\x2f\x00\x00\x00\x10\x07\x50\xb2\x22\x57\xa6\x80\x81\x88\xe8\x7f\x00\x00";
    const image = try load(lossless, "test");
    defer image.release();
    try std.testing.expectEqual(1, image.width);
    try std.testing.expectEqualSlices(u8, &.{ 0xc8, 0x64, 0x32, 0x80 }, image.bytes());
    try std.testing.expectError(error.BadImage, load(lossless[0..19], "test"));
}
