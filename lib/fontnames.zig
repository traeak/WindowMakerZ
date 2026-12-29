//! What the names of fonts mean in the settings: those of fontconfig, those of the X server, and
//! those that say too little.

const std = @import("std");
const render = @import("render");

const last_resort = "sans serif:pixelsize=12";
/// In pixels. No screen has room for a menu with larger letters.
const largest_size = 500;
/// If the user has set an impossible one.
const usual_size = 12;

pub const Weight = enum { normal, bold };

/// What the user has set for all programs.
pub const Settings = struct {
    names: std.EnumArray(Weight, [:0]const u8),
    /// For fonts whose name has none, in pixels.
    size: c_int,
    antialias: bool,
};

/// `common` has the headers of the program as `c`, and its `gpa`, `oom`, `warning` and `wingsText`.
/// `settings` is a function.
pub fn Fonts(comptime common: type, comptime settings: fn () Settings) type {
    return struct {
        const c = common.c;
        const gpa = common.gpa;
        const warning = common.warning;
        const wingsText = common.wingsText;
        extern "c" fn XftXlfdParse(name: [*:0]const u8, ignore_scalable: c_int, complete: c_int) ?*c.FcPattern;

        /// They stay open.
        var opened: std.StringHashMapUnmanaged(Loaded) = .empty;

        /// One for the text of the program itself. Size 0 is the usual one.
        pub fn load(weight: Weight, size: c_int) ?Loaded {
            const wanted = withSize(settings().names.get(weight), size);
            defer gpa.free(wanted);
            return keep(wanted) orelse {
                warning(@src(), wingsText("could not load font: %s."), .{wanted.ptr});
                return null;
            };
        }

        /// Any font. It stays open for others who want the same.
        pub fn keep(wanted: [:0]const u8) ?Loaded {
            const name = usable(wanted);
            if (opened.get(name)) |loaded| {
                gpa.free(name);
                return loaded;
            }
            const font = render.Font.open(name) catch {
                gpa.free(name);
                return null;
            };
            opened.put(gpa, name, .{ .name = name, .font = font }) catch common.oom();
            return .{ .name = name, .font = font };
        }

        /// Any font. The caller has to close it.
        pub fn open(name: [:0]const u8) ?*render.Font {
            const own = usable(name);
            defer gpa.free(own);
            return render.Font.open(own) catch null;
        }

        /// Free it. A negative size leaves the name without one, if it has none.
        fn withSize(name: [:0]const u8, size: c_int) [:0]u8 {
            const pattern = parse(name) orelse fallback: {
                warning(@src(), wingsText("could not load font spec: %s."), .{name.ptr});
                const new = c.FcPatternCreate() orelse common.oom();
                _ = c.FcPatternAddString(new, "family", last_resort);
                break :fallback new;
            };
            defer c.FcPatternDestroy(pattern);
            if (size > 0) {
                _ = c.FcPatternDel(pattern, "pixelsize");
                _ = c.FcPatternAddDouble(pattern, "pixelsize", @floatFromInt(size));
            } else if (size == 0 and !has(pattern, "size") and !has(pattern, "pixelsize")) addUsualSize(pattern);
            return unparse(pattern);
        }

        /// Something that Pango can open: it ends the program if there is no family. Free it.
        fn usable(name: [:0]const u8) [:0]u8 {
            const old = if (std.mem.startsWith(u8, name, "-")) old: {
                const pattern = fromOldName(name);
                defer c.FcPatternDestroy(pattern);
                break :old unparse(pattern);
            } else gpa.dupeSentinel(u8, name, 0) catch common.oom();
            defer gpa.free(old);
            const new = complete(old);
            if (settings().antialias or std.mem.find(u8, new, ":antialias=") != null) return new;
            defer gpa.free(new);
            return std.mem.concatWithSentinel(gpa, u8, &.{ new, ":antialias=false" }, 0) catch common.oom();
        }

        /// With a family and without an impossible size.
        fn complete(name: [:0]const u8) [:0]u8 {
            if (c.FcNameParse(name)) |pattern| {
                defer c.FcPatternDestroy(pattern);
                const has_family = has(pattern, "family");
                const has_size = isPossibleSize(pattern, "pixelsize") and isPossibleSize(pattern, "size");
                if (!has_family) _ = c.FcPatternAddString(pattern, "family", "sans serif");
                if (!has_size) {
                    warning(@src(), wingsText("font \"%s\" has an impossible size"), .{name.ptr});
                    _ = c.FcPatternDel(pattern, "size");
                    _ = c.FcPatternDel(pattern, "pixelsize");
                    addUsualSize(pattern);
                }
                if (!has_family or !has_size) return unparse(pattern);
            }
            return gpa.dupeSentinel(u8, name, 0) catch common.oom();
        }

        fn parse(name: [:0]const u8) ?*c.FcPattern {
            return if (std.mem.startsWith(u8, name, "-")) fromOldName(name) else c.FcNameParse(name);
        }

        /// Those of the X server start with "-". Of a list, only the first one counts.
        fn fromOldName(name: [:0]const u8) *c.FcPattern {
            // It is for several sizes, which is not supported anymore
            if (std.mem.findScalar(u8, name, '%') == null) {
                const end = std.mem.findScalar(u8, name, ',') orelse name.len;
                const first = gpa.dupeSentinel(u8, name[0..end], 0) catch common.oom();
                defer gpa.free(first);
                if (XftXlfdParse(first, c.False, c.False)) |pattern| return pattern;
                warning(@src(), wingsText("invalid font: %s. Trying '%s'"), .{ name.ptr, @as([*:0]const u8, last_resort) });
            }
            return c.FcNameParse(last_resort) orelse common.oom();
        }

        fn unparse(pattern: *c.FcPattern) [:0]u8 {
            const name: [*:0]u8 = c.FcNameUnparse(pattern) orelse common.oom();
            defer c.FcStrFree(name);
            return gpa.dupeSentinel(u8, std.mem.span(name), 0) catch common.oom();
        }

        fn has(pattern: *c.FcPattern, property: [*:0]const u8) bool {
            var value: c.FcValue = undefined;
            return c.FcPatternGet(pattern, property, 0, &value) == c.FcResultMatch;
        }

        fn isPossibleSize(pattern: *c.FcPattern, property: [*:0]const u8) bool {
            var size: f64 = 0;
            return c.FcPatternGetDouble(pattern, property, 0, &size) != c.FcResultMatch or (size >= 0 and size <= largest_size);
        }

        fn addUsualSize(pattern: *c.FcPattern) void {
            const size = settings().size;
            _ = c.FcPatternAddDouble(pattern, "pixelsize", @floatFromInt(if (size <= largest_size) size else usual_size));
        }
    };
}

pub const Loaded = struct { name: [:0]const u8, font: *render.Font };
