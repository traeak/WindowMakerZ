//! Property lists: strings, data, and arrays and dictionaries of these.
//!
//! They have two text forms. The configuration files are JSON. Themes, menus
//! and what the tools print use the older form: {key = (a, "b c");}

const std = @import("std");
const ascii = std.ascii;
const cast = @import("cast").cast;
const common = @import("common.zig");
const gpa = common.gpa;
const io = common.io;
const oom = common.oom;
const tr = common.tr;

const wmkdirhier = @import("paths.zig").wmkdirhier;

const Dictionary = std.array_hash_map.Custom(*PropList, *PropList, KeyContext, true);

/// WMPropList. Containers hold a reference to each of their items.
pub const PropList = struct {
    refs: usize = 1,
    value: Value,

    const Value = union(enum) {
        string: [:0]u8,
        data: []u8,
        array: std.ArrayList(*PropList),
        dictionary: Dictionary,
    };

    pub fn create(value: Value) *PropList {
        const plist = gpa.create(PropList) catch oom();
        plist.* = .{ .value = value };
        return plist;
    }

    /// Up to the first zero byte, where the string ends for C.
    pub fn createString(bytes: []const u8) *PropList {
        return create(.{ .string = gpa.dupeSentinel(u8, std.mem.sliceTo(bytes, 0), 0) catch oom() });
    }

    pub fn retain(plist: *PropList) *PropList {
        plist.refs += 1;
        return plist;
    }

    pub fn release(plist: *PropList) void {
        plist.refs -= 1;
        if (plist.refs > 0) return;
        switch (plist.value) {
            .string => |string| gpa.free(string),
            .data => |data| gpa.free(data),
            .array => |*items| {
                for (items.items) |item| item.release();
                items.deinit(gpa);
            },
            .dictionary => |*dictionary| {
                for (dictionary.keys(), dictionary.values()) |key, value| {
                    key.release();
                    value.release();
                }
                dictionary.deinit(gpa);
            },
        }
        gpa.destroy(plist);
    }

    fn array(plist: *PropList) ?*std.ArrayList(*PropList) {
        return if (plist.value == .array) &plist.value.array else null;
    }

    pub fn dict(plist: *PropList) ?*Dictionary {
        return if (plist.value == .dictionary) &plist.value.dictionary else null;
    }

    fn eql(plist: *const PropList, other: *const PropList) bool {
        if (std.meta.activeTag(plist.value) != other.value) return false;
        switch (plist.value) {
            .string => |string| return if (case_sensitive)
                std.mem.eql(u8, string, other.value.string)
            else
                ascii.eqlIgnoreCase(string, other.value.string),
            .data => |data| return std.mem.eql(u8, data, other.value.data),
            .array => |items| {
                if (items.items.len != other.value.array.items.len) return false;
                for (items.items, other.value.array.items) |a, b| {
                    if (!a.eql(b)) return false;
                }
                return true;
            },
            .dictionary => |dictionary| {
                if (dictionary.count() != other.value.dictionary.count()) return false;
                for (dictionary.keys(), dictionary.values()) |key, value| {
                    const other_value = other.value.dictionary.get(key) orelse return false;
                    if (!value.eql(other_value)) return false;
                }
                return true;
            },
        }
    }

    fn copy(plist: *const PropList) *PropList {
        switch (plist.value) {
            .string => |string| return createString(string),
            .data => |data| return create(.{ .data = gpa.dupe(u8, data) catch oom() }),
            .array => |items| {
                const new = create(.{ .array = .empty });
                for (items.items) |item| append(&new.value.array, item.copy());
                return new;
            },
            .dictionary => |dictionary| {
                const new = create(.{ .dictionary = .empty });
                for (dictionary.keys(), dictionary.values()) |key, value| {
                    put(&new.value.dictionary, key.copy(), value.copy());
                }
                return new;
            },
        }
    }
};

/// Whether strings that differ only in case are equal.
var case_sensitive = true;

const KeyContext = struct {
    /// Always without regard to case, because case_sensitive changes while
    /// there are dictionaries.
    pub fn hash(_: KeyContext, key: *PropList) u32 {
        var h: std.hash.Fnv1a_32 = .init();
        switch (key.value) {
            .string => |string| for (string) |c| h.update(&.{ascii.toLower(c)}),
            .data => |data| h.update(data),
            .array, .dictionary => {},
        }
        return h.final();
    }

    pub fn eql(_: KeyContext, a: *PropList, b: *PropList, _: usize) bool {
        return a.eql(b);
    }
};

// These take over the references of the caller.

pub fn append(array: *std.ArrayList(*PropList), item: *PropList) void {
    array.append(gpa, item) catch oom();
}

/// An entry that is replaced keeps its place.
pub fn put(dictionary: *Dictionary, key: *PropList, value: *PropList) void {
    const entry = dictionary.getOrPut(gpa, key) catch oom();
    const old_key = entry.key_ptr.*;
    const old_value = entry.value_ptr.*;
    entry.key_ptr.* = key;
    entry.value_ptr.* = value;
    if (entry.found_existing) {
        old_key.release();
        old_value.release();
    }
}

fn remove(dictionary: *Dictionary, key: *PropList) void {
    const entry = dictionary.fetchOrderedRemove(key) orelse return;
    entry.key.release();
    entry.value.release();
}

// Reading

const Form = enum {
    plist,
    json,

    fn ofFile(path: []const u8) Form {
        return if (std.mem.endsWith(u8, path, ".json")) .json else .plist;
    }

    /// Both forms have { at the beginning of a dictionary, but only JSON has a
    /// colon after the first key.
    fn ofText(text: []const u8) Form {
        const start = std.mem.trimStart(u8, text, &ascii.whitespace);
        if (std.mem.startsWith(u8, start, "[")) return .json;
        if (!std.mem.startsWith(u8, start, "{")) return .plist;
        const key = std.mem.trimStart(u8, start[1..], &ascii.whitespace);
        if (!std.mem.startsWith(u8, key, "\"")) return .plist;
        var i: usize = 1;
        while (i < key.len and key[i] != '"') : (i += 1) {
            if (key[i] == '\\') i += 1;
        }
        if (i >= key.len) return .plist;
        const rest = std.mem.trimStart(u8, key[i + 1 ..], &ascii.whitespace);
        return if (std.mem.startsWith(u8, rest, ":")) .json else .plist;
    }
};

/// The file is only named in messages. Null if there is a syntax error, or
/// nothing in the text.
fn parseText(form: Form, text: []const u8, file: ?[*:0]const u8) ?*PropList {
    return switch (form) {
        .plist => Parser.parse(text, file),
        .json => parseJson(text, file),
    };
}

fn parseFile(text: []const u8, path: [*:0]const u8) ?*PropList {
    const form: Form = switch (Form.ofFile(std.mem.span(path))) {
        .json => .json,
        .plist => .ofText(text),
    };
    return parseText(form, text, path);
}

fn parseJson(text: []const u8, file: ?[*:0]const u8) ?*PropList {
    if (std.mem.trim(u8, text, &ascii.whitespace).len == 0) return null;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var scanner: std.json.Scanner = .initCompleteInput(arena.allocator(), text);
    var position: std.json.Diagnostics = .{};
    scanner.enableDiagnostics(&position);
    const value = std.json.parseFromTokenSourceLeaky(std.json.Value, arena.allocator(), &scanner, .{
        .parse_numbers = false,
        .duplicate_field_behavior = .use_last,
    }) catch |e| {
        if (e == error.OutOfMemory) oom();
        syntaxError(file orelse "description", cast(c_int, position.getLine()), @errorName(e));
        return null;
    };
    return fromJson(value);
}

/// All values are strings for the program. A null is as if it was not there.
fn fromJson(value: std.json.Value) ?*PropList {
    switch (value) {
        .null => return null,
        .bool => |b| return .createString(if (b) "YES" else "NO"),
        .integer, .float => unreachable, // because of parse_numbers
        .number_string, .string => |string| return .createString(string),
        .array => |array| {
            const plist: *PropList = .create(.{ .array = .empty });
            for (array.items) |item| append(&plist.value.array, fromJson(item) orelse continue);
            return plist;
        },
        .object => |object| {
            const plist: *PropList = .create(.{ .dictionary = .empty });
            for (object.keys(), object.values()) |key, item| {
                const item_value = fromJson(item) orelse continue;
                put(&plist.value.dictionary, .createString(key), item_value);
            }
            return plist;
        },
    }
}

fn syntaxError(file: [*:0]const u8, line: c_int, text: [*:0]const u8) void {
    common.warning(@src(), tr("syntax error in %s %s, line %i: %s"), .{ @as([*:0]const u8, "file"), file, line, text });
}

/// Of the older form.
const Parser = struct {
    text: []const u8,
    pos: usize = 0,
    line: c_int = 1,
    file: ?[*:0]const u8,

    const Error = error{Syntax};

    fn parse(text: []const u8, file: ?[*:0]const u8) ?*PropList {
        var p: Parser = .{ .text = std.mem.sliceTo(text, 0), .file = file };
        const plist = p.value(p.next() orelse return null) catch return null;
        if (p.next() == null) return plist;
        // The garbage may be what is in plist, and this the real data
        plist.release();
        p.fail(tr("extra data after end of property list")) catch return null;
    }

    fn fail(p: *const Parser, text: [*:0]const u8) Error!noreturn {
        common.warning(@src(), tr("syntax error in %s %s, line %i: %s"), .{
            @as([*:0]const u8, if (p.file == null) "PropList" else "file"),
            p.file orelse "description",
            p.line,
            text,
        });
        return error.Syntax;
    }

    fn nextRaw(p: *Parser) ?u8 {
        if (p.pos == p.text.len) return null;
        const c = p.text[p.pos];
        p.pos += 1;
        if (c == '\n') p.line += 1;
        return c;
    }

    /// The next character that is not white space.
    fn next(p: *Parser) ?u8 {
        while (p.nextRaw()) |c| {
            if (!ascii.isWhitespace(c)) return c;
        }
        return null;
    }

    /// The functions below get the first character, or start behind it.
    fn value(p: *Parser, first: u8) Error!*PropList {
        switch (first) {
            '{' => return p.dictionary(),
            '(' => return p.array(),
            '<' => return p.data(),
            '"' => return p.quotedString(),
            else => {},
        }
        if (isBare(first)) return p.bareString();
        if (first == '#') {
            common.warning(@src(), tr("Comments are not allowed inside WindowMaker owned domain files."), .{});
        }
        try p.fail(tr("was expecting a string, data, array or dictionary. If it's a string, try enclosing it with \"."));
    }

    fn isBare(c: u8) bool {
        return switch (c) {
            '.', '_', '/', '+', '$' => true,
            else => ascii.isAlphanumeric(c),
        };
    }

    fn bareString(p: *Parser) *PropList {
        const start = p.pos - 1;
        while (p.pos < p.text.len and isBare(p.text[p.pos])) p.pos += 1;
        return .createString(p.text[start..p.pos]);
    }

    fn quotedString(p: *Parser) Error!*PropList {
        var string: std.ArrayList(u8) = .empty;
        defer string.deinit(gpa);
        while (p.nextRaw()) |c| {
            const char = switch (c) {
                '"' => return .createString(string.items),
                '\\' => p.escape() orelse break,
                else => c,
            };
            string.append(gpa, char) catch oom();
        }
        try p.fail(tr("unterminated PropList string"));
    }

    fn escape(p: *Parser) ?u8 {
        const c = p.nextRaw() orelse return null;
        switch (c) {
            'a' => return 0x07,
            'b' => return 0x08,
            't' => return '\t',
            'n' => return '\n',
            'v' => return 0x0b,
            'f' => return 0x0c,
            'r' => return '\r',
            '0'...'7' => {
                var char = c - '0';
                for (0..2) |_| {
                    if (p.pos == p.text.len) break;
                    const digit = p.text[p.pos];
                    if (digit < '0' or digit > '7') break;
                    char = char *% 8 + (digit - '0');
                    p.pos += 1;
                }
                return char;
            },
            else => return c,
        }
    }

    fn data(p: *Parser) Error!*PropList {
        var bytes: std.ArrayList(u8) = .empty;
        defer bytes.deinit(gpa);
        while (p.next()) |c| {
            if (c == '>') return .create(.{ .data = bytes.toOwnedSlice(gpa) catch oom() });
            const high = try p.hexDigit(c);
            const second = p.next() orelse '>';
            if (second == '>') try p.fail(tr("unterminated PropList data (missing hexdigit)"));
            bytes.append(gpa, high * 16 + try p.hexDigit(second)) catch oom();
        }
        try p.fail(tr("unterminated PropList data"));
    }

    fn hexDigit(p: *Parser, c: u8) Error!u8 {
        return std.fmt.charToDigit(c, 16) catch try p.fail(tr("non hexdigit character in PropList data"));
    }

    fn array(p: *Parser) Error!*PropList {
        const plist: *PropList = .create(.{ .array = .empty });
        errdefer plist.release();
        const items = &plist.value.array;
        while (p.next()) |c| {
            var first = c;
            if (c == ')') return plist;
            if (c == ',') {
                first = p.next() orelse break;
            } else if (items.items.len > 0) {
                try p.fail(tr("missing or unterminated PropList array"));
            }
            append(items, try p.value(first));
        }
        try p.fail(tr("unterminated PropList array"));
    }

    fn dictionary(p: *Parser) Error!*PropList {
        const plist: *PropList = .create(.{ .dictionary = .empty });
        errdefer plist.release();
        while (p.next()) |c| {
            if (c == '}') return plist;
            const entry_key = try p.key(c);
            errdefer entry_key.release();
            if (p.next() != '=') try p.fail(tr("missing = in PropList dictionary entry"));
            const entry_value = try p.value(p.next() orelse
                try p.fail(tr("unterminated PropList dictionary")));
            errdefer entry_value.release();
            if (p.next() != ';') try p.fail(tr("missing ; in PropList dictionary entry"));
            put(&plist.value.dictionary, entry_key, entry_value);
        }
        try p.fail(tr("unterminated PropList dictionary"));
    }

    fn key(p: *Parser, first: u8) Error!*PropList {
        if (first == '<' or first == '"' or isBare(first)) return p.value(first);
        try p.fail(if (first == '=')
            tr("missing PropList dictionary key")
        else
            tr("missing PropList dictionary entry key or unterminated dictionary"));
    }
};

// Writing

const Text = std.ArrayList(u8);
const Oom = std.mem.Allocator.Error;

/// On a single line.
fn write(text: *Text, plist: *const PropList) Oom!void {
    switch (plist.value) {
        .string => |string| try writeString(text, string),
        .data => |data| try writeData(text, data),
        .array => |array| {
            try text.append(gpa, '(');
            for (array.items, 0..) |item, i| {
                if (i > 0) try text.appendSlice(gpa, ", ");
                try write(text, item);
            }
            try text.append(gpa, ')');
        },
        .dictionary => |dictionary| {
            try text.append(gpa, '{');
            for (dictionary.keys(), dictionary.values()) |key, value| {
                try write(text, key);
                try text.appendSlice(gpa, " = ");
                try write(text, value);
                try text.append(gpa, ';');
            }
            try text.append(gpa, '}');
        },
    }
}

/// Each entry on a line of its own, except for arrays that fit on one.
fn writeIndented(text: *Text, plist: *const PropList, level: usize) Oom!void {
    const indent = 2 * (level + 1);
    switch (plist.value) {
        .string, .data => try write(text, plist),
        .array => |array| {
            const start = text.items.len;
            try write(text, plist);
            if (indent + text.items.len - start <= 77) return;
            text.shrinkRetainingCapacity(start);

            try text.appendSlice(gpa, "(\n");
            for (array.items, 0..) |item, i| {
                if (i > 0) try text.appendSlice(gpa, ",\n");
                try text.appendNTimes(gpa, ' ', indent);
                try writeIndented(text, item, level + 1);
            }
            try text.append(gpa, '\n');
            try text.appendNTimes(gpa, ' ', 2 * level);
            try text.append(gpa, ')');
        },
        .dictionary => |dictionary| {
            try text.appendSlice(gpa, "{\n");
            for (dictionary.keys(), dictionary.values()) |key, value| {
                try text.appendNTimes(gpa, ' ', indent);
                try writeIndented(text, key, level + 1);
                try text.appendSlice(gpa, " = ");
                try writeIndented(text, value, level + 1);
                try text.appendSlice(gpa, ";\n");
            }
            try text.appendNTimes(gpa, ' ', 2 * level);
            try text.append(gpa, '}');
        },
    }
}

/// Lines are broken as in writeIndented(), or not at all without a level.
fn writeJson(text: *Text, plist: *const PropList, level: ?usize) Oom!void {
    switch (plist.value) {
        .string => |string| if (jsonLiteral(string)) |literal|
            try text.appendSlice(gpa, literal)
        else
            try writeJsonString(text, string),
        .data => try writeJsonKey(text, plist),
        .array => |array| {
            if (level) |l| {
                const start = text.items.len;
                try writeJson(text, plist, null);
                if (array.items.len == 0 or 2 * (l + 1) + text.items.len - start <= 77) return;
                text.shrinkRetainingCapacity(start);
            }
            try text.append(gpa, '[');
            for (array.items, 0..) |item, i| {
                try separateJson(text, i, level);
                try writeJson(text, item, if (level) |l| l + 1 else null);
            }
            try endJson(text, array.items.len, level);
            try text.append(gpa, ']');
        },
        .dictionary => |dictionary| {
            try text.append(gpa, '{');
            for (dictionary.keys(), dictionary.values(), 0..) |key, value, i| {
                try separateJson(text, i, level);
                try writeJsonKey(text, key);
                try text.appendSlice(gpa, ": ");
                try writeJson(text, value, if (level) |l| l + 1 else null);
            }
            try endJson(text, dictionary.count(), level);
            try text.append(gpa, '}');
        },
    }
}

fn separateJson(text: *Text, i: usize, level: ?usize) Oom!void {
    if (i > 0) try text.append(gpa, ',');
    if (level) |l| {
        try text.append(gpa, '\n');
        try text.appendNTimes(gpa, ' ', 2 * (l + 1));
    } else if (i > 0) try text.append(gpa, ' ');
}

fn endJson(text: *Text, count: usize, level: ?usize) Oom!void {
    if (level == null or count == 0) return;
    try text.append(gpa, '\n');
    try text.appendNTimes(gpa, ' ', 2 * level.?);
}

/// For strings that fromJson() makes of a literal, and only for these.
fn jsonLiteral(string: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, string, "YES")) return "true";
    if (std.mem.eql(u8, string, "NO")) return "false";
    const digits = std.mem.cutPrefix(u8, string, "-") orelse string;
    // Other programs may read numbers as floats
    if (digits.len == 0 or digits.len > 15) return null;
    if (digits[0] == '0' and string.len > 1) return null;
    for (digits) |c| if (!ascii.isDigit(c)) return null;
    return string;
}

/// Keys are always strings. Other types are written in the older form.
fn writeJsonKey(text: *Text, key: *const PropList) Oom!void {
    if (key.value == .string) return writeJsonString(text, key.value.string);
    var older: Text = .empty;
    defer older.deinit(gpa);
    try write(&older, key);
    try writeJsonString(text, older.items);
}

fn writeJsonString(text: *Text, string: []const u8) Oom!void {
    if (std.unicode.utf8ValidateSlice(string)) return text.print(gpa, "{f}", .{std.json.fmt(string, .{})});
    // JSON is always UTF-8. The best guess for old files is Latin-1.
    var utf8: Text = .empty;
    defer utf8.deinit(gpa);
    for (string) |c| try utf8.print(gpa, "{u}", .{c});
    try text.print(gpa, "{f}", .{std.json.fmt(utf8.items, .{})});
}

fn writeString(text: *Text, string: []const u8) Oom!void {
    const bare = string.len > 0 and for (string) |c| {
        if (!ascii.isAlphanumeric(c) and c != '_' and c != '.') break false;
    } else true;
    if (bare) return text.appendSlice(gpa, string);

    try text.append(gpa, '"');
    for (string) |c| switch (c) {
        0x07 => try text.appendSlice(gpa, "\\a"),
        0x08 => try text.appendSlice(gpa, "\\b"),
        '\t' => try text.appendSlice(gpa, "\\t"),
        '\n' => try text.appendSlice(gpa, "\\n"),
        0x0b => try text.appendSlice(gpa, "\\v"),
        0x0c => try text.appendSlice(gpa, "\\f"),
        '"', '\\' => try text.appendSlice(gpa, &.{ '\\', c }),
        else => if (ascii.isPrint(c))
            try text.append(gpa, c)
        else
            try text.print(gpa, "\\{o:0>3}", .{c}),
    };
    try text.append(gpa, '"');
}

fn writeData(text: *Text, data: []const u8) Oom!void {
    try text.append(gpa, '<');
    for (data, 0..) |byte, i| {
        if (i > 0 and i % 4 == 0) try text.append(gpa, ' ');
        try text.print(gpa, "{x:0>2}", .{byte});
    }
    try text.append(gpa, '>');
}

// The interface for C

export fn WMPLSetCaseSensitive(sensitive: c_int) void {
    case_sensitive = sensitive != 0;
}

export fn WMCreatePLString(string: ?[*:0]const u8) ?*PropList {
    return .createString(std.mem.span(string orelse return null));
}

/// The arguments end with NULL.
export fn WMCreatePLArray(first: ?*PropList, ...) callconv(.c) *PropList {
    const plist: *PropList = .create(.{ .array = .empty });
    var args = @cVaStart();
    defer @cVaEnd(&args);
    var next = first;
    while (next) |item| : (next = @cVaArg(&args, ?*PropList)) {
        append(&plist.value.array, item.retain());
    }
    return plist;
}

/// The arguments are pairs of a key and a value, and end with NULL.
export fn WMCreatePLDictionary(first_key: ?*PropList, first_value: ?*PropList, ...) callconv(.c) *PropList {
    const plist: *PropList = .create(.{ .dictionary = .empty });
    var args = @cVaStart();
    defer @cVaEnd(&args);
    var next_key = first_key;
    var next_value = first_value;
    while (next_key) |key| {
        const value = next_value orelse break;
        put(&plist.value.dictionary, key.retain(), value.retain());
        next_key = @cVaArg(&args, ?*PropList);
        if (next_key != null) next_value = @cVaArg(&args, ?*PropList);
    }
    return plist;
}

export fn WMRetainPropList(plist: *PropList) *PropList {
    return plist.retain();
}

export fn WMReleasePropList(plist: *PropList) void {
    plist.release();
}

export fn WMInsertInPLArray(plist: *PropList, index: c_int, item: *PropList) void {
    const array = plist.array() orelse return;
    if (index < 0 or index > array.items.len) return;
    array.insert(gpa, cast(usize, index), item.retain()) catch oom();
}

export fn WMAddToPLArray(plist: *PropList, item: *PropList) void {
    append(plist.array() orelse return, item.retain());
}

export fn WMDeleteFromPLArray(plist: *PropList, index: c_int) void {
    const array = plist.array() orelse return;
    if (index < 0 or index >= array.items.len) return;
    array.orderedRemove(cast(usize, index)).release();
}

export fn WMPutInPLDictionary(plist: *PropList, key: *PropList, value: *PropList) void {
    put(plist.dict() orelse return, key.retain(), value.retain());
}

export fn WMRemoveFromPLDictionary(plist: *PropList, key: *PropList) void {
    remove(plist.dict() orelse return, key);
}

pub export fn WMMergePLDictionaries(dest: *PropList, source: *PropList, recursive: c_int) ?*PropList {
    const to = dest.dict() orelse return null;
    const from = source.dict() orelse return null;
    if (dest == source) return dest;

    for (from.keys(), from.values()) |key, value| {
        if (recursive != 0 and value.value == .dictionary) {
            if (to.get(key)) |old| if (old.value == .dictionary) {
                _ = WMMergePLDictionaries(old, value, recursive);
                continue;
            };
        }
        put(to, key.retain(), value.retain());
    }
    return dest;
}

export fn WMSubtractPLDictionaries(dest: *PropList, source: *PropList, recursive: c_int) ?*PropList {
    const from = dest.dict() orelse return null;
    const entries = source.dict() orelse return null;
    if (dest == source) {
        while (from.pop()) |entry| {
            entry.key.release();
            entry.value.release();
        }
        return dest;
    }

    for (entries.keys(), entries.values()) |key, value| {
        const old = from.get(key) orelse continue;
        if (value.eql(old)) {
            remove(from, key);
        } else if (recursive != 0) {
            _ = WMSubtractPLDictionaries(old, value, recursive);
        }
    }
    return dest;
}

/// 0 for strings and data.
export fn WMGetPropListItemCount(plist: *const PropList) c_int {
    return switch (plist.value) {
        .string, .data => 0,
        .array => |array| cast(c_int, array.items.len),
        .dictionary => |dictionary| cast(c_int, dictionary.count()),
    };
}

export fn WMIsPLString(plist: ?*const PropList) c_int {
    return @intFromBool(plist != null and plist.?.value == .string);
}

export fn WMIsPLArray(plist: ?*const PropList) c_int {
    return @intFromBool(plist != null and plist.?.value == .array);
}

export fn WMIsPLDictionary(plist: ?*const PropList) c_int {
    return @intFromBool(plist != null and plist.?.value == .dictionary);
}

export fn WMIsPropListEqualTo(plist: *const PropList, other: *const PropList) c_int {
    return @intFromBool(plist.eql(other));
}

export fn WMGetFromPLString(plist: *const PropList) ?[*:0]u8 {
    return if (plist.value == .string) plist.value.string.ptr else null;
}

export fn WMGetFromPLArray(plist: *PropList, index: c_int) ?*PropList {
    const array = plist.array() orelse return null;
    if (index < 0 or index >= array.items.len) return null;
    return array.items[cast(usize, index)];
}

pub export fn WMGetFromPLDictionary(plist: *PropList, key: *PropList) ?*PropList {
    const dictionary = plist.dict() orelse return null;
    return dictionary.get(key);
}

export fn WMGetPLDictionaryKeys(plist: *PropList) ?*PropList {
    const dictionary = plist.dict() orelse return null;
    const keys: *PropList = .create(.{ .array = .empty });
    for (dictionary.keys()) |key| append(&keys.value.array, key.retain());
    return keys;
}

export fn WMDeepCopyPropList(plist: *const PropList) *PropList {
    return plist.copy();
}

/// Takes both forms.
export fn WMCreatePropListFromDescription(c_text: [*:0]const u8) ?*PropList {
    const text = std.mem.span(c_text);
    return parseText(.ofText(text), text, null);
}

export fn WMGetPropListDescription(plist: *const PropList, indented: c_int) [*:0]u8 {
    var text: Text = .empty;
    (if (indented != 0) writeIndented(&text, plist, 0) else write(&text, plist)) catch oom();
    return text.toOwnedSliceSentinel(gpa, 0) catch oom();
}

export fn WMGetPropListJSON(plist: *const PropList) [*:0]u8 {
    var text: Text = .empty;
    writeJson(&text, plist, 0) catch oom();
    return text.toOwnedSliceSentinel(gpa, 0) catch oom();
}

/// A file with the extension .json has to be JSON, others may have both forms.
/// Does not complain about a file that does not exist or may not be read.
pub export fn WMReadPropListFromFile(path: [*:0]const u8) ?*PropList {
    const text = std.Io.Dir.cwd().readFileAlloc(io, std.mem.span(path), gpa, .unlimited) catch |e| {
        switch (e) {
            error.OutOfMemory => oom(),
            error.FileNotFound, error.NotDir, error.AccessDenied, error.PermissionDenied => {},
            else => common.err(@src(), tr("error reading from file '%s'"), .{path}),
        }
        return null;
    };
    defer gpa.free(text);
    return parseFile(text, path);
}

const FILE = opaque {};
extern "c" fn popen(command: [*:0]const u8, mode: [*:0]const u8) ?*FILE;
extern "c" fn pclose(file: *FILE) c_int;
extern "c" fn fread(buffer: [*]u8, size: usize, count: usize, file: *FILE) usize;

/// The window manager buries its children only in the main loop, not while this
/// reads.
export fn WMReadPropListFromPipe(command: [*:0]const u8) ?*PropList {
    const file = popen(command, "r") orelse {
        common.err(@src(), tr("%s:could not open menu file"), .{command});
        return null;
    };
    var text: Text = .empty;
    defer text.deinit(gpa);
    while (true) {
        const buffer = text.addManyAsSlice(gpa, 4096) catch oom();
        const n = fread(buffer.ptr, 1, buffer.len, file);
        text.shrinkRetainingCapacity(text.items.len - (buffer.len - n));
        if (n < buffer.len) break;
    }
    _ = pclose(file);
    return parseText(.ofText(text.items), text.items, command);
}

/// As JSON if the file has the extension .json. Creates the directory if
/// needed. The old file stays if anything fails, and also when it has a syntax
/// error, but then with another name.
pub export fn WMWritePropListToFile(plist: *const PropList, path: [*:0]const u8) c_int {
    if (wmkdirhier(path) == 0) return 0;
    return replaceFile(plist, path);
}

/// For a file that the user has named. It may be anywhere, but outside of our
/// directories its own directory must exist. A link stays a link.
export fn WMWritePropListToNamedFile(plist: *const PropList, path: [*:0]const u8) c_int {
    _ = wmkdirhier(path);
    var buffer: [std.c.PATH_MAX]u8 = undefined;
    return replaceFile(plist, std.c.realpath(path, &buffer) orelse path);
}

fn replaceFile(plist: *const PropList, path: [*:0]const u8) c_int {
    keepBroken(path);
    writeFile(plist, std.mem.span(path)) catch |e| {
        if (e == error.OutOfMemory) oom();
        common.err(@src(), tr("writing to file: %s failed"), .{path});
        return 0;
    };
    return 1;
}

/// Somebody made a mistake when editing the file. It is not lost if it is
/// replaced now.
fn keepBroken(path: [*:0]const u8) void {
    const cwd = std.Io.Dir.cwd();
    const text = cwd.readFileAlloc(io, std.mem.span(path), gpa, .unlimited) catch return;
    defer gpa.free(text);
    if (std.mem.trim(u8, text, &ascii.whitespace).len == 0) return;
    if (parseFile(text, path)) |plist| return plist.release();

    const kept = std.fmt.allocPrintSentinel(gpa, "{s}.broken", .{path}, 0) catch oom();
    defer gpa.free(kept);
    cwd.rename(std.mem.span(path), cwd, kept, io) catch return;
    common.warning(@src(), tr("the file with the syntax error is now %s"), .{kept.ptr});
}

pub fn writeFile(plist: *const PropList, path: []const u8) !void {
    var text: Text = .empty;
    defer text.deinit(gpa);
    switch (Form.ofFile(path)) {
        .plist => try writeIndented(&text, plist, 0),
        .json => try writeJson(&text, plist, 0),
    }
    try text.append(gpa, '\n');

    var new = try std.Io.Dir.cwd().createFileAtomic(io, path, .{ .replace = true });
    defer new.deinit(io);
    try new.file.writeStreamingAll(io, text.items);
    new.file.sync(io) catch {}; // not every file system can do this
    try new.replace(io);
}

const testing = std.testing;

fn parse(text: []const u8) !*PropList {
    return Parser.parse(text, null) orelse error.NotParsed;
}

fn expectText(expected: []const u8, plist: *PropList, indented: bool) !void {
    const text = std.mem.span(WMGetPropListDescription(plist, @intFromBool(indented)));
    defer gpa.free(text);
    try testing.expectEqualStrings(expected, text);
}

fn expectParsed(expected: []const u8, text: []const u8) !void {
    const plist = try parse(text);
    defer plist.release();
    try expectText(expected, plist, false);
}

test "read and write" {
    try expectParsed("{a = b;c = (d, \"\", (), {});<0102> = \"/e f\";}",
        \\ { a = b; "c" = (
        \\   d,"",(), {});
        \\   <01 0 2> = "/e f"; }
    );
    try expectParsed("<01020304 0506abcd>", "<010203040506ABCD>");
    try expectParsed("(a, b)", "(,a,b)");
    try expectParsed("(\"$HOME\", \"/usr\", \"c++\")", "($HOME, /usr, c++)");
    try expectParsed("\"\\a\\b\\t\\n\\v\\f\\015\\\"\\\\\\303\\251z\"", "\"\\a\\b\\t\\n\\v\\f\\r\\\"\\\\\xc3\xa9\\z\"");
    try expectParsed("\"\\0018\"", "\"\\18\"");
    try expectParsed("ab", "\"ab\\0cd\""); // a string ends at zero
    try expectParsed("a", "a \x00 {");
}

test "syntax errors" {
    for ([_][]const u8{
        "",        " \n",        "(a,)",      "(a b)",      "(a",    "(a,",     "{a = b}",
        "{a = b;", "{= b;}",     "{a b;}",    "{(a) = b;}", "{a = ", "{a = ;}", "\"a",
        "\"a\\",   "<0>",        "<0g>",      "<01",        "a b",   "# a",     "(a) b",
        "-1",      "{a = b; c}", "{a = (b;}", ")",          "a;",    "<0",      "\xc3\xa9",
    }) |text| {
        testing.expectEqual(null, Parser.parse(text, null)) catch |e| {
            std.debug.print("parsed: {s}\n", .{text});
            return e;
        };
    }
}

test "every string can be read back" {
    for (1..256) |i| {
        const c = cast(u8, i);
        for ([_][]const u8{ &.{c}, &.{ 'a', c, '7' } }) |string| {
            const plist: *PropList = .createString(string);
            defer plist.release();
            const text = std.mem.span(WMGetPropListDescription(plist, 0));
            defer gpa.free(text);
            const read = try parse(text);
            defer read.release();
            try testing.expectEqualStrings(string, read.value.string);
        }
    }
}

test "only arrays that are too long are split" {
    const plist = try parse("{Short = (a, b); Long = (abcdefghijklmnopqrstuvwxyz, abcdefghijklmnopqrstuvwxyz, 0123456789, {x = y;}); Empty = {};}");
    defer plist.release();
    try expectText(
        \\{
        \\  Short = (a, b);
        \\  Long = (
        \\    abcdefghijklmnopqrstuvwxyz,
        \\    abcdefghijklmnopqrstuvwxyz,
        \\    0123456789,
        \\    {
        \\      x = y;
        \\    }
        \\  );
        \\  Empty = {
        \\  };
        \\}
    , plist, true);
}

test "a changed entry keeps its place" {
    const plist = try parse("{Zoom = No; Alpha = 1; Menu = (b, a);}");
    defer plist.release();
    const key: *PropList = .createString("Alpha");
    const value: *PropList = .createString("2");
    WMPutInPLDictionary(plist, key, value);
    WMPutInPLDictionary(plist, key, value); // the same objects again
    key.release();
    value.release();
    try expectText("{Zoom = No;Alpha = 2;Menu = (b, a);}", plist, false);
}

test "keys with and without regard to case" {
    defer case_sensitive = true;
    const plist = try parse("{Key = 1; key = 2;}");
    defer plist.release();
    const key: *PropList = .createString("KEY");
    defer key.release();
    try testing.expectEqual(null, WMGetFromPLDictionary(plist, key));
    WMPLSetCaseSensitive(0);
    try testing.expectEqualStrings("1", WMGetFromPLDictionary(plist, key).?.value.string);
    try expectParsed("{key = 2;}", "{Key = 1; key = 2;}");
}

test "merge and subtract" {
    const dest = try parse("{a = 1; b = {c = 2; d = 3;}; e = 4;}");
    defer dest.release();
    const source = try parse("{b = {c = 5;}; e = {f = 6;}; g = 7;}");
    defer source.release();
    _ = WMMergePLDictionaries(dest, source, 1);
    try expectText("{a = 1;b = {c = 5;d = 3;};e = {f = 6;};g = 7;}", dest, false);
    _ = WMSubtractPLDictionaries(dest, source, 1);
    try expectText("{a = 1;b = {d = 3;};}", dest, false);
    _ = WMSubtractPLDictionaries(dest, dest, 1);
    try expectText("{}", dest, false);
}

test "items outlive their container, and copies are independent" {
    const plist = try parse("{list = (a, b);}");
    const copy = WMDeepCopyPropList(plist);
    defer copy.release();
    const key: *PropList = .createString("list");
    defer key.release();
    const list = WMRetainPropList(WMGetFromPLDictionary(plist, key).?);
    defer list.release();
    plist.release();
    WMInsertInPLArray(list, 1, key);
    WMInsertInPLArray(list, 9, key); // ignored
    WMDeleteFromPLArray(list, 0);
    try expectText("(list, b)", list, false);
    try expectText("{list = (a, b);}", copy, false);
    try testing.expectEqual(0, WMIsPropListEqualTo(list, copy));
}

test "create from arguments" {
    const a: *PropList = .createString("a");
    defer a.release();
    const b: *PropList = .createString("b");
    defer b.release();
    const none: ?*PropList = null;
    const array = WMCreatePLArray(a, b, a, none);
    defer array.release();
    try expectText("(a, b, a)", array, false);
    const dictionary = WMCreatePLDictionary(a, b, b, array, none);
    defer dictionary.release();
    try expectText("{a = b;b = (a, b, a);}", dictionary, false);
    const empty = WMCreatePLDictionary(null, null);
    defer empty.release();
    try expectText("{}", empty, false);
}

fn expectJson(expected: []const u8, plist: *PropList) !void {
    const text = std.mem.span(WMGetPropListJSON(plist));
    defer gpa.free(text);
    try testing.expectEqualStrings(expected, text);
    const read = parseJson(text, null) orelse return error.NotParsed;
    defer read.release();
    try testing.expect(plist.eql(read));
}

test "write JSON" {
    const plist = try parse(
        \\{ Name = "a \"b\"\n"; On = YES; Off = NO; Size = 64; "*" = ("-1", 0, "-0", 007, 1.5, Yes);
        \\  Empty = {}; None = (); 12 = "\303\251"; Long = (abcdefghijklmnopqrstuvwxyz,
        \\  abcdefghijklmnopqrstuvwxyz, abcdefghijklmnopqrstuvwxyz, {x = 1234567890123456;}); }
    );
    defer plist.release();
    try expectJson(
        \\{
        \\  "Name": "a \"b\"\n",
        \\  "On": true,
        \\  "Off": false,
        \\  "Size": 64,
        \\  "*": [-1, 0, "-0", "007", "1.5", "Yes"],
        \\  "Empty": {},
        \\  "None": [],
        \\  "12": "é",
        \\  "Long": [
        \\    "abcdefghijklmnopqrstuvwxyz",
        \\    "abcdefghijklmnopqrstuvwxyz",
        \\    "abcdefghijklmnopqrstuvwxyz",
        \\    {
        \\      "x": "1234567890123456"
        \\    }
        \\  ]
        \\}
    , plist);
}

test "read JSON" {
    const plist = parseJson(
        \\ {"b": [1, 2.50, true, false, null, "x\u00e9"], "a": null, "c": 1, "c": 2}
    , null) orelse return error.NotParsed;
    defer plist.release();
    try expectText("{b = (1, 2.50, YES, NO, \"x\\303\\251\");c = 2;}", plist, false);
    for ([_][]const u8{ "", " \n", "null", "{", "{\"a\" 1}", "[1,]", "{a = b;}", "[] []" }) |text| {
        try testing.expectEqual(null, parseJson(text, null));
    }
}

test "tell the forms apart" {
    for ([_][]const u8{ " [1]", "{\"a\": 1}", "{ \"a\\\"\"\n: 1}" }) |text| {
        try testing.expectEqual(.json, Form.ofText(text));
    }
    for ([_][]const u8{ "", "{", "{}", "(a)", "{a = b;}", "{\"a\" = \":\";}", "{\"a", "\"a\"", "a" }) |text| {
        try testing.expectEqual(.plist, Form.ofText(text));
    }
}
