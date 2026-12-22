//! WMData: a counted reference to some bytes, for selections and drag and drop.

const std = @import("std");
const cast = @import("cast").cast;
const common = @import("common.zig");
const memory = @import("memory.zig");
const gpa = common.gpa;

const FreeDataProc = fn (?*anyopaque) callconv(.c) void;

const Data = struct {
    bytes: ?*anyopaque,
    length: c_uint,
    destructor: ?*const FreeDataProc,
    /// The bits in a unit: 0, 8, 16 or 32
    format: c_uint = 0,
    references: u32 = 1,
};

export fn WMCreateDataWithBytes(bytes: [*]const u8, length: c_uint) *Data {
    const copy: [*]u8 = @ptrCast(memory.wmalloc(length));
    @memcpy(copy[0..length], bytes);
    return WMCreateDataWithBytesNoCopy(copy, length, &memory.wfree);
}

/// The destructor may be null.
export fn WMCreateDataWithBytesNoCopy(bytes: ?*anyopaque, length: c_uint, destructor: ?*const FreeDataProc) *Data {
    const data = gpa.create(Data) catch common.oom();
    data.* = .{ .bytes = bytes, .length = length, .destructor = destructor };
    return data;
}

export fn WMRetainData(data: *Data) *Data {
    data.references += 1;
    return data;
}

export fn WMReleaseData(data: *Data) void {
    data.references -= 1;
    if (data.references > 0) return;
    if (data.destructor) |destroy| destroy(data.bytes);
    gpa.destroy(data);
}

export fn WMDataBytes(data: *const Data) ?*const anyopaque {
    return data.bytes;
}

export fn WMGetDataLength(data: *const Data) c_uint {
    return data.length;
}

export fn WMSetDataFormat(data: *Data, format: c_uint) void {
    data.format = format;
}

export fn WMGetDataFormat(data: *const Data) c_uint {
    return data.format;
}

test "data" {
    const data = WMCreateDataWithBytes("abc", 3);
    WMSetDataFormat(data, 8);
    WMReleaseData(WMRetainData(data));
    const bytes: [*]const u8 = @ptrCast(WMDataBytes(data).?);
    try std.testing.expectEqualStrings("abc", bytes[0..cast(usize, WMGetDataLength(data))]);
    try std.testing.expectEqual(8, WMGetDataFormat(data));
    WMReleaseData(data);
}
