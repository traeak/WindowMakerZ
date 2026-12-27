//! A line of text that the user can change.

const std = @import("std");
const builtin = @import("builtin");
const render = @import("render");
const draw = @import("draw.zig");
const Canvas = render.Canvas;
const Font = render.Font;
const Rect = render.Rect;
const colors = draw.colors;
const before = draw.characterBefore;
const after = draw.characterAfter;

const gpa = if (builtin.is_test) std.testing.allocator else std.heap.c_allocator;

pub const Key = struct {
    symbol: Symbol = .other,
    shift: bool = false,
    control: bool = false,
    /// On the key without any modifiers, if it has one.
    letter: ?u8 = null,
    /// What it writes, in UTF-8.
    text: []const u8 = "",
    /// In ms.
    time: u32 = 0,

    pub const Symbol = enum { enter, escape, tab, left, right, up, down, home, end, page_up, page_down, backspace, delete, other };
};

pub const Field = struct {
    font: *Font,
    text: std.ArrayList(u8) = .empty,
    /// Where the next character goes, in bytes.
    cursor: usize = 0,
    /// The selection is between this place and the cursor.
    anchor: usize = 0,
    /// The first character that is visible.
    first: usize = 0,
    editable: bool = true,
    /// Otherwise the edge is only a line.
    beveled: bool = true,
    focused: bool = false,
    /// It blinks.
    cursor_on: bool = true,
    /// How often the user has inserted or removed something.
    changes: u32 = 0,
    /// Whether the last time was only a removal.
    has_removed: bool = false,

    pub fn deinit(field: *Field) void {
        field.text.deinit(gpa);
    }

    pub fn setText(field: *Field, r: Rect, text: []const u8) error{OutOfMemory}!void {
        field.text.clearRetainingCapacity();
        try field.text.appendSlice(gpa, text);
        field.cursor = text.len;
        field.anchor = text.len;
        field.first = 0;
        if (field.focused) field.showCursor(r);
    }

    /// Unless the whole text is visible, with the cursor just outside.
    pub fn showCursor(field: *Field, r: Rect) void {
        if (field.first > 0 or field.font.width(field.text.items) > r.w - field.margin(r) - 2) field.scroll(r);
    }

    /// Nothing is selected then.
    pub fn setCursor(field: *Field, r: Rect, place: usize) void {
        field.cursor = @min(place, field.text.items.len);
        field.anchor = field.cursor;
        field.scroll(r);
    }

    pub fn selected(field: *const Field) []const u8 {
        return field.text.items[@min(field.cursor, field.anchor)..@max(field.cursor, field.anchor)];
    }

    pub fn unselect(field: *Field) void {
        field.anchor = field.cursor;
    }

    /// Only the first line: there is no space for more.
    pub fn insert(field: *Field, r: Rect, text: []const u8) error{OutOfMemory}!void {
        const line = text[0 .. std.mem.findAny(u8, text, "\r\n\x00") orelse text.len];
        if (!std.unicode.utf8ValidateSlice(line)) return;
        if (line.len == 0) return;
        try field.text.insertSlice(gpa, field.cursor, line);
        field.changes +%= 1;
        field.has_removed = false;
        field.setCursor(r, field.cursor + line.len);
    }

    fn remove(field: *Field, r: Rect, from: usize, to: usize) void {
        if (from == to) return;
        field.text.replaceRangeAssumeCapacity(from, to - from, "");
        field.changes +%= 1;
        field.has_removed = true;
        field.setCursor(r, from);
    }

    fn removeSelected(field: *Field, r: Rect) bool {
        if (field.cursor == field.anchor) return false;
        field.remove(r, @min(field.cursor, field.anchor), @max(field.cursor, field.anchor));
        return true;
    }

    /// Whether the key means something here.
    pub fn press(field: *Field, r: Rect, pressed: Key) error{OutOfMemory}!bool {
        const key = emacsKey(pressed);
        const text = field.text.items;
        const target: usize = switch (key.symbol) {
            .left => if (key.control) wordBefore(text, field.cursor) else before(text, field.cursor),
            .right => if (key.control) wordAfter(text, field.cursor) else after(text, field.cursor),
            .home => 0,
            .end => text.len,
            .backspace => {
                if (!field.removeSelected(r)) field.remove(r, before(text, field.cursor), field.cursor);
                return true;
            },
            .delete => {
                if (!field.removeSelected(r)) field.remove(r, field.cursor, after(text, field.cursor));
                return true;
            },
            .other => {
                if (key.control or key.text.len == 0 or std.ascii.isControl(key.text[0])) return false;
                _ = field.removeSelected(r);
                try field.insert(r, key.text);
                return true;
            },
            else => return false,
        };
        const anchor = field.anchor;
        field.setCursor(r, target);
        if (key.shift) field.anchor = anchor;
        return true;
    }

    fn emacsKey(key: Key) Key {
        if (!key.control) return key;
        return .{ .shift = key.shift, .symbol = switch (key.letter orelse return key) {
            'b' => .left,
            'f' => .right,
            'a' => .home,
            'e' => .end,
            'h' => .backspace,
            'd' => .delete,
            else => return key,
        } };
    }

    /// The space around the text.
    fn margin(field: *const Field, r: Rect) i32 {
        return @max(1, @divTrunc(r.h - field.font.height, 2));
    }

    /// Above the text. The middle of one that is too high is visible.
    fn top(field: *const Field, r: Rect) i32 {
        return if (field.font.height > r.h) @divTrunc(r.h - field.font.height, 2) else field.margin(r);
    }

    /// Makes the cursor visible, and as much of the text as possible.
    fn scroll(field: *Field, r: Rect) void {
        const space = r.w - 2 * field.margin(r);
        const text = field.text.items;
        field.first = @min(field.first, field.cursor);
        while (field.first < field.cursor and field.font.width(text[field.first..field.cursor]) >= space) {
            field.first = after(text, field.first);
        }
        while (field.first > 0) {
            const earlier = before(text, field.first);
            if (field.font.width(text[earlier..]) >= space) return;
            field.first = earlier;
        }
    }

    /// The character at this distance from the left.
    fn placeAt(field: *const Field, r: Rect, x: i32) usize {
        const wanted = x - r.x - 2;
        const text = field.text.items;
        if (wanted < 0) return before(text, field.first);
        var place = field.first;
        while (place < text.len) {
            const next = after(text, place);
            if (field.font.width(text[field.first..next]) > wanted) return place;
            place = next;
        }
        return place;
    }

    /// The first click sets the cursor, the second one selects a word, the third
    /// one everything.
    pub fn click(field: *Field, r: Rect, x: i32, clicks: u32) void {
        const text = field.text.items;
        const place = field.placeAt(r, x);
        switch ((clicks - 1) % 3) {
            0 => field.setCursor(r, place),
            1 => {
                const start = if (std.mem.findLastAny(u8, text[0..place], " \t")) |space| space + 1 else 0;
                field.setCursor(r, std.mem.findAnyPos(u8, text, place, " \t") orelse text.len);
                field.anchor = start;
            },
            else => {
                field.setCursor(r, text.len);
                field.anchor = 0;
            },
        }
    }

    /// Selects up to there.
    pub fn drag(field: *Field, r: Rect, x: i32) void {
        const anchor = field.anchor;
        field.setCursor(r, field.placeAt(r, x));
        field.anchor = anchor;
    }

    pub fn paint(field: *const Field, canvas: Canvas, r: Rect) void {
        canvas.fill(r, colors.white);
        const font = field.font;
        const text = field.text.items;
        const x = r.x + field.margin(r) + 1;
        const y = r.y + field.top(r);
        if (field.cursor != field.anchor) {
            const from = @max(field.first, @min(field.cursor, field.anchor));
            const to = @max(field.first, @max(field.cursor, field.anchor));
            const left = font.width(text[field.first..from]);
            canvas.fill(.{ .x = x + left, .y = y, .w = font.width(text[from..to]), .h = font.height }, colors.gray);
        }
        canvas.text(font, x, y, text[field.first..], if (field.editable) colors.black else colors.dark_gray);
        if (field.focused and field.editable and field.cursor_on) {
            const cursor_x = x + font.width(text[field.first..field.cursor]);
            canvas.line(cursor_x, y, cursor_x, r.y + r.h - field.top(r) - 1, colors.black);
        }

        const right = r.x + r.w - 1;
        const bottom = r.y + r.h - 1;
        if (!field.beveled) {
            canvas.line(r.x, r.y, right, r.y, colors.dark_gray);
            canvas.line(r.x, bottom, right, bottom, colors.dark_gray);
            canvas.line(r.x, r.y, r.x, bottom, colors.dark_gray);
            canvas.line(right, r.y, right, bottom, colors.dark_gray);
            return;
        }
        canvas.line(r.x, r.y, right, r.y, colors.dark_gray);
        canvas.line(r.x, r.y + 1, right - 1, r.y + 1, colors.dark_gray);
        canvas.line(r.x, r.y, r.x, bottom - 1, colors.dark_gray);
        canvas.line(r.x + 1, r.y, r.x + 1, bottom - 2, colors.dark_gray);
        canvas.line(r.x, bottom, right, bottom, colors.white);
        canvas.line(r.x + 1, bottom - 1, right - 1, bottom - 1, colors.gray);
        canvas.line(right, r.y, right, bottom, colors.white);
        canvas.line(right - 1, r.y + 1, right - 1, bottom - 2, colors.gray);
    }
};

fn wordBefore(text: []const u8, place: usize) usize {
    var i = place;
    while (i > 0 and text[i - 1] == ' ') i -= 1;
    while (i > 0 and text[i - 1] != ' ') i -= 1;
    return i;
}

fn wordAfter(text: []const u8, place: usize) usize {
    var i = place;
    while (i < text.len and text[i] != ' ') i += 1;
    while (i < text.len and text[i] == ' ') i += 1;
    return i;
}

const testing = std.testing;

test Field {
    const font = try Font.open("sans serif:pixelsize=12");
    defer font.close();
    const r: Rect = .{ .x = 10, .y = 10, .w = 80, .h = 20 };
    var field: Field = .{ .font = font };
    defer field.deinit();

    try field.setText(r, "a\xc3\xa4b");
    try testing.expectEqual(4, field.cursor);
    // By characters, not by bytes
    _ = try field.press(r, .{ .symbol = .left });
    _ = try field.press(r, .{ .symbol = .backspace });
    try testing.expectEqualStrings("ab", field.text.items);
    _ = try field.press(r, .{ .symbol = .left });
    // Nothing is there
    try testing.expect(try field.press(r, .{ .symbol = .backspace }));
    _ = try field.press(r, .{ .symbol = .delete });
    try testing.expectEqualStrings("b", field.text.items);
    _ = try field.press(r, .{ .text = "\xe2\x82\xac" });
    try testing.expectEqualStrings("\xe2\x82\xacb", field.text.items);

    // Other keys are for somebody else
    try testing.expect(!try field.press(r, .{ .symbol = .enter, .text = "\r" }));
    try testing.expect(!try field.press(r, .{ .control = true, .letter = 'x', .text = "\x18" }));

    try field.setText(r, "one two");
    _ = try field.press(r, .{ .control = true, .letter = 'a' });
    try testing.expectEqual(0, field.cursor);
    _ = try field.press(r, .{ .symbol = .right, .control = true, .shift = true });
    try testing.expectEqualStrings("one ", field.selected());
    _ = try field.press(r, .{ .text = "x" });
    try testing.expectEqualStrings("xtwo", field.text.items);
    _ = try field.press(r, .{ .symbol = .home, .shift = true });
    try testing.expectEqualStrings("x", field.selected());
    _ = try field.press(r, .{ .symbol = .end });
    try testing.expectEqualStrings("", field.selected());

    // Neither lines nor something that is no text
    try field.insert(r, " three\nfour");
    try field.insert(r, "\xff");
    try testing.expectEqualStrings("xtwo three", field.text.items);
    field.click(r, 13, 2);
    try testing.expectEqualStrings("xtwo", field.selected());
    field.click(r, 13, 3);
    try testing.expectEqualStrings("xtwo three", field.selected());
    field.click(r, 13, 1);
    try testing.expectEqual(0, field.cursor);
    field.drag(r, 1000);
    try testing.expectEqual(10, field.cursor);

    // The beginning is visible until the field is used, and the cursor then
    try field.setText(r, "a text that is much longer than the field");
    try testing.expectEqual(0, field.first);
    field.focused = true;
    field.showCursor(r);
    try testing.expect(field.first > 0);
    try testing.expect(font.width(field.text.items[field.first..]) < r.w);
    _ = try field.press(r, .{ .symbol = .home });
    try testing.expectEqual(0, field.first);
}
