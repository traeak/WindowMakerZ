//! The fonts that are installed.

const std = @import("std");
const common = @import("common.zig");
const c = common.c;
const gpa = common.gpa;

pub const Family = struct {
    name: [:0]const u8,
    /// At least one.
    styles: []const Style,

    fn isBefore(_: void, a: Family, b: Family) bool {
        return std.mem.order(u8, a.name, b.name) == .lt;
    }
};

pub const Style = struct {
    weight: c_int,
    slant: c_int = c.FC_SLANT_ROMAN,
    width: c_int = c.FC_WIDTH_NORMAL,

    /// The weight is for patterns without one.
    pub fn of(pattern: *c.FcPattern, weight: c_int) Style {
        return .{
            .weight = integer(pattern, c.FC_WEIGHT) orelse weight,
            .slant = integer(pattern, c.FC_SLANT) orelse c.FC_SLANT_ROMAN,
            .width = integer(pattern, c.FC_WIDTH) orelse c.FC_WIDTH_NORMAL,
        };
    }

    fn isBefore(_: void, a: Style, b: Style) bool {
        if (a.weight != b.weight) return a.weight < b.weight;
        if (a.slant != b.slant) return a.slant < b.slant;
        return a.width < b.width;
    }

    /// The weight matters most, and the width least.
    pub fn distance(style: Style, wanted: Style) i64 {
        return (away(style.weight, wanted.weight) << 16) + (away(style.slant, wanted.slant) << 8) + away(style.width, wanted.width);
    }

    fn away(a: c_int, b: c_int) i64 {
        return @intCast(@abs(@as(i64, a) - b));
    }

    /// How much is the same.
    pub fn score(style: Style, other: Style) u32 {
        var result: u32 = 0;
        if (style.width == other.width) result |= 1;
        if (style.weight == other.weight) result |= 2;
        if (style.slant == other.slant) result |= 4;
        return result;
    }

    const Name = struct { c_int, []const u8 };
    const weights = [_]Name{
        .{ c.FC_WEIGHT_THIN, "Thin" },
        .{ c.FC_WEIGHT_EXTRALIGHT, "ExtraLight" },
        .{ c.FC_WEIGHT_LIGHT, "Light" },
        .{ c.FC_WEIGHT_NORMAL, "Normal" },
        .{ c.FC_WEIGHT_MEDIUM, "" },
        .{ c.FC_WEIGHT_DEMIBOLD, "DemiBold" },
        .{ c.FC_WEIGHT_BOLD, "Bold" },
        .{ c.FC_WEIGHT_EXTRABOLD, "ExtraBold" },
        .{ c.FC_WEIGHT_BLACK, "Black" },
    };
    const slants = [_]Name{
        .{ c.FC_SLANT_ROMAN, "" },
        .{ c.FC_SLANT_ITALIC, "Italic" },
        .{ c.FC_SLANT_OBLIQUE, "Oblique" },
    };
    const widths = [_]Name{
        .{ c.FC_WIDTH_ULTRACONDENSED, "UltraCondensed" },
        .{ c.FC_WIDTH_EXTRACONDENSED, "ExtraCondensed" },
        .{ c.FC_WIDTH_CONDENSED, "Condensed" },
        .{ c.FC_WIDTH_SEMICONDENSED, "SemiCondensed" },
        .{ c.FC_WIDTH_NORMAL, "" },
        .{ c.FC_WIDTH_SEMIEXPANDED, "SemiExpanded" },
        .{ c.FC_WIDTH_EXPANDED, "Expanded" },
        .{ c.FC_WIDTH_EXTRAEXPANDED, "ExtraExpanded" },
        .{ c.FC_WIDTH_ULTRAEXPANDED, "UltraExpanded" },
    };

    pub const longest_name = 40;

    pub fn describe(style: Style, buffer: *[longest_name]u8) []const u8 {
        const weight = find(&weights, style.weight);
        const slant = find(&slants, style.slant);
        const width = find(&widths, style.width);
        const name = std.fmt.bufPrint(buffer, "{s}{s}{s}{s}{s}", .{
            weight,
            if (weight.len > 0) " " else "",
            slant,
            if (slant.len > 0 or weight.len > 0) " " else "",
            width,
        }) catch unreachable;
        return if (name.len > 0) name else "Roman";
    }

    fn find(names: []const Name, value: c_int) []const u8 {
        for (names) |entry| if (entry[0] == value) return entry[1];
        return "";
    }
};

/// In the order of the alphabet, and at the end those that always work. They are never released.
pub fn read() error{OutOfMemory}![]const Family {
    const Found = struct { name: [:0]const u8, styles: std.ArrayList(Style) };
    var found: std.ArrayList(Found) = .empty;
    defer found.deinit(gpa);

    const all = c.FcPatternCreate() orelse return error.OutOfMemory;
    defer c.FcPatternDestroy(all);
    const properties = c.FcObjectSetCreate() orelse return error.OutOfMemory;
    defer c.FcObjectSetDestroy(properties);
    for ([_][*:0]const u8{ c.FC_FAMILY, c.FC_WEIGHT, c.FC_WIDTH, c.FC_SLANT }) |property| _ = c.FcObjectSetAdd(properties, property);
    const fonts: *c.FcFontSet = c.FcFontList(null, all, properties) orelse return error.OutOfMemory;
    defer c.FcFontSetDestroy(fonts);
    for (0..@intCast(fonts.nfont)) |i| {
        const pattern = fonts.fonts[i].?;
        const name = nameOf(pattern) orelse continue;
        const family = for (found.items) |*other| {
            if (std.ascii.eqlIgnoreCase(other.name, name)) break other;
        } else blk: {
            const new = try found.addOne(gpa);
            new.* = .{ .name = try gpa.dupeSentinel(u8, name, 0), .styles = .empty };
            break :blk new;
        };
        try family.styles.append(gpa, .of(pattern, c.FC_WEIGHT_MEDIUM));
    }

    const families = try gpa.alloc(Family, found.items.len + 2);
    const installed = families[0..found.items.len];
    for (installed, found.items) |*family, *other| {
        std.mem.sort(Style, other.styles.items, {}, Style.isBefore);
        family.* = .{ .name = other.name, .styles = try other.styles.toOwnedSlice(gpa) };
    }
    std.mem.sort(Family, installed, {}, Family.isBefore);
    const usual = &[_]Style{ .{ .weight = c.FC_WEIGHT_MEDIUM }, .{ .weight = c.FC_WEIGHT_BOLD } };
    families[installed.len] = .{ .name = "sans serif", .styles = usual };
    families[installed.len + 1] = .{ .name = "serif", .styles = usual };
    return families;
}

/// Valid as long as the pattern.
pub fn nameOf(pattern: *c.FcPattern) ?[:0]const u8 {
    var name: [*c]c.FcChar8 = undefined;
    if (c.FcPatternGetString(pattern, c.FC_FAMILY, 0, &name) != c.FcResultMatch) return null;
    return std.mem.span(@as([*:0]const u8, name));
}

fn integer(pattern: *c.FcPattern, property: [*:0]const u8) ?c_int {
    var value: c_int = 0;
    return if (c.FcPatternGetInteger(pattern, property, 0, &value) == c.FcResultMatch) value else null;
}
