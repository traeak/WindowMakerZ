//! Loading and saving images: finds out the format, and remembers small
//! images. Other libraries do most of the formats, see the C files.

const std = @import("std");
const common = @import("common.zig");
const config = @import("config");
const image_zig = @import("image.zig");
const png = @import("png.zig");
const pnm = @import("pnm.zig");
const x11 = @import("x11.zig");
const xpm = @import("xpm.zig");
const Image = image_zig.Image;
const Dir = std.Io.Dir;
const gpa = common.gpa;
const io = common.io;

const Context = x11.Context;

extern fn RLoadJPEG(path: [*:0]const u8) ?*Image;
extern fn RLoadJXL(path: [*:0]const u8) ?*Image;
extern fn RLoadWEBP(path: [*:0]const u8) ?*Image;

extern fn RSaveJPEG(image: *Image, path: [*:0]const u8, title: ?[*:0]const u8) c_int;
extern fn RSaveRawJPEG(image: *Image, title: ?[*:0]const u8, out: *[*]u8, len: *usize) c_int;

const Kind = enum {
    xpm,
    ppm,
    png,
    jpeg,
    jxl,
    webp,

    fn enabled(comptime kind: Kind) bool {
        return switch (kind) {
            .xpm, .ppm => true,
            else => @hasDecl(config, "USE_" ++ kind.name()),
        };
    }

    fn name(comptime kind: Kind) [:0]const u8 {
        return comptime name: {
            var upper = @tagName(kind)[0..].*;
            for (&upper) |*c| c.* = std.ascii.toUpper(c.*);
            const final = upper;
            break :name &final;
        };
    }

    fn of(start: []const u8) ?Kind {
        const signatures = [_]struct { []const u8, Kind }{
            .{ "/* XPM */", .xpm },
            .{ "\x89PNG\r\n\x1a\n", .png },
            .{ "\xff\xd8", .jpeg },
            .{ "\xff\x0a", .jxl },
            .{ "\x00\x00\x00\x0cJXL \r\n\x87\n", .jxl },
        };
        for (signatures) |s| if (std.mem.startsWith(u8, start, s[0])) return s[1];
        if (start.len >= 3 and start[0] == 'P' and start[1] >= '1' and start[1] <= '6' and
            std.mem.findScalar(u8, "\n \t\r", start[2]) != null) return .ppm;
        if (start.len >= 16 and std.mem.startsWith(u8, start, "RIFF") and std.mem.eql(u8, start[8..15], "WEBPVP8") and
            std.mem.findScalar(u8, " LX", start[15]) != null) return .webp;
        return null;
    }
};

fn identify(path: []const u8) error{ Open, Read }!?Kind {
    var buffer: [16]u8 = undefined;
    const start = Dir.cwd().readFile(io, path, &buffer) catch |e| return switch (e) {
        error.IsDir, error.InputOutput => error.Read,
        else => error.Open,
    };
    return .of(start);
}

/// Null if there is no such file format.
export fn RGetImageFileFormat(path: [*:0]const u8) ?[*:0]const u8 {
    const kind = identify(std.mem.span(path)) catch |e| {
        common.RErrorCode = common.code(e);
        return null;
    };
    switch (kind orelse return null) {
        inline else => |k| return if (k.enabled()) k.name() else null,
    }
}

/// PNM is what PBM, PGM and PPM have in common.
const supported: [:null]const ?[*:0]const u8 = list: {
    var names: [:null]const ?[*:0]const u8 = &.{ "XPM", "PNM", "PPM" };
    for ([_]Kind{ .png, .jpeg, .jxl, .webp }) |kind| {
        if (kind.enabled()) names = names ++ .{kind.name()};
    }
    break :list names;
};

export fn RSupportedFileFormats() [*:null]const ?[*:0]const u8 {
    return supported.ptr;
}

fn readFile(path: []const u8) ?[]u8 {
    return Dir.cwd().readFileAlloc(io, path, gpa, .unlimited) catch |e| {
        common.RErrorCode = if (e == error.OutOfMemory) .no_memory else .read;
        return null;
    };
}

fn loadText(path: []const u8, comptime parse: fn ([]const u8) error{ OutOfMemory, BadImage }!*Image) ?*Image {
    const text = readFile(path) orelse return null;
    defer gpa.free(text);
    return parse(text) catch |e| common.failed(common.code(e));
}

extern "c" fn atof(text: [*:0]const u8) f64;

fn loadPng(context: *const Context, path: []const u8) ?*Image {
    const file = readFile(path) orelse return null;
    defer gpa.free(file);
    const gamma = x11.screenGamma(context) orelse if (std.c.getenv("DISPLAY_GAMMA")) |text| gamma: {
        const value = atof(text);
        break :gamma if (value < 1.0e-3) 1 else value;
    } else 2.2;
    return png.load(file, gamma) catch |e| common.failed(common.code(e));
}

fn load(context: *Context, path: [:0]const u8) ?*Image {
    const kind = identify(path) catch |e| return common.failed(common.code(e));
    if (kind) |known| switch (known) {
        inline else => |k| if (comptime k.enabled()) return switch (k) {
            .xpm => loadText(path, xpm.load),
            .ppm => loadText(path, pnm.load),
            .png => loadPng(context, path),
            .jpeg => RLoadJPEG(path),
            .jxl => RLoadJXL(path),
            .webp => RLoadWEBP(path),
        },
    };
    return common.failed(.bad_format);
}

/// The images that were loaded last, as they are often needed again.
const Cache = struct {
    entries: std.ArrayList(Entry) = .empty,
    /// Both can be changed with an environment variable, null before the first use.
    max_entries: ?usize = null,
    /// In pixels, 0 for any size.
    max_size: usize = 0,

    const Entry = struct {
        path: []const u8,
        modified: std.Io.Timestamp,
        size: u64,
        image: *Image,

        fn free(entry: Entry) void {
            gpa.free(entry.path);
            entry.image.release();
        }
    };

    fn setting(name: [*:0]const u8, default: usize, max: usize) usize {
        const text = std.c.getenv(name) orelse return default;
        const value = std.fmt.parseInt(i64, std.mem.trim(u8, std.mem.span(text), " \t"), 0) catch return default;
        return @intCast(std.math.clamp(value, 0, @as(i64, @intCast(max))));
    }

    fn limit(cache: *Cache) usize {
        return cache.max_entries orelse {
            cache.max_size = setting("RIMAGE_CACHE_SIZE", 64 * 64, 256 * 256);
            cache.max_entries = setting("RIMAGE_CACHE", 8, 256);
            return cache.max_entries.?;
        };
    }

    fn find(cache: *Cache, path: []const u8, stat: std.Io.File.Stat) ?*Image {
        for (cache.entries.items, 0..) |entry, i| {
            if (!std.mem.eql(u8, entry.path, path)) continue;
            // The one that was used last is at the end
            const found = cache.entries.orderedRemove(i);
            if (found.modified.nanoseconds != stat.mtime.nanoseconds or found.size != stat.size) {
                found.free();
                return null;
            }
            cache.entries.appendAssumeCapacity(found);
            return found.image;
        }
        return null;
    }

    fn add(cache: *Cache, path: []const u8, stat: std.Io.File.Stat, image: *const Image) error{OutOfMemory}!void {
        const max = cache.limit();
        if (max == 0 or (cache.max_size != 0 and image.w() * image.h() > cache.max_size)) return;
        try cache.entries.ensureTotalCapacity(gpa, max);
        const name = try gpa.dupe(u8, path);
        errdefer gpa.free(name);
        const copy = try image.clone();
        if (cache.entries.items.len == max) cache.entries.orderedRemove(0).free();
        cache.entries.appendAssumeCapacity(.{ .path = name, .modified = stat.mtime, .size = stat.size, .image = copy });
    }

    fn clear(cache: *Cache) void {
        for (cache.entries.items) |entry| entry.free();
        cache.entries.deinit(gpa);
        cache.* = .{};
    }
};

var loaded: Cache = .{};

pub fn releaseCache() void {
    loaded.clear();
}

/// The number was for formats with several images in a file. There are none now.
export fn RLoadImage(context: *Context, path_c: [*:0]const u8, _: c_int) ?*Image {
    const path = std.mem.span(path_c);
    // Before it is read: if it changes meanwhile it is loaded again next time
    const stat = Dir.cwd().statFile(io, path, .{}) catch return common.failed(.open);
    if (loaded.find(path, stat)) |image| return image_zig.RCloneImage(image);
    const image = load(context, path) orelse return null;
    loaded.add(path, stat, image) catch {};
    return image;
}

fn saveXpm(image: *const Image, path: []const u8) !void {
    // Nobody shall see half of a file
    var file = Dir.cwd().createFileAtomic(io, path, .{ .replace = true }) catch return error.Open;
    defer file.deinit(io);
    var buffer: [4096]u8 = undefined;
    var writer = file.file.writer(io, &buffer);
    try xpm.save(image, &writer.interface);
    try writer.interface.flush();
    file.replace(io) catch return error.WriteFailed;
}

fn writeFile(path: []const u8, contents: []const u8) !void {
    const file = Dir.cwd().createFile(io, path, .{}) catch return error.Open;
    defer file.close(io);
    file.writeStreamingAll(io, contents) catch return error.WriteFailed;
}

fn failed(e: anyerror) c_int {
    common.RErrorCode = common.code(e);
    return 0;
}

const SaveFormat = enum { png, jpg, jpeg, xpm };

fn saveFormat(name: [*:0]const u8) ?SaveFormat {
    for (std.enums.values(SaveFormat)) |known| {
        if (std.ascii.eqlIgnoreCase(std.mem.span(name), @tagName(known))) return known;
    }
    return null;
}

/// The format is the usual ending of the file name, without the dot. Not all
/// of them can have a title. Returns 0 if it fails.
export fn RSaveTitledImage(image: *Image, path: [*:0]const u8, format: [*:0]const u8, title: ?[*:0]const u8) c_int {
    switch (saveFormat(format) orelse {
        common.RErrorCode = .bad_format;
        return 0;
    }) {
        .png => {
            const file = png.save(image, title) catch |e| return failed(e);
            defer gpa.free(file);
            writeFile(std.mem.span(path), file) catch |e| return failed(e);
            return 1;
        },
        .jpg, .jpeg => return RSaveJPEG(image, path, title),
        .xpm => {},
    }
    saveXpm(image, std.mem.span(path)) catch |e| return failed(e);
    return 1;
}

export fn RSaveImage(image: *Image, path: [*:0]const u8, format: [*:0]const u8) c_int {
    return RSaveTitledImage(image, path, format, null);
}

/// What would be in the file. To be released with free().
export fn RSaveRawImage(image: *Image, format: [*:0]const u8, out: *[*]u8, len: *usize) c_int {
    switch (saveFormat(format) orelse .xpm) {
        .png => {
            const file = png.save(image, null) catch |e| return failed(e);
            out.* = file.ptr;
            len.* = file.len;
            return 1;
        },
        .jpg, .jpeg => return RSaveRawJPEG(image, null, out, len),
        .xpm => {},
    }
    common.RErrorCode = .bad_format;
    return 0;
}
