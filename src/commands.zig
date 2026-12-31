//! Commands of the user, before they are started.

const std = @import("std");
const common = @import("common.zig");
const cursors = @import("x11/cursors.zig");
const dialogs = @import("dialogs.zig");
const events = @import("x11/events.zig");
const input = @import("x11/input.zig");
const main = @import("main.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const selection_zig = @import("x11/selection.zig");
const shutdown = @import("shutdown.zig");
const windows = @import("window.zig");
const workspaces = @import("workspace.zig");
const tr = common.tr;
const c = common.c;
const gpa = common.gpa;
const span = std.mem.span;

/// Replaces what stands for something else:
///
/// %s  the selection
/// %w  the window with the focus
/// %W  the number of the workspace
/// %a  what the user types. %a(title,message) says what for.
/// %A  the same, but with a history. %A(title,message,name) says which one.
/// %d  what was dropped on the icon in the dock
///
/// A backslash stands before a character that is meant as it is, and \n, \r and \t are
/// known. NULL if something is not there, or if the user does not want it any more.
pub fn ExpandOptions(screen: *screens.Screen, command: [*:0]const u8) ?[*:0]u8 {
    return expand(screen, span(command), .shell) catch common.oom();
}

/// The same for a command that is split by Arguments afterwards. That takes the backslashes
/// away, so they stay here, and those of the selection get another one.
pub fn expandForArguments(screen: *screens.Screen, command: [*:0]const u8) ?[*:0]u8 {
    return expand(screen, span(command), .arguments) catch common.oom();
}

fn expand(screen: *screens.Screen, line: [:0]const u8, reader: enum { shell, arguments }) error{OutOfMemory}!?[*:0]u8 {
    var result: std.ArrayList(u8) = .empty;
    defer result.deinit(gpa);
    var selection: ?[*:0]u8 = null;
    defer common.free(selection);

    var i: usize = 0;
    while (i < line.len) : (i += 1) switch (line[i]) {
        '\\' => {
            i += 1;
            if (i < line.len) switch (line[i]) {
                'n' => try result.append(gpa, '\n'),
                'r' => try result.append(gpa, '\r'),
                't' => try result.append(gpa, '\t'),
                else => |character| {
                    if (reader == .arguments) try result.append(gpa, '\\');
                    try result.append(gpa, character);
                },
            };
        },
        '%' => {
            i += 1;
            if (i < line.len) switch (line[i]) {
                'w' => if (focused(screen)) |window|
                    try result.print(gpa, "0x{x}", .{@as(u32, @truncate(window.client_win))})
                else
                    try result.append(gpa, ' '),
                'W' => try result.print(gpa, "0x{x}", .{@as(u32, @bitCast(workspaces.active(screen))) +% 1}),
                'a', 'A' => |kind| {
                    const texts: Texts = try .read(line, &i);
                    defer texts.deinit();
                    const answer = texts.ask(screen, kind == 'A') orelse return null;
                    defer common.free(answer);
                    try result.appendSlice(gpa, span(answer));
                },
                'd' => if (@hasDecl(c, "USE_DOCK_XDND"))
                    try result.appendSlice(gpa, span(screen.xdestring orelse return null))
                else
                    try result.appendSlice(gpa, "%d"),
                's' => {
                    if (selection == null) selection = selection_zig.wSelectedText(screen);
                    for (span(selection orelse {
                        common.warning(@src(), tr("selection not available"), .{});
                        return null;
                    })) |character| {
                        if (character == '\\' and reader == .arguments) try result.append(gpa, '\\');
                        try result.append(gpa, character);
                    }
                },
                else => |character| try result.appendSlice(gpa, &.{ '%', character }),
            } else try result.append(gpa, '%');
        },
        else => |character| try result.append(gpa, character),
    };
    return (try result.toOwnedSliceSentinel(gpa, 0)).ptr;
}

fn focused(screen: *const screens.Screen) ?*const windows.Window {
    const window: *const windows.Window = screen.focused_window orelse return null;
    return if (window.flags.focused) window else null;
}

/// For the question to the user.
const Texts = struct {
    title: ?[:0]u8 = null,
    message: ?[:0]u8 = null,
    /// Of the history.
    name: ?[:0]u8 = null,

    /// In parentheses after the character at the position, which moves to the last one
    /// that belongs to them. To the end of the line if they are not closed.
    fn read(line: [:0]const u8, position: *usize) error{OutOfMemory}!Texts {
        var texts: Texts = .{};
        errdefer texts.deinit();
        if (line[position.* + 1] != '(') return texts;
        position.* += 1;
        texts.title = try part(line, position, ",)");
        if (texts.title == null or line[position.*] != ',') return texts;
        texts.message = try part(line, position, ",)");
        if (texts.message == null or line[position.*] != ',') return texts;
        texts.name = try part(line, position, ")");
        return texts;
    }

    /// Starts after the position. Other parentheses may be inside.
    fn part(line: [:0]const u8, position: *usize, ends: []const u8) error{OutOfMemory}!?[:0]u8 {
        position.* += 1;
        const start = position.*;
        var depth: usize = 0;
        while (position.* < line.len) : (position.* += 1) {
            const character = line[position.*];
            if (character == '(') {
                depth += 1;
            } else if (depth > 0) {
                if (character == ')') depth -= 1;
            } else if (std.mem.findScalar(u8, ends, character) != null) {
                return try gpa.dupeSentinel(u8, line[start..position.*], 0);
            }
        }
        return null;
    }

    /// The answer is for free(). Null if there is none.
    fn ask(texts: Texts, screen: *screens.Screen, has_history: bool) ?[*:0]u8 {
        const title = translated(texts.title orelse "Program Arguments");
        const message = translated(texts.message orelse "Enter command arguments:");
        return if (has_history)
            dialogs.wAdvancedInputDialog(screen, title, message, texts.name orelse "", null)
        else
            dialogs.wInputDialog(screen, title, message, null);
    }

    /// The translation of an empty text describes the translations.
    fn translated(text: [:0]const u8) [*:0]const u8 {
        return if (text.len > 0) tr(text) else text;
    }

    fn deinit(texts: Texts) void {
        for ([_]?[:0]u8{ texts.title, texts.message, texts.name }) |maybe| if (maybe) |text| gpa.free(text);
    }
};

/// In a shell.
pub fn ExecuteInputCommand(screen: *screens.Screen, line: [*:0]const u8) void {
    const command = ExpandOptions(screen, line) orelse return;
    defer common.free(command);
    _ = input.wGrabPointer(screen.root_win, true, 0, cursors.shapes.wait);
    events.wWaitForServer();
    main.ExecuteShellCommand(screen, command);
    input.wUngrabPointer();
    events.wWaitForServer();
}

/// For ExecuteExitCommand().
pub const quick = 1;

/// Asks the user first, but not with `quick`.
pub fn ExecuteExitCommand(screen: *screens.Screen, mode: c_long) void {
    // The dialog lets the user choose this again
    const static = struct {
        var inside = false;
    };
    if (static.inside) return;
    static.inside = true;
    defer static.inside = false;

    if (mode != quick) {
        const save_session = preferences.save_session_on_exit;
        const answer = dialogs.wExitDialog(
            screen,
            tr("Exit"),
            tr("Are you sure you want to quit Window Maker?"),
            tr("Exit"),
            tr("Cancel"),
            null,
        );
        // Then this does not change, either
        if (answer == dialogs.Answer.alternate) preferences.save_session_on_exit = save_session;
        if (answer != dialogs.Answer.default) return;
    }
    shutdown.Shutdown(.exit);
}
