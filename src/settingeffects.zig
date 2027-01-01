//! What happens when a setting gets a value, apart from keeping it.

const std = @import("std");
const common = @import("common.zig");
const cursors = @import("x11/cursors.zig");
const main = @import("main.zig");
const properties = @import("x11/properties.zig");
const setting = @import("setting.zig");
const winmenu = @import("winmenu.zig");
const arrange = @import("arrange.zig");
const backgrounds = @import("backgrounds.zig");
const docks = @import("dock.zig");
const fonts = @import("fonts.zig");
const imagefile = @import("imagefile.zig");
const preferences = @import("preferences.zig");
const keyboard = @import("x11/keyboard.zig");
const screens = @import("screen.zig");
const texture_zig = @import("texture.zig");
const workspaces = @import("workspace.zig");
const cast = common.cast;
const tr = common.tr;
const c = common.c;
const gpa = common.gpa;
const Refresh = setting.Refresh;
const Plist = @import("base").proplist.PropList;
const Screen = screens.Screen;

// The same for all screens

pub fn setNoDock(off: bool) Refresh {
    const flags = &preferences.flags;
    flags.nodock = flags.nodock or off;
    // Drawers need the dock
    flags.nodrawer = flags.nodrawer or flags.nodock;
    return .{};
}

pub fn setNoClip(off: bool) Refresh {
    preferences.flags.noclip = preferences.flags.noclip or off;
    return .{};
}

pub fn setNoDrawers(off: bool) Refresh {
    preferences.flags.nodrawer = preferences.flags.nodrawer or off;
    return .{};
}

pub fn setClipInDock(on: bool) Refresh {
    preferences.flags.clip_merged_in_dock = on;
    return setNoClip(on);
}

pub fn setWrapInDock(on: bool) Refresh {
    preferences.flags.wrap_appicons_in_dock = on;
    return .{};
}

pub fn setDoubleClickTime(time: c_int) Refresh {
    preferences.dblclick_time = if (time <= 0) 1 else time;
    return .{};
}

/// Without the setting, the key may be what the user made of it with other
/// programs. So it only gets its old meaning back when this is turned off.
pub fn setCapsLock(is_control: bool) Refresh {
    const was_control = preferences.caps_lock_is_control;
    preferences.caps_lock_is_control = is_control;
    if (is_control or was_control) keyboard.wMakeCapsLockControl(is_control);
    return .{};
}

/// Above and below a title or an entry, and for the heights of titles. More than a screen has makes no
/// sense, and is hard to calculate with.
pub fn Space(comptime field: []const u8) type {
    return struct {
        pub fn use(space: c_int) Refresh {
            @field(preferences, field) = @max(-1000, @min(space, 1000));
            return .{ .window_font = true, .menu_title_font = true, .menu_font = true };
        }
    };
}

// Places

pub fn refreshTitleColors(_: *Screen) Refresh {
    return .{ .window_title_color = true };
}

pub fn refreshMenus(_: *Screen) Refresh {
    return .{ .menu_texture = true };
}

pub fn updateArea(screen: *Screen) Refresh {
    screens.wScreenUpdateUsableArea(screen);
    return .{};
}

pub fn arrangeIcons(screen: *Screen) Refresh {
    screens.wScreenUpdateUsableArea(screen);
    arrange.wArrangeIcons(screen, true);
    return .{};
}

pub fn showStickyIcons(screen: *Screen) Refresh {
    if (screen.workspaces.items.len > 0) {
        workspaces.wWorkspaceForceChange(screen, workspaces.active(screen));
        arrange.wArrangeIcons(screen, false);
    }
    return .{};
}

/// Before the start there are none.
pub fn updateSets(screen: *Screen) Refresh {
    if (screen.workspaces.items.len > 0) workspaces.updateSets(screen);
    return .{};
}

pub fn moveDock(screen: *Screen) Refresh {
    if (screen.dock) |dock| docks.wDockSwap(dock);
    return .{};
}

// Fonts, colors and textures that the screen keeps

pub fn Font(comptime field: []const u8, comptime refresh: Refresh) type {
    return struct {
        pub fn use(screen: *Screen, font: *fonts.Font) Refresh {
            @field(screen, field) = font;
            return refresh;
        }
    };
}

pub fn Color(comptime field: []const u8, comptime refresh: Refresh) type {
    return struct {
        pub fn use(screen: *Screen, color: c.RColor) Refresh {
            @field(screen, field) = color;
            return refresh;
        }
    };
}

/// The field is an array.
pub fn ColorAt(comptime field: []const u8, comptime index: usize, comptime refresh: Refresh) type {
    return struct {
        pub fn use(screen: *Screen, color: c.RColor) Refresh {
            @field(screen, field)[index] = color;
            return refresh;
        }
    };
}

/// The field is an array.
pub fn TextureAt(comptime field: []const u8, comptime index: usize, comptime refresh: Refresh) type {
    return struct {
        pub fn use(screen: *Screen, texture: *texture_zig.Texture) Refresh {
            const place = &@field(screen, field)[index];
            if (place.*) |old| texture_zig.wTextureDestroy(old);
            place.* = texture;
            return refresh;
        }
    };
}

pub fn setMenuTextColor(screen: *Screen, color: c.RColor) Refresh {
    screen.mtext_color = color;
    showDisabledText(screen);
    return .{ .menu_color = true };
}

pub fn setMenuDisabledColor(screen: *Screen, color: c.RColor) Refresh {
    screen.dtext_color = color;
    showDisabledText(screen);
    return .{ .menu_color = true };
}

/// Disabled entries are half transparent if they have the color of the others.
fn showDisabledText(screen: *Screen) void {
    const normal = screen.mtext_color;
    const disabled = &screen.dtext_color;
    const same = disabled.red == normal.red and disabled.green == normal.green and disabled.blue == normal.blue;
    disabled.alpha = if (same) 127 else 255;
}

pub fn setIconTitleBack(screen: *Screen, color: c.RColor) Refresh {
    screen.icon_title_texture = .of(screen, color);
    return .{ .icon_title_back = true };
}

pub fn setWidgetColor(screen: *Screen, solid: texture_zig.Solid) Refresh {
    screen.widget_texture = solid;
    return .{};
}

pub fn setBorderWidth(screen: *Screen, width: c_int) Refresh {
    screen.frame_border_width = width;
    return border;
}

pub const border: Refresh = .{ .menu_font = true, .window_font = true };

pub fn setMenuTextBack(screen: *Screen, texture: *texture_zig.Texture) Refresh {
    if (screen.menu_item_texture) |old| texture_zig.wTextureDestroy(old);
    screen.menu_item_texture = texture;
    screen.menu_item_auxtexture = .of(screen, texture.color);
    return .{ .menu_texture = true };
}

pub fn setWorkspaceMapBack(_: *Screen, texture: *texture_zig.Texture) Refresh {
    if (preferences.workspace_map_back) |old| texture_zig.wTextureDestroy(old);
    preferences.workspace_map_back = texture;
    return .{ .window_textures = true };
}

/// The texture is only needed for the pictures that are made of it.
pub fn setIconBack(screen: *Screen, texture: *texture_zig.Texture) Refresh {
    defer texture_zig.wTextureDestroy(texture);
    const size = preferences.icon_size;
    const relief: texture_zig.Relief = if (texture.fill == .picture) .flat else .icon;
    const tile = texture_zig.wTextureRenderImage(texture, size, size, relief) orelse {
        common.warning(@src(), tr("could not render texture for icon background"), .{});
        return .{};
    };

    const is_first = screen.icon_tile == null;
    replaceImage(&screen.icon_tile, tile);
    properties.PropSetIconTileHint(screen, tile);
    if (!preferences.flags.noclip or preferences.flags.clip_merged_in_dock) replaceImage(&screen.clip_tile, docks.wClipMakeTile(tile));
    if (!preferences.flags.nodrawer) replaceImage(&screen.drawer_tile, docks.wDrawerMakeTile(screen, tile));
    replaceImage(&screen.def_icon_rimage, null);
    screen.icon_back_texture = .of(screen, texture.color);
    return .{ .icon_tile = !is_first };
}

fn replaceImage(place: *?*c.RImage, image: ?*c.RImage) void {
    if (place.*) |old| c.RReleaseImage(old);
    place.* = image;
}

pub fn Cursor(comptime which: cursors.Shape) type {
    return struct {
        pub fn use(screen: *Screen, cursor: c.Cursor) Refresh {
            cursors.wUseCursor(screen, which, cursor);
            return .{};
        }
    };
}

// Backgrounds, which wmsetbg shows. It keeps running if the workspaces have different ones.

pub fn setWorkspaceBacks(screen: *Screen, list: *Plist) Refresh {
    const textures = list.items().?;
    const was_running = screen.flags.backimage_helper_launched;
    if (was_running) {
        // Those that had one before
        for (@min(textures.len, c.MAX_WORKSPACES) + 1..c.MAX_WORKSPACES + 1) |i| backgrounds.SendHelperMessage(screen, 'U', cast(c_int, i), null);
        if (textures.len == 0) {
            backgrounds.show(screen);
            // It may still have to show another one for all, so it ends later
            return .{ .background_helper_unused = true };
        }
    } else {
        if (textures.len == 0 or !backgrounds.start_bg_helper(screen)) return .{};
        backgrounds.SendHelperMessage(screen, 'P', -1, preferences.pixmap_path);
        backgrounds.tellMonitors(screen);
    }

    for (textures, 1..) |texture, i| {
        const number = cast(c_int, i);
        const items = texture.items() orelse &.{};
        if (items.len > 0) {
            const text = texture.describe(false);
            defer gpa.free(text);
            backgrounds.SendHelperMessage(screen, 'S', number, text.ptr);
        } else backgrounds.SendHelperMessage(screen, 'U', number, null);
    }
    // The one of this workspace may be new
    if (was_running) backgrounds.show(screen);
    _ = std.c.nanosleep(&.{ .sec = 1, .nsec = 0 }, null);
    return .{};
}

pub fn setWorkspaceBack(screen: *Screen, background: setting.Background) Refresh {
    const has_helper = screen.flags.backimage_helper_launched;
    const texture = background.texture orelse {
        if (has_helper) backgrounds.SendHelperMessage(screen, 'U', 0, null);
        return .{};
    };
    const text = texture.describe(false);
    defer gpa.free(text);

    if (has_helper) {
        // For all workspaces that have no other one
        backgrounds.SendHelperMessage(screen, 'S', 0, text.ptr);
        backgrounds.show(screen);
    } else if (std.mem.findAny(u8, text, "'\\") == null) {
        const command = std.fmt.allocPrintSentinel(gpa, "wmsetbg {s}{s} -p '{s}' &", .{
            if (preferences.no_dithering) "-m" else "-d",
            if (preferences.smooth_workspace_back) " -S" else "",
            text,
        }, 0) catch common.oom();
        defer gpa.free(command);
        main.ExecuteShellCommand(screen, command);
    } else common.warning(@src(), tr("Invalid arguments for background \"%s\""), .{text.ptr});
    return .{};
}

// Lists of texts

pub fn SwitchPanelImages(comptime key: [:0]const u8) type {
    return struct {
        /// A picture for the icon in front, and maybe one for the panel with the size of its middle.
        pub fn use(screen: *Screen, list: *Plist) Refresh {
            const items = list.items() orelse &.{};
            switch (items.len) {
                0 => replaceImage(&preferences.switch_tile, null),
                1 => setTile(screen, items[0]),
                4 => {
                    const file, const width, const height = .{
                        items[1].text() orelse return wrong(),
                        items[2].text() orelse return wrong(),
                        items[3].text() orelse return wrong(),
                    };
                    setPanel(screen, file, c.atoi(width), c.atoi(height));
                    setTile(screen, items[0]);
                },
                else => common.warning(@src(), tr("Invalid number of arguments for option \"%s\""), .{key.ptr}),
            }
            return .{};
        }

        fn wrong() Refresh {
            common.warning(@src(), tr("Invalid arguments for option \"%s\""), .{key.ptr});
            return .{};
        }

        fn setTile(screen: *Screen, value: *const Plist) void {
            const file = value.text() orelse {
                _ = wrong();
                return;
            };
            const path = find(file) orelse return;
            defer common.free(path);
            replaceImage(&preferences.switch_tile, load(screen, path));
        }

        fn find(file: [*:0]const u8) ?[*:0]u8 {
            return imagefile.FindImage(preferences.pixmap_path, file) orelse {
                common.warning(@src(), tr("Could not find image \"%s\" for option \"%s\""), .{ file, key.ptr });
                return null;
            };
        }

        fn load(screen: *Screen, path: [*:0]const u8) ?*c.RImage {
            return c.RLoadImage(screen.rcontext, path, 0) orelse {
                common.warning(@src(), tr("Could not load image \"%s\" for option \"%s\""), .{ path, key.ptr });
                return null;
            };
        }

        /// Cuts the picture into nine parts. Only the one in the middle has a size of its own.
        fn setPanel(screen: *Screen, file: [*:0]const u8, width: c_int, height: c_int) void {
            const path = find(file) orelse return;
            defer common.free(path);
            const image = load(screen, path) orelse return;
            defer c.RReleaseImage(image);
            if (width <= 0 or height <= 0 or width >= image.width - 2 or height >= image.height - 2) {
                common.warning(@src(), tr("Invalid split sizes for switch panel back image."), .{});
                return;
            }

            const side = @divTrunc(image.width - width, 2);
            const end = @divTrunc(image.height - height, 2);
            const columns = [_][2]c_int{ .{ 0, side }, .{ side, width }, .{ side + width, side } };
            const rows = [_][2]c_int{ .{ 0, end }, .{ end, height }, .{ end + height, end } };
            var has_all = true;
            for (&preferences.switch_back, 0..) |*part, i| {
                replaceImage(part, cut(image, columns[i % 3], rows[i / 3]));
                if (part.* == null) has_all = false;
            }
            if (!has_all) for (&preferences.switch_back) |*part| replaceImage(part, null);
        }

        fn cut(image: *c.RImage, column: [2]c_int, row: [2]c_int) ?*c.RImage {
            const x, const width = column;
            const y, const height = row;
            const has_alpha = @intFromBool(image.format == c.RRGBAFormat);
            const part: *c.RImage = c.RCreateImage(@intCast(width), @intCast(height), has_alpha) orelse return null;
            c.RCopyArea(part, image, x, y, @intCast(width), @intCast(height), 0, 0);
            return part;
        }
    };
}

/// An array of so many texts. The menu of the windows may show them.
pub fn Texts(
    comptime key: [:0]const u8,
    comptime field: []const u8,
    comptime wrong_count: [:0]const u8,
    comptime special: enum { nothing, must_not_be_empty, none_is_empty },
) type {
    return struct {
        pub fn use(screen: *Screen, list: *Plist) Refresh {
            const places = &@field(preferences, field);
            const items = list.items() orelse &.{};
            if (items.len != places.len) {
                common.warning(@src(), tr(wrong_count), .{key.ptr});
                return .{};
            }
            winmenu.DestroyWindowMenu(screen);
            for (places, items, 0..) |*place, item, i| {
                if (place.* != null) common.free(place.*);
                place.* = null;
                const text = item.text() orelse {
                    common.warning(@src(), tr("Invalid argument for option \"%s\" item %d"), .{ key.ptr, cast(c_int, i) });
                    continue;
                };
                if (special == .must_not_be_empty and text.len == 0) {
                    common.warning(@src(), tr("Invalid argument for option \"%s\" item %d, cannot be empty"), .{ key.ptr, cast(c_int, i) });
                    continue;
                }
                if (special == .none_is_empty and std.ascii.eqlIgnoreCase(text, "NONE")) continue;
                place.* = common.copyText(text);
            }
            return .{};
        }
    };
}
