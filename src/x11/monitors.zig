//! Finds out where the monitors are, and turns them on and off if the user wants that.
//! What it means for the windows is in randr.zig.
//!
//! A monitor is connected to an output. It shows something when the output has a
//! CRTC; several outputs can share one, and show the same then.

const std = @import("std");
const common = @import("../common.zig");
const display = @import("display.zig");
const geometry = @import("../geometry.zig");
const global = @import("../global.zig");
const preferences = @import("../preferences.zig");
const screens = @import("../screen.zig");
const c = common.c;
const gpa = common.gpa;

const has_randr = @hasDecl(c, "USE_RANDR");

/// More are not looked at.
pub const max_monitors = 32;

/// What the Xinerama extension says, for servers without a RandR that we can use. NULL
/// if it is not in use. Free it with free().
pub fn wGetHeads(count: *c_int) ?[*]geometry.Rect {
    count.* = 0;
    if (!@hasDecl(c, "USE_XINERAMA")) return null;
    if (c.XineramaIsActive(display.dpy) == 0) return null;
    const heads: [*c]c.XineramaScreenInfo = c.XineramaQueryScreens(display.dpy, count);
    defer if (heads != null) {
        _ = c.XFree(heads);
    };
    const number: usize = @intCast(count.*);
    const result = common.allocate(geometry.Rect, number + 1);
    for (0..number) |i| {
        const head = heads[i];
        result[i] = rect(head.x_org, head.y_org, head.width, head.height);
    }
    return result.ptr;
}

fn rect(x: c_int, y: c_int, w: c_int, h: c_int) geometry.Rect {
    return .{ .pos = .{ .x = x, .y = y }, .size = .{ .width = @intCast(w), .height = @intCast(h) } };
}

const Output = struct {
    id: c.RROutput,
    name: [64]u8 = @splat(0),
    connected: bool = false,
    crtc: c.RRCrtc = c.None,
    /// The size is 0 if it shows nothing.
    x: c_int = 0,
    y: c_int = 0,
    w: c_int = 0,
    h: c_int = 0,
    /// The server does not have it anymore.
    stale: bool = false,

    fn isActive(output: *const Output) bool {
        return output.crtc != c.None and output.w != 0 and output.h != 0;
    }
};

/// Belongs to a screen, as its `randr_state`.
pub const Outputs = struct {
    storage: [max_monitors]Output = undefined,
    count: usize = 0,

    fn of(screen: *const screens.Screen) *Outputs {
        return @ptrCast(@alignCast(screen.randr_state.?));
    }

    fn all(outputs: *Outputs) []Output {
        return outputs.storage[0..outputs.count];
    }

    fn find(outputs: *Outputs, id: c.RROutput) ?*Output {
        for (outputs.all()) |*output| if (output.id == id) return output;
        return null;
    }

    fn read(outputs: *Outputs, resources: *c.XRRScreenResources) void {
        for (outputs.all()) |*output| output.stale = true;
        for (0..@intCast(resources.noutput)) |i| {
            const id = resources.outputs[i];
            const info: *c.XRROutputInfo = c.XRRGetOutputInfo(display.dpy, resources, id) orelse continue;
            defer c.XRRFreeOutputInfo(info);
            const output = outputs.find(id) orelse add: {
                if (outputs.count == outputs.storage.len) continue;
                const new = &outputs.storage[outputs.count];
                outputs.count += 1;
                new.* = .{ .id = id };
                const name = std.mem.span(info.name);
                const length = @min(name.len, new.name.len - 1);
                @memcpy(new.name[0..length], name[0..length]);
                break :add new;
            };
            output.stale = false;
            output.connected = info.connection == c.RR_Connected;
            output.crtc = info.crtc;
            output.w = 0;
            output.h = 0;
            if (info.crtc == c.None) continue;
            const crtc: *c.XRRCrtcInfo = c.XRRGetCrtcInfo(display.dpy, resources, info.crtc) orelse continue;
            defer c.XRRFreeCrtcInfo(crtc);
            output.x = crtc.x;
            output.y = crtc.y;
            output.w = @intCast(crtc.width);
            output.h = @intCast(crtc.height);
        }
    }

    fn removeStale(outputs: *Outputs) void {
        var kept: usize = 0;
        for (outputs.all()) |output| {
            if (output.stale) continue;
            outputs.storage[kept] = output;
            kept += 1;
        }
        outputs.count = kept;
    }

    /// The server does not free the CRTC of a monitor that is unplugged or turned off.
    /// Returns whether anything has changed; there will be new events then.
    fn turnOff(outputs: *Outputs, screen: *const screens.Screen, resources: *c.XRRScreenResources) bool {
        var changed = false;
        for (outputs.all()) |*output| {
            if (output.connected or output.crtc == c.None) continue;
            const result = c.XRRSetCrtcConfig(display.dpy, resources, output.crtc, resources.timestamp, 0, 0, c.None, c.RR_Rotate_0, null, 0);
            if (result != c.RRSetConfigSuccess) {
                common.warning(@src(), "RandR: failed to release CRTC for output %s", .{&output.name});
                continue;
            }
            common.warning(@src(), "RandR: released CRTC for disconnected output %s", .{&output.name});
            output.crtc = c.None;
            output.w = 0;
            output.h = 0;
            changed = true;
        }
        if (changed) outputs.closeGap(screen, resources);
        return changed;
    }

    /// Moves the others to the left edge, and makes the screen as small as they are.
    fn closeGap(outputs: *Outputs, screen: *const screens.Screen, resources: *c.XRRScreenResources) void {
        var left = screen.scr_width;
        var right: c_int = 0;
        var bottom: c_int = 0;
        for (outputs.all()) |*output| {
            if (!output.isActive()) continue;
            left = @min(left, output.x);
            right = @max(right, output.x + output.w);
            bottom = @max(bottom, output.y + output.h);
        }
        if (left > 0 and right > 0) {
            for (outputs.all(), 0..) |*output, i| {
                if (!output.isActive()) continue;
                // Those that show the same have moved already
                const moved_before = for (outputs.all()[0..i]) |*other| {
                    if (other.crtc == output.crtc) break true;
                } else false;
                if (moved_before) continue;
                const crtc: *c.XRRCrtcInfo = c.XRRGetCrtcInfo(display.dpy, resources, output.crtc) orelse continue;
                defer c.XRRFreeCrtcInfo(crtc);
                _ = c.XRRSetCrtcConfig(display.dpy, resources, output.crtc, resources.timestamp, output.x - left, output.y, crtc.mode, crtc.rotation, crtc.outputs, crtc.noutput);
                const moved = output.crtc;
                for (outputs.all()) |*other| {
                    if (other.crtc == moved) other.x -= left;
                }
            }
            right -= left;
        }
        if (right > 0 and bottom > 0 and (right < screen.scr_width or bottom < screen.scr_height)) resize(screen, right, bottom);
    }

    /// Like "xrandr --auto": monitors that are new get the mode that they prefer, to the
    /// right of the others. Returns whether anything has changed.
    fn turnOn(outputs: *Outputs, screen: *const screens.Screen, resources: *c.XRRScreenResources) bool {
        var changed = false;
        for (outputs.all()) |*output| {
            if (!output.connected or output.crtc != c.None) continue;
            const wanted = choose(output, resources) orelse continue;

            var x: c_int = 0;
            var h = @max(wanted.h, screen.scr_height);
            for (outputs.all()) |*other| {
                if (!other.isActive()) continue;
                x = @max(x, other.x + other.w);
                h = @max(h, other.y + other.h);
            }
            const w = x + wanted.w;
            if (w > screen.scr_width or h > screen.scr_height) resize(screen, w, h);

            var ids = [_]c.RROutput{output.id};
            const result = c.XRRSetCrtcConfig(display.dpy, resources, wanted.crtc, resources.timestamp, x, 0, wanted.mode, wanted.rotation, &ids, ids.len);
            if (result == c.RRSetConfigSuccess) {
                common.warning(@src(), "RandR: auto-activated output %s at +%d+0", .{ &output.name, x });
                // The next one goes to the right of it
                output.crtc = wanted.crtc;
                output.x = x;
                output.y = 0;
                output.w = wanted.w;
                output.h = wanted.h;
                changed = true;
            } else {
                common.warning(@src(), "RandR: failed to auto-activate output %s", .{&output.name});
            }
        }
        return changed;
    }
};

const Choice = struct { crtc: c.RRCrtc, rotation: c.Rotation, mode: c.RRMode, w: c_int, h: c_int };

fn choose(output: *const Output, resources: *c.XRRScreenResources) ?Choice {
    const info: *c.XRROutputInfo = c.XRRGetOutputInfo(display.dpy, resources, output.id) orelse return null;
    defer c.XRRFreeOutputInfo(info);
    if (info.ncrtc == 0 or info.nmode == 0) return null;

    const crtc, const rotation = for (0..@intCast(info.ncrtc)) |i| {
        if (rotationIfFree(info.crtcs[i], output.id, resources)) |rotation| break .{ info.crtcs[i], rotation };
    } else {
        common.warning(@src(), "RandR: no free CRTC for output %s", .{&output.name});
        return null;
    };

    // The first one is the best
    const best = info.modes[0];
    for (0..@intCast(resources.nmode)) |i| {
        const mode = &resources.modes[i];
        if (mode.id != best) continue;
        if (mode.width == 0 or mode.height == 0) return null;
        return .{ .crtc = crtc, .rotation = rotation, .mode = best, .w = @intCast(mode.width), .h = @intCast(mode.height) };
    }
    return null;
}

/// The first rotation that the CRTC can do, if nobody uses it and it is one for this
/// output.
fn rotationIfFree(id: c.RRCrtc, output: c.RROutput, resources: *c.XRRScreenResources) ?c.Rotation {
    const crtc: *c.XRRCrtcInfo = c.XRRGetCrtcInfo(display.dpy, resources, id) orelse return null;
    defer c.XRRFreeCrtcInfo(crtc);
    if (crtc.noutput != 0) return null;
    if (std.mem.findScalar(c.RROutput, crtc.possible[0..@intCast(crtc.npossible)], output) == null) return null;
    for ([_]c.Rotation{ c.RR_Rotate_0, c.RR_Rotate_90, c.RR_Rotate_180 }) |rotation| {
        if (crtc.rotations & rotation != 0) return rotation;
    }
    return c.RR_Rotate_270;
}

/// The size of the whole screen. Pixels keep their size in millimetres.
fn resize(screen: *const screens.Screen, w: c_int, h: c_int) void {
    const mm_w = @divTrunc(@as(c_long, c.XDisplayWidthMM(display.dpy, screen.screen)) * w, screen.scr_width);
    const mm_h = @divTrunc(@as(c_long, c.XDisplayHeightMM(display.dpy, screen.screen)) * h, screen.scr_height);
    c.XRRSetScreenSize(display.dpy, screen.root_win, w, h, @intCast(mm_w), @intCast(mm_h));
}

/// From now on wMonitorsChanged() is called when something changes. Returns False if
/// the server cannot do that.
pub fn watch(screen: *screens.Screen) c.Bool {
    if (global.xext.randr.supported == 0) return c.False;
    const outputs = gpa.create(Outputs) catch common.oom();
    outputs.* = .{};
    screen.randr_state = outputs;
    const resources: *c.XRRScreenResources = c.XRRGetScreenResourcesCurrent(display.dpy, screen.root_win) orelse return c.True;
    defer c.XRRFreeScreenResources(resources);
    outputs.read(resources);
    return c.True;
}

pub fn forget(screen: *screens.Screen) void {
    if (screen.randr_state == null) return;
    gpa.destroy(Outputs.of(screen));
    screen.randr_state = null;
}

/// Asks the server again. Returns False if nothing should be done about it yet.
pub fn update(screen: *screens.Screen) c.Bool {
    const outputs = Outputs.of(screen);
    const resources: *c.XRRScreenResources = c.XRRGetScreenResourcesCurrent(display.dpy, screen.root_win) orelse {
        common.warning(@src(), "wRandR_Update: XRRGetScreenResourcesCurrent failed", .{});
        return c.False;
    };
    defer c.XRRFreeScreenResources(resources);
    outputs.read(resources);
    outputs.removeStale();
    if (preferences.hotplug_monitor != 0) {
        const off = outputs.turnOff(screen, resources);
        const on = outputs.turnOn(screen, resources);
        if (off or on) return c.False;
    }
    return c.True;
}

/// Those that show something, but only one of those that show the same. Returns how
/// many there are; `primary` is the number of the one that the user prefers.
pub fn list(screen: *const screens.Screen, places: [*]geometry.Rect, primary: *c_int) c_int {
    var ids: [max_monitors]c.RROutput = undefined;
    var count: usize = 0;
    for (Outputs.of(screen).all()) |*output| {
        if (!output.isActive()) continue;
        const known = for (places[0..count]) |place| {
            if (place.pos.x == output.x and place.pos.y == output.y) break true;
        } else false;
        if (known) continue;
        places[count] = rect(output.x, output.y, output.w, output.h);
        ids[count] = output.id;
        count += 1;
    }
    const preferred = c.XRRGetOutputPrimary(display.dpy, screen.root_win);
    primary.* = 0;
    if (preferred != c.None) {
        if (std.mem.findScalar(c.RROutput, ids[0..count], preferred)) |index| primary.* = @intCast(index);
    }
    return @intCast(count);
}
