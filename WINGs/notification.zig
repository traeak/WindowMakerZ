//! Lets parts of a program tell others that something happened.

const std = @import("std");
const common = @import("common.zig");
const gpa = common.gpa;
const oom = common.oom;

const Pointer = ?*anyopaque;
/// The names are never copied: some observers compare the pointers.
const Name = [*:0]const u8;
const Action = fn (observer: Pointer, notification: *Notification) callconv(.c) void;

const Notification = struct {
    name: Name,
    object: Pointer,
    client_data: Pointer,
};

/// Null as the name or the object means any.
const Observer = struct {
    action: *const Action,
    observer: Pointer,
    name: ?Name,
    object: Pointer,
    removed: bool = false,

    /// Those who asked for a name are called first, then those who asked for
    /// an object only, and at last those who want to know everything.
    const Kind = enum { name, object, all };

    fn kind(o: *const Observer) Kind {
        return if (o.name != null) .name else if (o.object != null) .object else .all;
    }

    fn wants(o: *const Observer, notification: *const Notification) bool {
        return switch (o.kind()) {
            .name => sameName(o.name.?, notification.name) and
                (o.object == null or notification.object == null or o.object == notification.object),
            .object => o.object == notification.object,
            .all => true,
        };
    }
};

fn sameName(a: Name, b: Name) bool {
    return a == b or std.mem.orderZ(u8, a, b) == .eq;
}

/// The newest one is the last.
var observers: std.ArrayList(*Observer) = .empty;

/// While a notification is being delivered, observers may go away that are
/// still to be called. They are freed when it is done.
var deliveries: u32 = 0;
var removed: std.ArrayList(*Observer) = .empty;

export fn WMAddNotificationObserver(action: *const Action, observer: Pointer, name: ?Name, object: Pointer) void {
    const new = gpa.create(Observer) catch oom();
    new.* = .{ .action = action, .observer = observer, .name = name, .object = object };
    observers.append(gpa, new) catch oom();
}

export fn WMRemoveNotificationObserver(observer: Pointer) void {
    remove(observer, null);
}

/// Name and object have to be the same as when it was added.
export fn WMRemoveNotificationObserverWithName(observer: Pointer, name: ?Name, object: Pointer) void {
    remove(observer, .{ .name = name, .object = object });
}

fn remove(observer: Pointer, only: ?struct { name: ?Name, object: Pointer }) void {
    var kept: usize = 0;
    for (observers.items) |o| {
        const matches = o.observer == observer and
            if (only) |which| o.name == which.name and o.object == which.object else true;
        if (matches) {
            o.removed = true;
            removed.append(gpa, o) catch oom();
        } else {
            observers.items[kept] = o;
            kept += 1;
        }
    }
    observers.shrinkRetainingCapacity(kept);
    freeRemoved();
}

fn freeRemoved() void {
    if (deliveries > 0) return;
    for (removed.items) |o| gpa.destroy(o);
    removed.clearRetainingCapacity();
}

/// Release it after posting it.
export fn WMCreateNotification(name: Name, object: Pointer, client_data: Pointer) *Notification {
    const notification = gpa.create(Notification) catch oom();
    notification.* = .{ .name = name, .object = object, .client_data = client_data };
    return notification;
}

export fn WMReleaseNotification(notification: *Notification) void {
    gpa.destroy(notification);
}

export fn WMPostNotification(notification: *Notification) void {
    var list: std.ArrayList(*Observer) = .empty;
    defer list.deinit(gpa);
    for (std.enums.values(Observer.Kind)) |kind| {
        var it = std.mem.reverseIterator(observers.items);
        while (it.next()) |o| {
            if (o.kind() == kind and o.wants(notification)) list.append(gpa, o) catch oom();
        }
    }
    deliveries += 1;
    for (list.items) |o| {
        if (!o.removed) o.action(o.observer, notification);
    }
    deliveries -= 1;
    freeRemoved();
}

pub export fn WMPostNotificationName(name: Name, object: Pointer, client_data: Pointer) void {
    var notification: Notification = .{ .name = name, .object = object, .client_data = client_data };
    WMPostNotification(&notification);
}

export fn WMGetNotificationName(notification: *const Notification) Name {
    return notification.name;
}

export fn WMGetNotificationObject(notification: *const Notification) Pointer {
    return notification.object;
}

export fn WMGetNotificationClientData(notification: *const Notification) Pointer {
    return notification.client_data;
}

pub fn removeAll() void {
    removed.appendSlice(gpa, observers.items) catch oom();
    for (observers.items) |o| o.removed = true;
    observers.clearAndFree(gpa);
    freeRemoved();
    if (deliveries == 0) removed.clearAndFree(gpa);
}

const testing = std.testing;

const recorder = struct {
    var log: [32]u8 = undefined;
    var len: usize = 0;

    fn record(observer: Pointer, _: *Notification) callconv(.c) void {
        const letter: *const u8 = @ptrCast(observer.?);
        log[len] = letter.*;
        len += 1;
    }

    fn removeBoth(observer: Pointer, n: *Notification) callconv(.c) void {
        record(observer, n);
        WMRemoveNotificationObserver(observer);
        WMRemoveNotificationObserver(n.client_data);
        WMAddNotificationObserver(&record, observer, "one", null);
    }

    fn expect(expected: []const u8) !void {
        defer len = 0;
        try testing.expectEqualStrings(expected, log[0..len]);
    }
};

test "notifications" {
    defer removeAll();
    var a: u8 = 'a';
    var b: u8 = 'b';
    var c: u8 = 'c';
    var d: u8 = 'd';
    var x: u8 = 0;
    var y: u8 = 0;
    WMAddNotificationObserver(&recorder.record, &a, null, null);
    WMAddNotificationObserver(&recorder.record, &b, "one", &x);
    WMAddNotificationObserver(&recorder.record, &c, "one", null);
    WMAddNotificationObserver(&recorder.record, &d, null, &y);

    WMPostNotificationName("one", null, null);
    try recorder.expect("cba");
    WMPostNotificationName("one", &y, null);
    try recorder.expect("cda");
    WMPostNotificationName("two", &x, null);
    try recorder.expect("a");
    WMRemoveNotificationObserver(&a);
    WMRemoveNotificationObserverWithName(&d, "one", &y);
    WMPostNotificationName("two", &y, null);
    try recorder.expect("d");
}

test "observers that go away" {
    defer removeAll();
    var a: u8 = 'a';
    var b: u8 = 'b';
    var c: u8 = 'c';
    WMAddNotificationObserver(&recorder.record, &a, "one", null);
    WMAddNotificationObserver(&recorder.record, &b, "one", null);
    WMAddNotificationObserver(&recorder.removeBoth, &c, "one", null);
    WMPostNotificationName("one", null, &b);
    try recorder.expect("ca");
    WMPostNotificationName("one", null, null);
    try recorder.expect("ca");
}
