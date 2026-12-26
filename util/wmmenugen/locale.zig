//! Which translation of a name is the best one.

const std = @import("std");

/// language_COUNTRY.encoding@modifier
pub const Locale = struct {
    language: ?[]const u8 = null,
    country: ?[]const u8 = null,
    modifier: ?[]const u8 = null,

    /// Better ones have higher values.
    pub const Match = enum { default, language, modifier, country, all };

    /// The one of the user.
    pub fn current() Locale {
        for ([_][*:0]const u8{ "LC_ALL", "LC_MESSAGES", "LANG" }) |variable| {
            const name = std.mem.span(std.c.getenv(variable) orelse continue);
            if (name.len > 0) return .parse(name);
        }
        return .{};
    }

    pub fn parse(name: []const u8) Locale {
        if (std.mem.eql(u8, name, "C") or std.mem.eql(u8, name, "POSIX")) return .{};
        var locale: Locale = .{};
        var rest = name;
        rest, locale.modifier = cut(rest, '@');
        rest, _ = cut(rest, '.');
        rest, locale.country = cut(rest, '_');
        if (rest.len > 0) locale.language = rest;
        return locale;
    }

    fn cut(text: []const u8, char: u8) struct { []const u8, ?[]const u8 } {
        const before, const after = std.mem.cutScalar(u8, text, char) orelse return .{ text, null };
        return .{ before, after };
    }

    /// Nothing if the user should not see this translation.
    pub fn match(user: Locale, translation: Locale) ?Match {
        if (!isSame(user.language, translation.language)) return null;
        if (user.modifier == null and translation.modifier != null) return null;
        if (user.country == null and translation.country != null) return null;
        const is_country = isSame(user.country, translation.country);
        const is_modifier = isSame(user.modifier, translation.modifier);
        if (is_country and is_modifier) return .all;
        if (is_country) return .country;
        return if (is_modifier) .modifier else .language;
    }

    /// Both must have it.
    fn isSame(a: ?[]const u8, b: ?[]const u8) bool {
        return std.mem.eql(u8, a orelse return false, b orelse return false);
    }
};

test "Locale.match" {
    const Match = Locale.Match;
    const cases = [_]struct { []const u8, []const u8, ?Match }{
        .{ "de_AT@x", "de_AT@x", .all },
        .{ "de_AT@x", "de_AT", .country },
        .{ "de_AT@x", "de@x", .modifier },
        .{ "de_AT@x", "de", .language },
        .{ "de_AT.UTF-8", "de_AT", .country },
        .{ "de_AT", "de@x", null },
        .{ "de", "de_AT", null },
        .{ "de", "de", .language },
        .{ "de", "fr", null },
        .{ "C", "de", null },
        .{ "POSIX", "de", null },
        .{ "_AT", "de", null },
        .{ "de", "", null },
    };
    for (cases) |case| {
        const user, const translation, const wanted = case;
        try std.testing.expectEqual(wanted, Locale.parse(user).match(.parse(translation)));
    }
}
