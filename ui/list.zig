//! Rows of text, one of which can be chosen, with a scroller at the left.

const std = @import("std");
const builtin = @import("builtin");
const render = @import("render");
const draw = @import("draw.zig");
const scroller_zig = @import("scroller.zig");
const Key = @import("field.zig").Key;
const Canvas = render.Canvas;
const Font = render.Font;
const Rect = render.Rect;
const colors = draw.colors;

const gpa = if (builtin.is_test) std.testing.allocator else std.heap.c_allocator;

const scroller_w = scroller_zig.width;

/// Draws a row instead of the list, on a background that is there already.
pub const RowPainter = struct {
    context: *anyopaque,
    call: *const fn (context: *anyopaque, canvas: Canvas, place: Rect, row: usize, text: []const u8) void,
};

pub const List = struct {
    font: *Font,
    row_h: i32,
    painter: ?RowPainter = null,
    rows: std.ArrayList([]const u8) = .empty,
    selected: ?usize = null,
    /// The first row that is visible.
    top: usize = 0,
    held: Held = .nothing,
    scroller: scroller_zig.Scroller = .{},
    /// The start of a row that the user is typing.
    typed: [32]u8 = undefined,
    typed_len: usize = 0,
    typed_at: u32 = 0,
    /// Where the mouse was pressed at last.
    pressed: ?usize = null,

    /// What the mouse has.
    const Held = enum {
        nothing,
        rows,
        /// The mouse is outside, so it scrolls.
        above,
        below,
        scroller,
    };

    pub fn init(font: *Font) List {
        return .{ .font = font, .row_h = font.height + 1 };
    }

    pub fn deinit(list: *List) void {
        list.clear();
        list.rows.deinit(gpa);
    }

    pub fn clear(list: *List) void {
        for (list.rows.items) |row| gpa.free(row);
        list.rows.clearRetainingCapacity();
        list.selected = null;
        list.top = 0;
        list.held = .nothing;
        list.scroller = .{};
        list.typed_len = 0;
        list.pressed = null;
    }

    pub fn append(list: *List, text: []const u8) error{OutOfMemory}!void {
        try list.insert(list.rows.items.len, text);
    }

    /// The one that is chosen stays the same.
    pub fn insert(list: *List, row: usize, text: []const u8) error{OutOfMemory}!void {
        const own = try gpa.dupe(u8, text);
        errdefer gpa.free(own);
        try list.rows.insert(gpa, row, own);
        list.scroller.position = null;
        if (list.selected) |*selected| if (selected.* >= row) {
            selected.* += 1;
        };
    }

    /// The row stays chosen if it was.
    pub fn replace(list: *List, row: usize, text: []const u8) error{OutOfMemory}!void {
        const own = try gpa.dupe(u8, text);
        gpa.free(list.rows.items[row]);
        list.rows.items[row] = own;
    }

    /// The other visible rows stay near their places. None is chosen if it was this one.
    pub fn remove(list: *List, r: Rect, row: usize) void {
        gpa.free(list.rows.orderedRemove(row));
        const n = list.fitting(r) + list.partial(r);
        list.setTop(r, if (row <= list.top + n) list.top -| 1 else list.top);
        const selected = list.selected orelse return;
        list.selected = if (selected == row) null else if (selected > row) selected - 1 else selected;
    }

    /// 1 if there is space for a part of another row.
    fn partial(list: *const List, r: Rect) usize {
        return @intFromBool(list.fitting(r) * @as(usize, @intCast(list.row_h)) < r.h - 4);
    }

    pub fn scrollToEnd(list: *List, r: Rect) void {
        list.setTop(r, list.rows.items.len);
    }

    pub fn sort(list: *List) void {
        std.mem.sort([]const u8, list.rows.items, {}, struct {
            fn lessThan(_: void, a: []const u8, b: []const u8) bool {
                return std.mem.order(u8, a, b) == .lt;
            }
        }.lessThan);
    }

    // Scrolling

    /// The rows that are visible as a whole.
    fn fitting(list: *const List, r: Rect) usize {
        return @intCast(@max(1, @divTrunc(r.h - 4, list.row_h)));
    }

    fn lastTop(list: *const List, r: Rect) usize {
        return list.rows.items.len -| list.fitting(r);
    }

    pub fn setTop(list: *List, r: Rect, top: usize) void {
        list.top = @min(top, list.lastTop(r));
        list.scroller.position = null;
    }

    fn scroll(list: *List, r: Rect, up: bool, amount: usize) void {
        list.setTop(r, if (up) list.top -| amount else list.top + amount);
    }

    pub const Step = enum { some, line, page };

    pub fn wheel(list: *List, r: Rect, up: bool, step: Step) void {
        const n = list.fitting(r);
        list.scroll(r, up, switch (step) {
            .some => @max(1, n / 3),
            .line => 1,
            .page => @max(1, n -| 1),
        });
    }

    pub fn select(list: *List, r: Rect, row: usize) void {
        list.selected = row;
        const n = list.fitting(r);
        if (row < list.top) list.setTop(r, row);
        if (row >= list.top + n) list.setTop(r, row + 1 - n);
    }

    fn bar(r: Rect) Rect {
        return .{ .x = r.x + 1, .y = r.y + 1, .w = scroller_w, .h = r.h - 2 };
    }

    fn range(list: *const List, r: Rect) scroller_zig.Range {
        return .{ .first = @intCast(list.top), .shown = @intCast(list.fitting(r)), .total = @intCast(list.rows.items.len) };
    }

    fn take(list: *List, r: Rect, step: scroller_zig.Step) void {
        const page = list.fitting(r) -| 1;
        list.scroll(r, step == .back or step == .page_back, if (step == .back or step == .forward) 1 else page);
    }

    // The mouse

    fn rowAt(list: *const List, r: Rect, y: i32) ?usize {
        if (y < r.y + 2) return null;
        const row = list.top + @as(usize, @intCast(@divTrunc(y - r.y - 2, list.row_h)));
        return if (row < list.rows.items.len) row else null;
    }

    /// The second button does something else in the scroller.
    /// Returns whether it was the same row as before.
    pub fn press(list: *List, r: Rect, x: i32, y: i32, other_button: bool) bool {
        if (x > r.x + scroller_w) {
            list.held = .rows;
            const row = list.rowAt(r, y);
            defer list.pressed = row;
            if (row != null) list.selected = row;
            return row != null and row == list.pressed;
        }
        list.held = .scroller;
        if (list.scroller.press(bar(r), list.range(r), x, y, other_button)) |step| list.take(r, step);
        return false;
    }

    pub fn drag(list: *List, r: Rect, x: i32, y: i32) void {
        switch (list.held) {
            .nothing => {},
            .rows, .above, .below => {
                if (y <= r.y) {
                    list.held = .above;
                } else if (y >= r.y + r.h) {
                    list.held = .below;
                } else {
                    list.held = .rows;
                    if (list.rowAt(r, y)) |row| list.selected = row;
                }
            },
            .scroller => if (list.scroller.drag(bar(r), list.range(r), x, y)) |first| {
                list.top = @intCast(first);
            },
        }
    }

    /// Whether a row is chosen now.
    pub fn release(list: *List) bool {
        defer list.held = .nothing;
        list.scroller.release();
        return switch (list.held) {
            .rows, .above, .below => list.selected != null,
            else => false,
        };
    }

    /// After how much time `repeat` has to be called, in ms.
    pub fn delay(list: *const List) ?c_int {
        return switch (list.held) {
            .nothing, .rows => null,
            .above, .below => 100,
            .scroller => list.scroller.delay(),
        };
    }

    pub fn tick(list: *List, r: Rect) void {
        switch (list.held) {
            .nothing, .rows => {},
            .scroller => if (list.scroller.tick()) |step| list.take(r, step),
            .above => if (list.top > 0) list.select(r, list.top - 1),
            .below => {
                const next = list.top + list.fitting(r) + list.partial(r);
                if (next < list.rows.items.len) list.selected = next;
                list.setTop(r, list.top + 1);
            },
        }
    }

    // Keys

    /// Whether another row is chosen now.
    pub fn key(list: *List, r: Rect, pressed: Key) bool {
        const n = list.rows.items.len;
        if (n == 0) return false;
        const page = list.fitting(r);
        const from = list.selected orelse list.top;
        const row = switch (pressed.symbol) {
            .up => if (list.selected) |now| now -| 1 else 0,
            .down => if (list.selected) |now| now + 1 else 0,
            .page_up => from -| page,
            .page_down => from + page,
            .home => 0,
            .end => n - 1,
            .other => list.search(pressed) orelse return false,
            else => return false,
        };
        const old = list.selected;
        list.select(r, @min(row, n - 1));
        return old != list.selected;
    }

    fn search(list: *List, pressed: Key) ?usize {
        if (pressed.control or pressed.text.len != 1 or !std.ascii.isAlphanumeric(pressed.text[0])) return null;
        if (pressed.time -% list.typed_at > 700) list.typed_len = 0;
        list.typed_at = pressed.time;
        if (list.typed_len == list.typed.len) return null;
        list.typed[list.typed_len] = pressed.text[0];
        list.typed_len += 1;
        for (list.rows.items, 0..) |row, i| {
            if (std.ascii.startsWithIgnoreCase(row, list.typed[0..list.typed_len])) return i;
        }
        return null;
    }

    // Drawing

    pub fn paint(list: *const List, whole: Canvas, r: Rect) void {
        const canvas = whole.clipped(r);
        const x = r.x + scroller_w - 1;
        const w = r.w - scroller_w - 1;
        var y = r.y + 3;
        for (list.rows.items[list.top..], list.top..) |row, i| {
            if (y >= r.y + r.h) break;
            const place: Rect = .{ .x = x, .y = y, .w = w, .h = list.row_h };
            const row_canvas = canvas.clipped(place);
            if (list.selected == i) row_canvas.fill(place, colors.white);
            if (list.painter) |painter| {
                painter.call(painter.context, row_canvas, place, i, row);
            } else {
                row_canvas.text(list.font, x + 4, y, row, colors.black);
            }
            y += list.row_h;
        }
        draw.drawRelief(canvas, r, .sunken);
        list.scroller.paint(canvas, bar(r), list.range(r));
    }
};

const testing = std.testing;

test List {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var list: List = .init(font);
    defer list.deinit();
    list.row_h = 10;
    // Space for ten rows
    const r: Rect = .{ .x = 5, .y = 5, .w = 100, .h = 104 };

    // Nothing to do if it is empty
    _ = list.press(r, 60, 20, false);
    try testing.expect(!list.release());
    try testing.expect(!list.key(r, .{ .symbol = .down }));
    list.wheel(r, false, .page);
    try testing.expectEqual(null, list.scroller.knob(List.bar(r), list.range(r)));

    for (0..30) |i| {
        var name: [8]u8 = undefined;
        try list.append(std.fmt.bufPrint(&name, "row{d:0>2}", .{29 - i}) catch unreachable);
    }
    list.sort();
    try testing.expectEqualStrings("row00", list.rows.items[0]);

    // A row, also when the mouse moves
    _ = list.press(r, 60, 5 + 2 + 15, false);
    try testing.expectEqual(1, list.selected);
    list.drag(r, 60, 5 + 2 + 35);
    try testing.expect(list.release());
    try testing.expectEqual(3, list.selected);

    // It scrolls while the mouse is below it, until the end
    _ = list.press(r, 60, 50, false);
    list.drag(r, 60, 200);
    try testing.expectEqual(100, list.delay());
    for (0..40) |_| list.tick(r);
    try testing.expectEqual(29, list.selected);
    try testing.expectEqual(20, list.top);
    try testing.expect(list.release());
    try testing.expectEqual(null, list.delay());

    // The knob is at the end then, and can be moved to the start
    const knob_place = list.scroller.knob(List.bar(r), list.range(r)).?;
    try testing.expectEqual(knob_place.slot, knob_place.y + knob_place.h);
    _ = list.press(r, 10, 5 + 3 + knob_place.y + 1, false);
    list.drag(r, 10, -100);
    try testing.expectEqual(0, list.top);
    list.drag(r, 10, 1000);
    try testing.expectEqual(20, list.top);
    try testing.expect(!list.release());

    // The arrows
    _ = list.press(r, 10, 5 + 104 - 30, false);
    try testing.expectEqual(19, list.top);
    try testing.expectEqual(200, list.delay());
    list.tick(r);
    try testing.expectEqual(18, list.top);
    try testing.expectEqual(40, list.delay());
    _ = list.release();

    try testing.expect(list.key(r, .{ .symbol = .home }));
    try testing.expectEqual(0, list.top);
    try testing.expect(!list.key(r, .{ .symbol = .up }));
    try testing.expect(list.key(r, .{ .symbol = .end }));
    for ("Row1", 0..) |character, i| _ = list.key(r, .{ .text = &.{character}, .time = 1000 + 100 * @as(u32, @intCast(i)) });
    try testing.expectEqual(10, list.selected);
    // Just visible
    try testing.expectEqual(1, list.top);
    try testing.expect(list.key(r, .{ .symbol = .page_down }));
    try testing.expectEqual(20, list.selected);
    try testing.expect(!list.key(r, .{ .text = "/", .time = 9000 }));
}

test "other rows" {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    var list: List = .init(font);
    defer list.deinit();
    list.row_h = 10;
    // Space for three rows and a part of one
    const r: Rect = .{ .x = 0, .y = 0, .w = 100, .h = 39 };
    for ("abcdefg") |letter| try list.append(&.{letter});
    list.selected = 2;
    try list.insert(3, "x");
    try testing.expectEqualStrings("c", list.rows.items[list.selected.?]);
    try list.insert(0, "y");
    try testing.expectEqualStrings("c", list.rows.items[list.selected.?]);
    try testing.expectEqual(0, list.top);
    list.scrollToEnd(r);
    try testing.expectEqual(6, list.top);

    list.remove(r, 0);
    try testing.expectEqualStrings("c", list.rows.items[list.selected.?]);
    try testing.expectEqual(5, list.top);
    list.remove(r, list.selected.?);
    try testing.expectEqual(null, list.selected);
    try testing.expectEqual(4, list.top);
    list.setTop(r, 0);
    list.remove(r, 5);
    try testing.expectEqual(0, list.top);

    // The part of a row counts when the mouse is below
    _ = list.press(r, 50, 5, false);
    list.drag(r, 50, 100);
    list.tick(r);
    try testing.expectEqual(4, list.selected);
    try testing.expectEqual(1, list.top);
    _ = list.release();
    while (list.rows.items.len > 0) list.remove(r, 0);
    try testing.expectEqual(0, list.top);
}
