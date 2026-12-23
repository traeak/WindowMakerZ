//! Rows of text, one of which can be chosen, with a scroller at the left.

const std = @import("std");
const builtin = @import("builtin");
const render = @import("render");
const draw = @import("draw.zig");
const pictures = @import("pictures.zig");
const Key = @import("field.zig").Key;
const Canvas = render.Canvas;
const Font = render.Font;
const Rect = render.Rect;
const colors = draw.colors;

const gpa = if (builtin.is_test) std.testing.allocator else std.heap.c_allocator;

const scroller_w = 20;
const button_size = scroller_w - 4;
/// The space for the two arrows below the knob.
const buttons_h = 2 * (button_size + 1);

/// Draws a row instead of the list, on a background that is there already.
pub const RowPainter = struct {
    context: *anyopaque,
    call: *const fn (context: *anyopaque, canvas: Canvas, place: Rect, text: []const u8) void,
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
    /// Whether it has been held for so long that something was repeated.
    repeating: bool = false,
    /// The start of a row that the user is typing.
    typed: [32]u8 = undefined,
    typed_len: usize = 0,
    typed_at: u32 = 0,

    /// What the mouse has.
    const Held = union(enum) {
        nothing,
        rows,
        /// The mouse is outside, so it scrolls.
        above,
        below,
        up,
        down,
        knob: Grip,

        const Grip = struct { offset: i32, position: i32 };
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
        list.typed_len = 0;
    }

    pub fn append(list: *List, text: []const u8) error{OutOfMemory}!void {
        const own = try gpa.dupe(u8, text);
        errdefer gpa.free(own);
        try list.rows.append(gpa, own);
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

    const Knob = struct { y: i32, h: i32, slot: i32 };

    /// Relative to the start of the slot. None if there is nothing to scroll.
    fn knob(list: *const List, r: Rect) ?Knob {
        const last = list.lastTop(r);
        if (last == 0) return null;
        const slot = r.h - 2 - 4 - buttons_h;
        const n: i64 = @intCast(list.fitting(r));
        const count: i64 = @intCast(list.rows.items.len);
        const h: i32 = @max(button_size, @as(i32, @intCast(@divTrunc(2 * slot * n + count, 2 * count))));
        const y: i32 = switch (list.held) {
            .knob => |held| held.position,
            else => @intCast(@divTrunc(@as(i64, @intCast(list.top)) * (slot - h), @as(i64, @intCast(last)))),
        };
        return .{ .y = y, .h = h, .slot = slot };
    }

    // The mouse

    fn rowAt(list: *const List, r: Rect, y: i32) ?usize {
        if (y < r.y + 2) return null;
        const row = list.top + @as(usize, @intCast(@divTrunc(y - r.y - 2, list.row_h)));
        return if (row < list.rows.items.len) row else null;
    }

    pub fn press(list: *List, r: Rect, x: i32, y: i32) void {
        list.repeating = false;
        if (x > r.x + scroller_w) {
            list.held = .rows;
            if (list.rowAt(r, y)) |row| list.selected = row;
            return;
        }
        const now = list.knob(r) orelse return;
        const place = y - r.y - 3;
        const page = list.fitting(r) -| 1;
        if (place < now.y) {
            list.scroll(r, true, page);
        } else if (place < now.y + now.h) {
            list.held = .{ .knob = .{ .offset = place - now.y, .position = now.y } };
        } else if (place < now.slot) {
            list.scroll(r, false, page);
        } else {
            list.held = if (place < now.slot + button_size + 1) .up else .down;
            list.repeat(r);
        }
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
            .knob => |*held| {
                const now = list.knob(r) orelse return;
                const space = now.slot - now.h;
                held.position = @max(0, @min(space, y - r.y - 3 - held.offset));
                if (space <= 0) return;
                list.top = @intCast(@divTrunc(@as(i64, held.position) * @as(i64, @intCast(list.lastTop(r))), space));
            },
            .up, .down => {
                if (x <= r.x or x > r.x + scroller_w) list.held = .nothing;
            },
        }
    }

    /// Whether a row is chosen now.
    pub fn release(list: *List) bool {
        defer list.held = .nothing;
        return switch (list.held) {
            .rows, .above, .below => list.selected != null,
            else => false,
        };
    }

    /// After how much time `repeat` has to be called, in ms.
    pub fn delay(list: *const List) ?c_int {
        return switch (list.held) {
            .nothing, .rows, .knob => null,
            .above, .below => 100,
            .up, .down => if (list.repeating) 40 else 200,
        };
    }

    pub fn tick(list: *List, r: Rect) void {
        list.repeating = true;
        list.repeat(r);
    }

    fn repeat(list: *List, r: Rect) void {
        switch (list.held) {
            .nothing, .rows, .knob => {},
            .up, .down => list.scroll(r, list.held == .up, 1),
            .above => if (list.top > 0) list.select(r, list.top - 1),
            .below => {
                const next = list.top + list.fitting(r);
                if (next < list.rows.items.len) list.select(r, next);
            },
        }
    }

    // Keys

    /// Whether another row is chosen now.
    pub fn key(list: *List, r: Rect, pressed: Key) bool {
        const n = list.rows.items.len;
        if (n == 0) return false;
        const page = @max(1, list.fitting(r) -| 1);
        const row = switch (pressed.symbol) {
            .up => if (list.selected) |now| now -| 1 else 0,
            .down => if (list.selected) |now| now + 1 else 0,
            .page_up => (list.selected orelse 0) -| page,
            .page_down => (list.selected orelse 0) + page,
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
        if (pressed.control or pressed.text.len != 1 or !std.ascii.isPrint(pressed.text[0])) return null;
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
                painter.call(painter.context, row_canvas, place, row);
            } else {
                row_canvas.text(list.font, x + 4, y, row, colors.black);
            }
            y += list.row_h;
        }
        list.paintScroller(canvas, .{ .x = r.x + 1, .y = r.y + 1, .w = scroller_w, .h = r.h - 2 }, list.knob(r));
        draw.drawRelief(canvas, r, .sunken);
    }

    fn paintScroller(list: *const List, canvas: Canvas, r: Rect, knob_place: ?Knob) void {
        canvas.fill(r, colors.gray);
        draw.drawRelief(canvas, r, .simple);
        const slot: Rect = .{ .x = r.x + 2, .y = r.y + 2, .w = r.w - 4, .h = r.h - 4 };
        const now = knob_place orelse return paintSlot(canvas, r, slot);
        paintSlot(canvas, r, .{ .x = slot.x, .y = slot.y, .w = slot.w, .h = now.slot });
        const place: Rect = .{ .x = slot.x, .y = slot.y + now.y, .w = slot.w, .h = now.h };
        canvas.fill(place, colors.gray);
        const dimple = &pictures.dimple;
        dimple.draw(canvas, r.x + @divTrunc(r.w - dimple.width() - 1, 2), place.y + @divTrunc(now.h - dimple.height() - 1, 2));
        draw.drawRelief(canvas, place, .raised);
        const y = slot.y + now.slot + 1;
        paintButton(canvas, slot.x, y, if (list.held == .up) &pictures.pushed_up else &pictures.up, list.held == .up);
        paintButton(canvas, slot.x, y + button_size + 1, if (list.held == .down) &pictures.pushed_down else &pictures.down, list.held == .down);
    }

    fn paintButton(canvas: Canvas, x: i32, y: i32, picture: *const pictures.Picture, pushed: bool) void {
        const r: Rect = .{ .x = x, .y = y, .w = button_size, .h = button_size };
        if (pushed) canvas.fill(r, colors.white);
        draw.drawRelief(canvas, r, .raised);
        picture.draw(canvas, x + @divTrunc(button_size - picture.width(), 2), y + @divTrunc(button_size - picture.height(), 2));
    }

    /// Every other pixel is dark.
    fn paintSlot(canvas: Canvas, origin: Rect, r: Rect) void {
        var y = r.y;
        while (y < r.y + r.h) : (y += 1) {
            var x = r.x + (r.x - origin.x + y - origin.y + 1 & 1);
            while (x < r.x + r.w) : (x += 2) canvas.fill(.{ .x = x, .y = y, .w = 1, .h = 1 }, colors.dark_gray);
        }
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
    list.press(r, 60, 20);
    try testing.expect(!list.release());
    try testing.expect(!list.key(r, .{ .symbol = .down }));
    list.wheel(r, false, .page);
    try testing.expectEqual(null, list.knob(r));

    for (0..30) |i| {
        var name: [8]u8 = undefined;
        try list.append(std.fmt.bufPrint(&name, "row{d:0>2}", .{29 - i}) catch unreachable);
    }
    list.sort();
    try testing.expectEqualStrings("row00", list.rows.items[0]);

    // A row, also when the mouse moves
    list.press(r, 60, 5 + 2 + 15);
    try testing.expectEqual(1, list.selected);
    list.drag(r, 60, 5 + 2 + 35);
    try testing.expect(list.release());
    try testing.expectEqual(3, list.selected);

    // It scrolls while the mouse is below it, until the end
    list.press(r, 60, 50);
    list.drag(r, 60, 200);
    try testing.expectEqual(100, list.delay());
    for (0..40) |_| list.tick(r);
    try testing.expectEqual(29, list.selected);
    try testing.expectEqual(20, list.top);
    try testing.expect(list.release());
    try testing.expectEqual(null, list.delay());

    // The knob is at the end then, and can be moved to the start
    const knob_place = list.knob(r).?;
    try testing.expectEqual(knob_place.slot, knob_place.y + knob_place.h);
    list.press(r, 10, 5 + 3 + knob_place.y + 1);
    list.drag(r, 10, -100);
    try testing.expectEqual(0, list.top);
    list.drag(r, 10, 1000);
    try testing.expectEqual(20, list.top);
    try testing.expect(!list.release());

    // The arrows
    list.press(r, 10, 5 + 104 - 30);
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
}
