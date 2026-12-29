//! Reads menus in the plain text format: a title, a command and its parameters
//! in each line, and some of what the C preprocessor does.
//!
//! Create a Parser, define its macros, and call next() until it returns null.

const std = @import("std");
const cast = @import("cast").cast;
const common = @import("common.zig");
const message = @import("message.zig");
const files = @import("files.zig");
const dupe = common.dupe;
const gpa = common.gpa;
const oom = common.oom;
const tr = common.tr;
const span = std.mem.span;
const isSpace = std.ascii.isWhitespace;
const FILE = std.c.FILE;

const max_includes = 16;
/// How many macros are expanded in one word, in case they contain themselves.
const max_expansions = 24;
/// The same for a line, where the macro may begin with another word.
const max_line_expansions = 1000;
const max_line = 64 * 1024;

extern "c" fn getline(line: *?[*]u8, size: *usize, file: *FILE) isize;
extern "c" fn getlogin() ?[*:0]const u8;

/// Some of the text of a macro, or the number of the argument to insert.
const Part = union(enum) { text: []const u8, argument: usize };

const Macro = struct {
    name: [:0]const u8,
    /// Null for a macro without parentheses.
    arguments: ?usize = null,
    value: union(enum) { parts: []const Part, builtin: Builtin },
};

const Builtin = enum {
    __BASE_FILE__,
    __INCLUDE_LEVEL__,
    __FILE__,
    __LINE__,
    HOST,
    UID,
    USER,
};

/// An #ifdef or #ifndef that is still open.
const Condition = struct {
    directive: [:0]const u8,
    line: c_int,
    skip: bool,
};

/// The menu, or a file that it includes.
const File = struct {
    name: [:0]const u8,
    handle: *FILE,
    line_number: c_int = 0,
    /// The current line, where macros are replaced by their value.
    line: std.ArrayList(u8) = .empty,
    /// What has been read of the line.
    pos: usize = 0,
    /// How many macros were expanded in the line.
    expansions: u32 = 0,
    conditions: std.ArrayList(Condition) = .empty,

    fn deinit(file: *File) void {
        file.line.deinit(gpa);
        file.conditions.deinit(gpa);
    }

    fn rest(file: *const File) []const u8 {
        return file.line.items[file.pos..];
    }

    /// The next character, or 0 at the end of the line.
    fn peek(file: *const File) u8 {
        return if (file.pos < file.line.items.len) file.line.items[file.pos] else 0;
    }

    fn next(file: *File) u8 {
        const c = file.peek();
        if (c != 0) file.pos += 1;
        return c;
    }

    fn startsWith(file: *const File, text: []const u8) bool {
        return std.mem.startsWith(u8, file.rest(), text);
    }

    fn atComment(file: *const File) bool {
        return file.startsWith("//") or file.startsWith("/*");
    }

    /// If the line goes on in the next one.
    fn atContinuation(file: *const File) bool {
        return std.mem.eql(u8, file.rest(), "\\\n");
    }

    fn skipSpaces(file: *File) void {
        while (isSpace(file.peek())) file.pos += 1;
    }

    fn dropLine(file: *File) void {
        file.pos = file.line.items.len;
    }

    /// The name of a macro, or an empty string.
    fn takeName(file: *File) []const u8 {
        const start = file.pos;
        while (isNameChar(file.peek())) file.pos += 1;
        return file.line.items[start..file.pos];
    }

    /// Leaves out what is below an #if that is not true.
    fn skips(file: *const File) bool {
        return if (file.conditions.getLastOrNull()) |condition| condition.skip else false;
    }
};

fn isNameChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

pub const Parser = struct {
    /// For the macros and the names of the files.
    arena: std.heap.ArenaAllocator,
    /// Each one is included by the one before.
    files: std.ArrayList(File) = .empty,
    macros: std.StringHashMapUnmanaged(Macro) = .empty,
    include_paths: []const u8,
    /// Belongs to getline().
    buffer: ?[*]u8 = null,
    buffer_size: usize = 0,

    fn current(p: *Parser) *File {
        return &p.files.items[p.files.items.len - 1];
    }

    fn keep(p: *Parser, text: []const u8) [:0]const u8 {
        return p.arena.allocator().dupeSentinel(u8, text, 0) catch oom();
    }

    /// Returns false at the end of the file.
    fn readLine(p: *Parser) bool {
        const file = p.current();
        const length = getline(&p.buffer, &p.buffer_size, file.handle);
        if (length <= 0) return false;
        const line = p.buffer.?[0..cast(usize, length)];
        file.line.clearRetainingCapacity();
        file.line.appendSlice(gpa, std.mem.sliceTo(line, 0)) catch oom();
        file.pos = 0;
        file.expansions = 0;
        file.line_number += 1;
        return true;
    }

    /// Says where the problem is. The format and the arguments are those of printf().
    pub fn warn(p: *Parser, format: [*:0]const u8, args: anytype) void {
        @call(.auto, complain, .{ p, format } ++ args);
    }

    /// Goes to the next word. Returns false if there is none in this line.
    fn skipSpaces(p: *Parser) bool {
        const file = p.current();
        while (true) {
            file.skipSpaces();
            if (file.peek() == 0 or file.startsWith("//")) return false;
            if (file.atContinuation()) {
                if (!p.readLine()) {
                    p.warn(tr("premature end of file while expecting a new line after '\\'"), .{});
                    file.dropLine();
                    return false;
                }
            } else if (file.startsWith("/*")) {
                const start = file.line_number;
                file.pos += 2;
                while (std.mem.find(u8, file.rest(), "*/") == null) {
                    if (!p.readLine()) {
                        p.warn(tr("reached end of file while searching '*/' for comment started at line %d"), .{start});
                        file.dropLine();
                        return false;
                    }
                }
                file.pos += std.mem.find(u8, file.rest(), "*/").? + 2;
            } else return true;
        }
    }

    /// Reads a word, without the quotes, and with the values of the macros.
    fn word(p: *Parser) [:0]u8 {
        const file = p.current();
        var out: std.ArrayList(u8) = .empty;
        var expansions: u32 = 0;
        while (file.peek() != 0) {
            const c = file.peek();
            if (isSpace(c) or file.atComment()) break;
            if (c == '\\') {
                file.pos += 1;
                if (file.peek() == '\n' or file.peek() == 0) {
                    file.pos -= 1;
                    // Nothing can follow
                    if (!file.atContinuation()) file.dropLine();
                    break;
                }
                out.append(gpa, file.next()) catch oom();
            } else if (c == '"') {
                file.pos += 1;
                if (!takeQuoted(file, &out)) p.warn(tr("missing closing double-quote before end-of-line"), .{});
            } else if (c == '\'') {
                // It is for the shell, which needs the quotes
                const start = file.pos;
                file.pos += 1;
                const end = std.mem.findAnyPos(u8, file.line.items, file.pos, "'\n");
                const closed = end != null and file.line.items[end.?] == '\'';
                file.pos = if (end) |i| i + @intFromBool(closed) else file.line.items.len;
                out.appendSlice(gpa, file.line.items[start..file.pos]) catch oom();
                if (!closed) p.warn(tr("missing closing simple-quote before end-of-line"), .{});
            } else if (isNameChar(c)) {
                const name = file.takeName();
                if (p.macros.get(name)) |macro| {
                    if (expansions == max_expansions or file.expansions == max_line_expansions) {
                        p.warn(tr("too many nested macro expansions, breaking loop"), .{});
                        if (expansions < max_expansions) file.dropLine();
                        break;
                    }
                    expansions += 1;
                    file.expansions += 1;
                    p.expand(macro);
                } else out.appendSlice(gpa, name) catch oom();
            } else {
                out.append(gpa, file.next()) catch oom();
            }
        }
        return out.toOwnedSliceSentinel(gpa, 0) catch oom();
    }

    /// Returns false if the closing quote is missing.
    fn takeQuoted(file: *File, out: *std.ArrayList(u8)) bool {
        while (true) {
            var c = file.peek();
            if (c == 0 or c == '\n') return false;
            file.pos += 1;
            if (c == '"') return true;
            if (c == '\\') {
                c = file.peek();
                if (c == 0 or c == '\n') return false;
                file.pos += 1;
            }
            out.append(gpa, c) catch oom();
        }
    }

    /// Reads what comes after a #.
    fn directive(p: *Parser) void {
        const file = p.current();
        file.skipSpaces();
        const start = file.pos;
        while (file.peek() != 0 and !isSpace(file.peek())) file.pos += 1;
        const name = p.keep(file.line.items[start..file.pos]);
        const Directive = enum { include, define, ifdef, ifndef, @"else", endif };
        switch (std.meta.stringToEnum(Directive, name) orelse {
            p.warn(tr("unknown directive '#%s'"), .{name.ptr});
            return;
        }) {
            // The next line comes from the other file
            .include => return p.include(),
            .define => p.define(),
            .ifdef => p.condition("ifdef"),
            .ifndef => p.condition("ifndef"),
            .@"else" => if (p.openCondition(name)) |open| {
                const outer = file.conditions.items.len > 1 and
                    file.conditions.items[file.conditions.items.len - 2].skip;
                open.skip = outer or !open.skip;
            },
            .endif => if (p.openCondition(name) != null) {
                _ = file.conditions.pop();
            },
        }
        p.checkEnd();
    }

    fn checkEnd(p: *Parser) void {
        if (!p.skipSpaces()) return;
        const extra = dupe(p.current().rest());
        defer gpa.free(extra);
        p.warn(tr("extra text after '#' command is ignored: \"%.16s...\""), .{extra.ptr});
    }

    fn openCondition(p: *Parser, name: [:0]const u8) ?*Condition {
        const conditions = p.current().conditions.items;
        if (conditions.len > 0) return &conditions[conditions.len - 1];
        p.warn(tr("found #%s but has no matching #if"), .{name.ptr});
        return null;
    }

    fn condition(p: *Parser, name: [:0]const u8) void {
        if (!p.skipSpaces()) {
            p.warn(tr("missing macro name argument to #%s"), .{name.ptr});
            return;
        }
        const file = p.current();
        const defined = p.macros.contains(file.takeName());
        file.conditions.append(gpa, .{
            .directive = name,
            .line = file.line_number,
            .skip = file.skips() or defined != std.mem.eql(u8, name, "ifdef"),
        }) catch oom();
    }

    fn include(p: *Parser) void {
        if (!p.skipSpaces()) {
            p.warn(tr("no file name found for #include"), .{});
            return;
        }
        const file = p.current();
        const quote: u8 = switch (file.next()) {
            '<' => '>',
            '"' => '"',
            else => {
                p.warn(tr("file name must be enclosed in brackets or double-quotes for #define"), .{});
                return;
            },
        };
        const length = std.mem.findScalar(u8, file.rest(), quote) orelse {
            p.warn(tr("missing closing '%c' in filename specification"), .{@as(c_int, quote)});
            return;
        };
        const name = p.keep(file.rest()[0..length]);
        file.pos += length + 1;
        if (file.skips()) return;
        // While this file is still the current one
        p.checkEnd();

        if (p.files.items.len > max_includes + 1) {
            p.warn(tr("too many nested #include's"), .{});
            return;
        }
        const path = p.findInclude(name) orelse {
            p.warn(tr("could not find file \"%s\" for #include"), .{name.ptr});
            return;
        };
        const handle = std.c.fopen(path, "rb") orelse {
            p.warn(tr("could not find file \"%s\" for #include"), .{name.ptr});
            return;
        };
        p.files.append(gpa, .{ .name = path, .handle = handle }) catch oom();
    }

    /// First in the directory of the current file.
    fn findInclude(p: *Parser, name: [:0]const u8) ?[:0]const u8 {
        if (!std.fs.path.isAbsolute(name)) {
            const from = p.current().name;
            const dir = from[0..if (std.mem.findScalarLast(u8, from, '/')) |slash| slash + 1 else 0];
            const path = std.mem.concatWithSentinel(p.arena.allocator(), u8, &.{ dir, name }, 0) catch oom();
            if (std.c.access(path, std.c.F_OK) == 0) return path;
        }
        const found = files.find(p.include_paths, name) orelse return null;
        defer gpa.free(found);
        return p.keep(found);
    }

    fn define(p: *Parser) void {
        if (!p.skipSpaces()) {
            p.warn(tr("no macro name found for #define"), .{});
            return;
        }
        const file = p.current();
        const name = p.keep(file.takeName());
        var parameters: std.ArrayList([]const u8) = .empty;
        const has_parameters = file.peek() == '(';
        if (has_parameters and !p.readParameters(name, &parameters)) {
            // Without more warnings about this line
            file.dropLine();
            return;
        }
        if (file.skips()) {
            file.dropLine();
            return;
        }
        const parts = p.readDefinition(parameters.items);
        const entry = p.macros.getOrPut(p.arena.allocator(), name) catch oom();
        if (entry.found_existing) {
            p.warn(tr("macro \"%s\" already defined, ignoring redefinition"), .{name.ptr});
            return;
        }
        entry.value_ptr.* = .{
            .name = name,
            .arguments = if (has_parameters) parameters.items.len else null,
            .value = .{ .parts = parts },
        };
    }

    fn readParameters(p: *Parser, macro: [:0]const u8, list: *std.ArrayList([]const u8)) bool {
        const file = p.current();
        file.pos += 1;
        while (true) {
            if (!p.skipSpaces()) break;
            if (file.peek() == ')' and list.items.len == 0) {
                file.pos += 1;
                return true;
            }
            const name = file.takeName();
            if (name.len == 0) {
                p.warn(
                    tr("invalid character '%c' in arg-list for macro \"%s\" while expecting parameter name"),
                    .{ @as(c_int, file.peek()), macro.ptr },
                );
                return false;
            }
            list.append(p.arena.allocator(), p.keep(name)) catch oom();
            if (!p.skipSpaces()) break;
            switch (file.next()) {
                ')' => return true,
                ',' => {},
                else => |c| {
                    p.warn(
                        tr("invalid character '%c' in arg-list for macro \"%s\" while expecting ',' or ')'"),
                        .{ @as(c_int, c), macro.ptr },
                    );
                    return false;
                },
            }
        }
        p.warn(tr("premature end of file while reading arg-list for macro \"%s\""), .{macro.ptr});
        return false;
    }

    /// Reads the value of a macro until the end of the line.
    fn readDefinition(p: *Parser, parameters: []const []const u8) []const Part {
        const arena = p.arena.allocator();
        const file = p.current();
        var parts: std.ArrayList(Part) = .empty;
        var text: std.ArrayList(u8) = .empty;
        while (p.skipSpaces()) {
            if (isNameChar(file.peek())) {
                const name = file.takeName();
                const parameter = for (parameters, 0..) |parameter, i| {
                    if (std.mem.eql(u8, parameter, name)) break i;
                } else null;
                if (parameter) |i| {
                    parts.append(arena, .{ .text = text.toOwnedSlice(arena) catch oom() }) catch oom();
                    parts.append(arena, .{ .argument = i }) catch oom();
                } else text.appendSlice(arena, name) catch oom();
                if (parameter != null or isSpace(file.peek())) text.append(arena, ' ') catch oom();
            } else {
                while (file.peek() != 0) {
                    if (isNameChar(file.peek()) or file.atComment() or file.atContinuation()) break;
                    text.append(arena, file.next()) catch oom();
                }
            }
        }
        parts.append(arena, .{ .text = text.items }) catch oom();
        return parts.items;
    }

    /// Puts the value of the macro before the rest of the line.
    fn expand(p: *Parser, macro: Macro) void {
        const name = macro.name;
        const file = p.current();
        var arguments: std.ArrayList([]const u8) = .empty;
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(gpa);
        defer arguments.deinit(gpa);
        if (macro.arguments) |count| {
            if (!p.readArguments(name, count, &arguments, &text)) return;
        }

        var line: std.ArrayList(u8) = .empty;
        switch (macro.value) {
            .builtin => |builtin| p.appendBuiltin(builtin, &line),
            .parts => |parts| for (parts) |part| {
                line.appendSlice(gpa, switch (part) {
                    .text => |t| t,
                    .argument => |i| arguments.items[i],
                }) catch oom();
            },
        }
        line.appendSlice(gpa, file.rest()) catch oom();
        if (line.items.len > max_line) {
            p.warn(tr("expansion for macro \"%s\" too big, line truncated"), .{name.ptr});
            line.shrinkRetainingCapacity(max_line);
            file.expansions = max_line_expansions;
        }
        file.line.deinit(gpa);
        file.line = line;
        file.pos = 0;
    }

    /// The arguments are parts of the text.
    fn readArguments(
        p: *Parser,
        macro: [:0]const u8,
        count: usize,
        list: *std.ArrayList([]const u8),
        text: *std.ArrayList(u8),
    ) bool {
        const file = p.current();
        _ = p.skipSpaces();
        if (file.peek() != '(') {
            p.warn(tr("macro \"%s\" needs parenthesis for arguments"), .{macro.ptr});
            return false;
        }
        file.pos += 1;
        _ = p.skipSpaces();

        var ends: std.ArrayList(usize) = .empty;
        defer ends.deinit(gpa);
        var depth: u32 = 0;
        while (true) {
            const c = file.peek();
            if (isSpace(c)) {
                text.append(gpa, ' ') catch oom();
                _ = p.skipSpaces();
                continue;
            }
            if (c == 0 or file.startsWith("//")) {
                p.warn(tr("premature end of line while searching for arguments to macro \"%s\""), .{macro.ptr});
                return false;
            }
            file.pos += 1;
            switch (c) {
                '"', '\'' => {
                    const end = std.mem.findScalar(u8, file.rest(), c) orelse {
                        p.warn(tr("missing closing quote or double-quote before end-of-line"), .{});
                        file.dropLine();
                        return false;
                    };
                    text.appendSlice(gpa, file.line.items[file.pos - 1 ..][0 .. end + 2]) catch oom();
                    file.pos += end + 1;
                    continue;
                },
                '(' => depth += 1,
                ')' => if (depth == 0) break else {
                    depth -= 1;
                },
                ',' => if (depth == 0) {
                    ends.append(gpa, text.items.len) catch oom();
                    if (ends.items.len >= count) {
                        p.warn(
                            tr("too many arguments for macro \"%s\", expected only %d"),
                            .{ macro.ptr, cast(c_int, count) },
                        );
                        return false;
                    }
                    continue;
                },
                else => {},
            }
            text.append(gpa, c) catch oom();
        }
        ends.append(gpa, text.items.len) catch oom();
        if (ends.items.len < count) {
            p.warn(
                tr("not enough arguments for macro \"%s\", expected %d but got only %d"),
                .{ macro.ptr, cast(c_int, count), cast(c_int, ends.items.len) },
            );
            return false;
        }
        var start: usize = 0;
        for (ends.items) |end| {
            list.append(gpa, text.items[start..end]) catch oom();
            start = end;
        }
        return true;
    }

    fn appendBuiltin(p: *Parser, builtin: Builtin, line: *std.ArrayList(u8)) void {
        const uid = std.c.getuid();
        switch (builtin) {
            .__BASE_FILE__ => line.print(gpa, "\"{s}\"", .{p.files.items[0].name}) catch oom(),
            .__FILE__ => line.print(gpa, "\"{s}\"", .{p.current().name}) catch oom(),
            .__INCLUDE_LEVEL__ => line.print(gpa, "{d}", .{p.files.items.len - 1}) catch oom(),
            .__LINE__ => line.print(gpa, "{d}", .{p.current().line_number}) catch oom(),
            .UID => line.print(gpa, "{d}", .{uid}) catch oom(),
            .USER => {
                const name = getlogin() orelse if (std.c.getpwuid(uid)) |user| user.name else null;
                if (name) |n| {
                    line.appendSlice(gpa, span(n)) catch oom();
                } else {
                    p.warn(tr("could not determine %s"), .{"USER"});
                    line.print(gpa, "{d}", .{uid}) catch oom();
                }
            },
            .HOST => {
                var buffer: [std.posix.HOST_NAME_MAX + 1]u8 = undefined;
                const name = if (std.c.getenv("HOSTNAME") orelse std.c.getenv("HOST")) |value|
                    span(value)
                else if (std.c.gethostname(&buffer, buffer.len) == 0)
                    std.mem.sliceTo(&buffer, 0)
                else unknown: {
                    p.warn(tr("could not determine %s"), .{"HOSTNAME"});
                    break :unknown "???";
                };
                line.appendSlice(gpa, name) catch oom();
            },
        }
    }

    fn closeInclude(p: *Parser) void {
        var file = p.files.pop().?;
        _ = std.c.fclose(file.handle);
        file.deinit();
    }

    /// Goes to the next line that has something for a menu.
    fn nextEntry(p: *Parser) bool {
        while (true) {
            if (!p.readLine()) {
                const file = p.current();
                while (file.conditions.pop()) |open| {
                    p.warn(tr("missing #endif to match #%s at line %d"), .{ open.directive.ptr, open.line });
                }
                if (p.files.items.len == 1) return false;
                p.closeInclude();
                continue;
            }
            if (!p.skipSpaces()) continue;
            if (p.current().peek() == '#') {
                p.current().pos += 1;
                p.directive();
            } else if (!p.current().skips()) return true;
        }
    }

    /// The file still belongs to the caller, who may be reading from a program
    /// that never ends: it is only read as far as needed.
    pub fn create(name: []const u8, file: *FILE, include_paths: []const u8) *Parser {
        const p = gpa.create(Parser) catch oom();
        p.* = .{ .arena = .init(gpa), .include_paths = include_paths };
        p.files.append(gpa, .{ .name = p.keep(name), .handle = file }) catch oom();
        for (std.enums.values(Builtin)) |builtin| {
            p.macros.put(p.arena.allocator(), @tagName(builtin), .{
                .name = @tagName(builtin),
                .value = .{ .builtin = builtin },
            }) catch oom();
        }
        return p;
    }

    pub fn destroy(p: *Parser) void {
        while (p.files.items.len > 1) p.closeInclude();
        p.files.items[0].deinit();
        p.files.deinit(gpa);
        std.c.free(p.buffer);
        p.arena.deinit();
        gpa.destroy(p);
    }

    /// A macro without arguments.
    pub fn register(p: *Parser, name: []const u8, value: []const u8) void {
        const arena = p.arena.allocator();
        const parts = arena.dupe(Part, &.{.{ .text = p.keep(value) }}) catch oom();
        const key = p.keep(name);
        p.macros.put(arena, key, .{ .name = key, .value = .{ .parts = parts } }) catch oom();
    }

    /// The name of the menu, not of a file that it includes.
    pub fn filename(p: *const Parser) [:0]const u8 {
        return p.files.items[0].name;
    }

    /// Null at the end of the menu.
    pub fn next(p: *Parser) ?Line {
        if (!p.nextEntry()) return null;
        var line: Line = .{ .title = p.word() };
        while (true) {
            if (!p.skipSpaces()) return line;
            const first = p.word();
            if (!std.mem.eql(u8, first, "SHORTCUT")) {
                line.command = first;
                break;
            }
            gpa.free(first);
            if (!p.skipSpaces()) return line;
            if (line.shortcut) |old| {
                p.warn(tr("multiple SHORTCUT definition not valid"), .{});
                gpa.free(old);
            }
            line.shortcut = p.word();
        }

        var words: std.ArrayList(u8) = .empty;
        var count: usize = 0;
        while (p.skipSpaces()) : (count += 1) {
            const part = p.word();
            defer gpa.free(part);
            if (count > 0) words.append(gpa, ' ') catch oom();
            words.appendSlice(gpa, part) catch oom();
        }
        if (count > 0) line.parameter = words.toOwnedSliceSentinel(gpa, 0) catch oom();
        return line;
    }
};

/// What is not in the line is null.
pub const Line = struct {
    title: [:0]u8,
    command: ?[:0]u8 = null,
    parameter: ?[:0]u8 = null,
    shortcut: ?[:0]u8 = null,

    pub fn deinit(line: Line) void {
        gpa.free(line.title);
        for ([_]?[:0]u8{ line.command, line.parameter, line.shortcut }) |text| if (text) |t| gpa.free(t);
    }
};

fn complain(p: *Parser, format: [*:0]const u8, ...) callconv(.c) void {
    var args = @cVaStart();
    defer @cVaEnd(&args);
    var buffer: [1024]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    _ = message.formatC(&w, format, &args);
    buffer[w.end] = 0;

    if (@import("builtin").is_test) return;
    const name = p.current().name.ptr;
    const line = p.current().line_number;
    message.send("WMenuParser", name, line, .warning, "%s", w.buffered().ptr);
    var parents = std.mem.reverseIterator(p.files.items[0 .. p.files.items.len - 1]);
    while (parents.next()) |parent| {
        message.send(
            "WMenuParser",
            name,
            line,
            .warning,
            tr("   included from file \"%s\" at line %d"),
            parent.name.ptr,
            parent.line_number,
        );
    }
}

const testing = std.testing;
extern "c" fn fmemopen(buffer: [*]const u8, size: usize, mode: [*:0]const u8) ?*FILE;

/// Each expected line is "title|command|parameter|shortcut".
fn expectMenu(text: []const u8, expected: []const u8) !void {
    const file = fmemopen(text.ptr, text.len, "r") orelse return error.OutOfMemory;
    defer _ = std.c.fclose(file);
    const p: *Parser = .create("test", file, "/nowhere");
    defer p.destroy();
    p.register("DEPTH", "24");

    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    while (p.next()) |line| {
        defer line.deinit();
        for ([_]?[:0]u8{ line.title, line.command, line.parameter, line.shortcut }, 0..) |string, i| {
            try out.writer.print("{s}{s}", .{ if (i > 0) "|" else "", string orelse "-" });
        }
        try out.writer.writeByte('\n');
    }
    try testing.expectEqualStrings(expected, out.written());
}

test "words" {
    try expectMenu(
        \\// Comment
        \\"My Menu" MENU /* over
        \\ two lines */
        \\  "a \"b\"" SHORTCUT Mod1+F1 EXEC sh  -c 'x "$1"' \
        \\    file\ name // end
        \\
        \\Empty EXEC ""
        \\Nothing
    ,
        \\My Menu|MENU|-|-
        \\a "b"|EXEC|sh -c 'x "$1"' file name|Mod1+F1
        \\Empty|EXEC||-
        \\Nothing|-|-|-
        \\
    );
}

test "macros" {
    try expectMenu(
        \\#define TERM xterm -e
        \\#define RUN(a, b) EXEC "a and" b TERM a!
        \\#define TWICE(x) x x
        \\#define LOOP LOOP
        \\one EXEC TERM vi DEPTH-DEPTHS "DEPTH"
        \\two RUN(sh, f(1, 2) g)
        \\three EXEC TWICE("a, b") TWICE( 'c)' )
        \\four EXEC TWICE(1, 2)
        \\five EXEC __LINE__ __INCLUDE_LEVEL__ __FILE__ LOOP x
    ,
        \\one|EXEC|xterm -e vi 24-DEPTHS DEPTH|-
        \\two|EXEC|sh and f(1, 2) g xterm -e sh !|-
        \\three|EXEC|a, b a, b 'c)' 'c)'|-
        \\four|EXEC| 2)|-
        \\five|EXEC|9 0 test  x|-
        \\
    );
}

test "conditions" {
    try expectMenu(
        \\#ifdef DEPTH
        \\a EXEC 1
        \\#ifndef DEPTH
        \\b EXEC 2
        \\#ifdef DEPTH
        \\c EXEC 3
        \\#else
        \\d EXEC 4
        \\#endif
        \\#else
        \\e EXEC 5
        \\#endif
        \\#endif
        \\#endif
        \\#ifdef NOTHING
        \\#define A 1
        \\#include "nothing"
        \\#endif
        \\#ifndef A
        \\f EXEC 6
    ,
        \\a|EXEC|1|-
        \\e|EXEC|5|-
        \\f|EXEC|6|-
        \\
    );
}

test "macros that contain themselves" {
    const text =
        \\#define A - A
        \\#define B(x) - B(x x)
        \\A
        \\B(1)
        \\end EXEC it
    ;
    const file = fmemopen(text, text.len, "r") orelse return error.OutOfMemory;
    defer _ = std.c.fclose(file);
    const p: *Parser = .create("test", file, "");
    defer p.destroy();
    for ([_][]const u8{ "-", "-", "end" }) |title| {
        const line = p.next().?;
        defer line.deinit();
        try testing.expectEqualStrings(title, line.title);
    }
    try testing.expectEqual(null, p.next());
}
