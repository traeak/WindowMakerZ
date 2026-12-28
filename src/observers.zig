//! Those who want to know when something happens. Every kind of news has a list of its own.

const std = @import("std");

/// The news come with a `News`.
pub fn Observers(comptime News: type) type {
    return struct {
        /// The newest one is the last.
        list: std.ArrayList(Observer) = .empty,
        /// While news are being told, observers are only marked as removed.
        tellings: u32 = 0,

        const Self = @This();

        const Observer = struct {
            who: ?*anyopaque,
            action: *const fn (who: ?*anyopaque, news: News) void,
            removed: bool = false,
        };

        /// Has to be removed before `who` goes away.
        pub fn add(self: *Self, gpa: std.mem.Allocator, who: anytype, comptime action: fn (@TypeOf(who), News) void) !void {
            const Who = @TypeOf(who);
            const untyped = struct {
                fn call(pointer: ?*anyopaque, news: News) void {
                    action(@as(Who, @ptrCast(@alignCast(pointer.?))), news);
                }
            };
            try self.list.append(gpa, .{ .who = who, .action = untyped.call });
        }

        /// For the whole life of the program.
        pub fn addForever(self: *Self, gpa: std.mem.Allocator, comptime action: fn (News) void) !void {
            const untyped = struct {
                fn call(_: ?*anyopaque, news: News) void {
                    action(news);
                }
            };
            try self.list.append(gpa, .{ .who = null, .action = untyped.call });
        }

        /// Also those that are still to be told are not called anymore.
        pub fn remove(self: *Self, who: *anyopaque) void {
            for (self.list.items) |*observer| {
                if (observer.who == who) observer.removed = true;
            }
            self.forgetRemoved();
        }

        fn forgetRemoved(self: *Self) void {
            if (self.tellings > 0) return;
            var kept: usize = 0;
            for (self.list.items) |observer| {
                if (observer.removed) continue;
                self.list.items[kept] = observer;
                kept += 1;
            }
            self.list.shrinkRetainingCapacity(kept);
        }

        /// The newest one hears it first. Those that are added meanwhile do not hear it.
        pub fn tell(self: *Self, news: News) void {
            self.tellings += 1;
            var i = self.list.items.len;
            while (i > 0) {
                i -= 1;
                // The list can move when somebody is added
                const observer = self.list.items[i];
                if (!observer.removed) observer.action(observer.who, news);
            }
            self.tellings -= 1;
            self.forgetRemoved();
        }
    };
}

const testing = std.testing;

const TestList = Observers(?*u8);

const recorder = struct {
    var list: TestList = .{};
    var heard: [32]u8 = undefined;
    var len: usize = 0;

    fn record(letter: *u8, _: ?*u8) void {
        heard[len] = letter.*;
        len += 1;
    }

    fn recordAlways(_: ?*u8) void {
        heard[len] = '.';
        len += 1;
    }

    /// Itself and the one in the news, and comes back as another one.
    fn removeBoth(letter: *u8, other: ?*u8) void {
        record(letter, other);
        list.remove(letter);
        if (other) |known| list.remove(known);
        list.add(testing.allocator, letter, record) catch unreachable;
    }

    fn tellAgain(letter: *u8, other: ?*u8) void {
        record(letter, other);
        list.remove(letter);
        list.tell(other);
    }

    fn expect(expected: []const u8) !void {
        defer len = 0;
        try testing.expectEqualStrings(expected, heard[0..len]);
    }

    fn finish() void {
        list.list.deinit(testing.allocator);
        list = .{};
    }
};

test "the newest one is first" {
    defer recorder.finish();
    const list = &recorder.list;
    var a: u8 = 'a';
    var b: u8 = 'b';
    try list.add(testing.allocator, &a, recorder.record);
    try list.addForever(testing.allocator, recorder.recordAlways);
    try list.add(testing.allocator, &b, recorder.record);
    try list.add(testing.allocator, &a, recorder.record);
    list.tell(null);
    try recorder.expect("ab.a");
    list.remove(&a);
    list.tell(null);
    try recorder.expect("b.");
}

test "observers that go away" {
    defer recorder.finish();
    const list = &recorder.list;
    var a: u8 = 'a';
    var b: u8 = 'b';
    var c: u8 = 'c';
    try list.add(testing.allocator, &a, recorder.record);
    try list.add(testing.allocator, &b, recorder.record);
    try list.add(testing.allocator, &c, recorder.removeBoth);
    list.tell(&b);
    try recorder.expect("ca");
    try testing.expectEqual(2, list.list.items.len);
    list.tell(null);
    try recorder.expect("ca");
}

test "news while there are news" {
    defer recorder.finish();
    const list = &recorder.list;
    var a: u8 = 'a';
    var b: u8 = 'b';
    var c: u8 = 'c';
    try list.add(testing.allocator, &a, recorder.record);
    try list.add(testing.allocator, &b, recorder.tellAgain);
    try list.add(testing.allocator, &c, recorder.record);
    list.tell(&c);
    try recorder.expect("cbcaa");
    try testing.expectEqual(2, list.list.items.len);
}
