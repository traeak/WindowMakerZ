//! The attributes inspector: shows the settings of a window and changes them.

const std = @import("std");
const common = @import("common.zig");
const dialogs = @import("dialogs.zig");
const c = common.c;
const gpa = common.gpa;
const tr = common.tr;
const dialogwindow = @import("dialogwindow.zig");
const DialogWindow = dialogwindow.DialogWindow;
const Scale = dialogwindow.Scale;
const fonts = @import("fonts.zig");
const IconChooser = @import("iconchooser.zig").IconChooser;
const iconfile = @import("iconfile.zig");
const notifications = @import("notifications.zig");
const paint = @import("paint.zig");
const plist = @import("plist.zig");
const stacking = @import("stacking.zig");
const switchmenu = @import("switchmenu.zig");
const proplist = @import("base").proplist;
const PropList = proplist.PropList;
const render = @import("render");
const ui = @import("ui");
const windowhints = @import("windowhints.zig");
const windowstates = @import("windowstates.zig");
const client = @import("client.zig");
const cores = @import("x11/window.zig");
const events = @import("x11/events.zig");
const icon_zig = @import("icon.zig");
const iconpaint = @import("iconpaint.zig");
const imagefile = @import("imagefile.zig");
const input = @import("x11/input.zig");
const shade = @import("shade.zig");
const x11_client = @import("x11/client.zig");
const appicons = @import("appicon.zig");
const attributes_zig = @import("attributes.zig");
const cursors = @import("x11/cursors.zig");
const framepaint = @import("framepaint.zig");
const framewin = @import("framewin.zig");
const global = @import("global.zig");
const objects = @import("x11/objects.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const wdefaults = @import("wdefaults.zig");
const window_zig = @import("window.zig");
const windowframe = @import("windowframe.zig");
const windowlevels = @import("windowlevels.zig");
const windowplace = @import("windowplace.zig");
const workspaces = @import("workspace.zig");

const Attribute = struct {
    /// In the configuration.
    key: [:0]const u8,
    /// Of the attributes of a window.
    field: []const u8,
    caption: [:0]const u8,
    help: [:0]const u8,
};

const window_attributes = [_]Attribute{
    .{ .key = "NoTitlebar", .field = "no_titlebar", .caption = "Disable titlebar", .help =
    \\Remove the titlebar of this window.
    \\To access the window commands menu of a window
    \\without its titlebar, press Control+Esc (or the
    \\equivalent shortcut, if you changed the default
    \\settings).
    },
    .{ .key = "NoResizebar", .field = "no_resizebar", .caption = "Disable resizebar", .help =
    \\Remove the resizebar of this window.
    },
    .{ .key = "NoCloseButton", .field = "no_close_button", .caption = "Disable close button", .help =
    \\Remove the `close window' button of this window.
    },
    .{ .key = "NoMiniaturizeButton", .field = "no_miniaturize_button", .caption = "Disable miniaturize button", .help =
    \\Remove the `miniaturize window' button of the window.
    },
    .{ .key = "NoBorder", .field = "no_border", .caption = "Disable border", .help =
    \\Remove the 1 pixel black border around the window.
    },
    .{ .key = "KeepOnTop", .field = "floating", .caption = "Keep on top (floating)", .help =
    \\Keep the window over other windows, not allowing
    \\them to cover it.
    },
    .{ .key = "KeepOnBottom", .field = "sunken", .caption = "Keep at bottom (sunken)", .help =
    \\Keep the window under all other windows.
    },
    .{ .key = "Omnipresent", .field = "omnipresent", .caption = "Omnipresent", .help =
    \\Make window present in all workspaces.
    },
    .{ .key = "StartMiniaturized", .field = "start_miniaturized", .caption = "Start miniaturized", .help =
    \\Make the window be automatically miniaturized when it's
    \\first shown.
    },
    .{ .key = "StartMaximized", .field = "start_maximized", .caption = "Start maximized", .help =
    \\Make the window be automatically maximized when it's
    \\first shown.
    },
    .{ .key = "FullMaximize", .field = "full_maximize", .caption = "Full screen maximization", .help =
    \\Make the window use the whole screen space when it's
    \\maximized. The titlebar and resizebar will be moved
    \\to outside the screen.
    },
};

const has_language_button = @hasDecl(c, "XKB_BUTTON_HINT");

const advanced_options = [_]Attribute{
    .{ .key = "NoKeyBindings", .field = "no_bind_keys", .caption = "Do not bind keyboard shortcuts", .help =
    \\Do not bind keyboard shortcuts from Window Maker
    \\when this window is focused. This will allow the
    \\window to receive all key combinations regardless
    \\of your shortcut configuration.
    },
    .{ .key = "NoMouseBindings", .field = "no_bind_mouse", .caption = "Do not bind mouse clicks", .help =
    \\Do not bind mouse actions, such as `Alt'+drag
    \\in the window (when Alt is the modifier you have
    \\configured).
    },
    .{ .key = "SkipWindowList", .field = "skip_window_list", .caption = "Do not show in the window list", .help =
    \\Do not list the window in the window list menu.
    },
    .{ .key = "SkipSwitchPanel", .field = "skip_switchpanel", .caption = "Do not show in the switch panel", .help =
    \\Do not include in switch panel while cycling windows.
    },
    .{ .key = "Unfocusable", .field = "no_focusable", .caption = "Do not let it take focus", .help =
    \\Do not let the window take keyboard focus when you
    \\click on it.
    },
    .{ .key = "KeepInsideScreen", .field = "dont_move_off", .caption = "Keep inside screen", .help =
    \\Do not allow the window to move itself completely
    \\outside the screen. For bug compatibility.
    \\
    },
    .{ .key = "NoHideOthers", .field = "no_hide_others", .caption = "Ignore 'Hide Others'", .help =
    \\Do not hide the window when issuing the
    \\`HideOthers' command.
    },
    .{ .key = "DontSaveSession", .field = "dont_save_session", .caption = "Ignore 'Save Session'", .help =
    \\Do not save the associated application in the
    \\session's state, so that it won't be restarted
    \\together with other applications when Window Maker
    \\starts.
    },
    .{ .key = "EmulateAppIcon", .field = "emulate_appicon", .caption = "Emulate application icon", .help =
    \\Make this window act as an application that provides
    \\enough information to Window Maker for a dockable
    \\application icon to be created.
    },
    .{ .key = "FocusAcrossWorkspace", .field = "focus_across_wksp", .caption = "Focus across workspaces", .help =
    \\Allow Window Maker to switch workspace to satisfy
    \\a focus request (annoying).
    },
    .{ .key = "NoMiniaturizable", .field = "no_miniaturizable", .caption = "Do not let it be minimized", .help =
    \\Do not let the window of this application be
    \\minimized.
    \\
    },
    .{ .key = "IgnoreDecorationChanges", .field = "ignore_decoration_changes", .caption = "Ignore decoration changes", .help =
    \\Ignore any request from the application to change
    \\window decorations (like hiding the titlebar).
    \\
    },
} ++ if (has_language_button) [_]Attribute{
    .{ .key = "NoLanguageButton", .field = "no_language_button", .caption = "Disable language button", .help =
    \\Remove the `toggle language' button of the window.
    },
} else [_]Attribute{};

const application_attributes = [_]Attribute{
    .{ .key = "StartHidden", .field = "start_hidden", .caption = "Start hidden", .help =
    \\Automatically hide application when it's started.
    },
    .{ .key = "NoAppIcon", .field = "no_appicon", .caption = "No application icon", .help =
    \\Disable the application icon for the application.
    \\Note that you won't be able to dock it anymore,
    \\and any icons that are already docked will stop
    \\working correctly.
    },
    .{ .key = "SharedAppIcon", .field = "shared_appicon", .caption = "Shared application icon", .help =
    \\Use a single shared application icon for all of
    \\the instances of this application.
    \\
    },
};

const specification_text = "The configuration will apply to all\n" ++
    "windows that have their WM_CLASS\n" ++
    "property set to the above selected\n" ++
    "name, when saved.";

const width = 290;
const height = if (has_language_button) 380 else 360;

const Page = enum(usize) { specification, attributes, advanced, icon, application };

var inspectors: std.ArrayList(*Inspector) = .empty;

pub const Inspector = struct {
    dialog: DialogWindow,
    /// Must not be used after it is closed.
    window: *window_zig.Window,
    closed: bool = false,
    chooser: ?*IconChooser = null,

    pages: *ui.Widget,
    save_button: *ui.Widget,
    apply_button: *ui.Widget,
    /// What to save the settings for. Some windows have no names.
    both: ?*ui.Widget = null,
    instance: ?*ui.Widget = null,
    class: ?*ui.Widget = null,
    everything: *ui.Widget,
    explanation: *ui.Widget,

    window_switches: [window_attributes.len]*ui.Widget,
    advanced_switches: [advanced_options.len]*ui.Widget,
    /// None if the window belongs to no application.
    application_switches: ?[application_attributes.len]*ui.Widget = null,

    view: *ui.Widget,
    browse: *ui.Widget,
    file: *ui.Widget,
    always_user_icon: *ui.Widget,
    workspace: *ui.Widget,

    fn open(window: *window_zig.Window, wanted: ?[2]c_int, page: Page) error{OutOfMemory}!void {
        const screen: *screens.Screen = window.screen_ptr;
        const inspector = try gpa.create(Inspector);
        inspector.* = .{
            .dialog = undefined,
            .window = window,
            .pages = undefined,
            .save_button = undefined,
            .apply_button = undefined,
            .everything = undefined,
            .explanation = undefined,
            .window_switches = undefined,
            .advanced_switches = undefined,
            .view = undefined,
            .browse = undefined,
            .file = undefined,
            .always_user_icon = undefined,
            .workspace = undefined,
        };
        try inspector.fill(screen);
        const dialog = &inspector.dialog;
        dialog.owner = window.client_win;
        dialog.takes_focus = false;
        inspector.pages.choose(@backingInt(page));
        dialog.panel.showPage(@backingInt(page));

        const w: c_int = dialog.panel.image.width;
        const h: c_int = dialog.panel.image.height;
        const place = wanted orelse next: {
            const frame = window.frame.?;
            const x = window.frame_x + @divTrunc(@as(c_int, @intCast(frame.core.width)), 2);
            const y = window.frame_y + @as(c_int, @intCast(frame.top_width)) * 2;
            break :next .{
                if (x + w > screen.scr_width) screen.scr_width - w else x,
                if (y + h > screen.scr_height) screen.scr_height - h - 30 else y,
            };
        };
        try inspectors.append(gpa, inspector);
        window.flags.inspector_open = true;
        window.inspector = inspector;

        // The window can go away while there is a message about the icon
        dialog.hold();
        defer dialog.letGo();
        dialog.showAt("Inspector", place[0], place[1]);
        dialog.setClose(inspector, close);
        inspector.chooseName(inspector.everything);
        _ = try inspector.showSavedIcon(window.wm_instance, window.wm_class);
        dialog.update();
    }

    fn of(window: *window_zig.Window) ?*Inspector {
        return window.inspector;
    }

    fn close(inspector: *Inspector) void {
        if (inspector.closed) return;
        inspector.closed = true;
        _ = inspectors.swapRemove(std.mem.findScalar(*Inspector, inspectors.items, inspector).?);
        inspector.window.flags.inspector_open = false;
        inspector.window.inspector = null;
        if (inspector.chooser) |chooser| chooser.cancel();
        inspector.chooser = null;
        inspector.dialog.close(inspector, destroy);
    }

    fn destroy(inspector: *Inspector) void {
        inspector.dialog.deinit();
        gpa.destroy(inspector);
    }

    // The widgets

    fn fill(inspector: *Inspector, screen: *screens.Screen) error{OutOfMemory}!void {
        const window = inspector.window;
        const scale: Scale = .current();
        const w = scale.x(width);
        const h = scale.y(height);
        inspector.dialog.init(screen, w, h);
        const panel = &inspector.dialog.panel;
        const font = fonts.system(.normal, 0);
        const has_name = window.wm_class != null or window.wm_instance != null;
        const application = objects.wApplicationOf(window.main_window);

        const button_w = @divTrunc(w - 2 * scale.x(15) - 2 * scale.x(10), 3);
        var place: render.Rect = .{ .x = scale.x(15), .y = h - scale.y(40), .w = button_w, .h = scale.y(28) };
        _ = try panel.addButton(place, .{ .text = paint.textOf(tr("Reload")), .font = font }, .init(inspector, reload));
        place.x += button_w + scale.x(10);
        inspector.apply_button = try panel.addButton(place, .{ .text = paint.textOf(tr("Apply")), .font = font }, .init(inspector, clickApply));
        place.x += button_w + scale.x(10);
        inspector.save_button = try panel.addButton(place, .{ .text = paint.textOf(tr("Save")), .font = font }, .init(inspector, clickSave));
        if (preferences.flags.noupdates or !has_name) inspector.save_button.setEnabled(false);

        var items = [_]ui.PopUp.Item{
            .{ .text = paint.textOf(tr("Window Specification")), .enabled = has_name },
            .{ .text = paint.textOf(tr("Window Attributes")) },
            .{ .text = paint.textOf(tr("Advanced Options")) },
            .{ .text = paint.textOf(tr("Icon and Initial Workspace")) },
            .{ .text = paint.textOf(tr("Application Specific")), .enabled = application != null },
        };
        inspector.pages = try panel.addPopUp(
            .{ .x = scale.x(25), .y = scale.y(15), .w = w - scale.x(50), .h = scale.y(20) },
            .{ .font = font, .items = &items },
            .init(inspector, changePage),
        );

        try inspector.fillSpecification(scale);
        inspector.window_switches = try inspector.addSwitches(.attributes, scale, tr("Attributes"), 45, 250, 20, &window_attributes, window);
        inspector.advanced_switches = try inspector.addSwitches(
            .advanced,
            scale,
            tr("Advanced"),
            45,
            if (has_language_button) 285 else 265,
            16,
            &advanced_options,
            window,
        );
        try inspector.fillIcon(screen, scale);

        // A transient window has no such button
        const is_transient = window.transient_for != c.None and window.transient_for != screen.root_win;
        if (is_transient) inspector.window_switches[comptime indexOf(&window_attributes, "no_miniaturize_button")].setEnabled(false);
        const emulate = inspector.advanced_switches[comptime indexOf(&advanced_options, "emulate_appicon")];
        if (application != null) {
            const switches = try inspector.addSwitches(
                .application,
                scale,
                tr("Application Attributes"),
                50,
                240,
                20,
                &application_attributes,
                application.?.main_window_desc,
            );
            inspector.application_switches = switches;
            const emulates = common.hasAttribute(window, "emulate_appicon");
            if (emulates) switches[comptime indexOf(&application_attributes, "no_appicon")].setEnabled(false);
            emulate.setEnabled(emulates);
        } else {
            emulate.setEnabled(!is_transient and window.wm_class != null and window.wm_instance != null);
        }
        panel.adding_to = null;
    }

    fn indexOf(attributes: []const Attribute, field: []const u8) usize {
        for (attributes, 0..) |attribute, i| if (std.mem.eql(u8, attribute.field, field)) return i;
        unreachable;
    }

    fn fillSpecification(inspector: *Inspector, scale: Scale) error{OutOfMemory}!void {
        const window = inspector.window;
        const panel = &inspector.dialog.panel;
        const font = fonts.system(.normal, 0);
        const x = scale.x(15);
        const y = scale.y(65);
        const w = scale.x(width) - 2 * x;
        const h = scale.y(145);
        panel.adding_to = ui.onPage(@backingInt(Page.specification));
        _ = try panel.addFrame(.{ .x = x, .y = y, .w = w, .h = h }, paint.textOf(tr("Window Specification")), font);

        var place: render.Rect = .{ .x = x + scale.x(10), .y = y + scale.y(18), .w = w - scale.x(20), .h = scale.y(20) };
        const instance = paint.textOf(window.wm_instance);
        const class = paint.textOf(window.wm_class);
        var button: ui.Button = .{ .kind = .radio, .text = "", .font = font, .selected = true };
        if (window.wm_instance != null and window.wm_class != null) {
            const both = try std.fmt.allocPrint(gpa, "{s}.{s}", .{ instance, class });
            defer gpa.free(both);
            button.text = both;
            inspector.both = try panel.addButton(place, button, .init(inspector, clickName));
            button.selected = false;
        }
        place.y = y + scale.y(38);
        if (window.wm_instance != null) {
            button.text = instance;
            inspector.instance = try panel.addButton(place, button, .init(inspector, clickName));
            button.selected = false;
        }
        place.y = y + scale.y(58);
        if (window.wm_class != null) {
            button.text = class;
            inspector.class = try panel.addButton(place, button, .init(inspector, clickName));
            button.selected = false;
        }
        place.y = y + scale.y(78);
        button.text = paint.textOf(tr("Defaults for all windows"));
        inspector.everything = try panel.addButton(place, button, .init(inspector, clickName));

        _ = try panel.addButton(
            .{ .x = x + scale.x(20), .y = y + h - scale.y(34), .w = w - scale.x(40), .h = scale.y(24) },
            .{ .text = paint.textOf(tr("Select window")), .font = font },
            .init(inspector, selectWindow),
        );
        inspector.explanation = try panel.addLabel(
            .{ .x = x, .y = scale.y(210), .w = w, .h = scale.y(100) },
            .{ .text = paint.textOf(tr(specification_text)), .font = font, .wrap = true },
        );
    }

    /// One below the other in a frame.
    fn addSwitches(
        inspector: *Inspector,
        page: Page,
        scale: Scale,
        title: [*:0]const u8,
        y: i32,
        h: i32,
        first: i32,
        comptime attributes: []const Attribute,
        window: *const window_zig.Window,
    ) error{OutOfMemory}![attributes.len]*ui.Widget {
        const panel = &inspector.dialog.panel;
        const font = fonts.system(.normal, 0);
        const x = scale.x(15);
        const w = scale.x(width) - 2 * x;
        panel.adding_to = ui.onPage(@backingInt(page));
        _ = try panel.addFrame(.{ .x = x, .y = scale.y(y), .w = w, .h = scale.y(h) }, paint.textOf(title), font);
        var switches: [attributes.len]*ui.Widget = undefined;
        inline for (attributes, &switches, 0..) |attribute, *widget, i| {
            const row: i32 = @intCast(i);
            widget.* = try panel.addButton(
                .{ .x = x + scale.x(10), .y = scale.y(y + first + 20 * row), .w = w - scale.x(15), .h = scale.y(20) },
                .{
                    .kind = .@"switch",
                    .text = paint.textOf(tr(attribute.caption)),
                    .font = font,
                    .selected = common.hasAttribute(window, attribute.field),
                },
                null,
            );
            widget.*.hint = paint.textOf(tr(attribute.help));
        }
        return switches;
    }

    fn fillIcon(inspector: *Inspector, screen: *screens.Screen, scale: Scale) error{OutOfMemory}!void {
        const window = inspector.window;
        const panel = &inspector.dialog.panel;
        const font = fonts.system(.normal, 0);
        const x = scale.x(15);
        const y = scale.y(50);
        const w = scale.x(width) - 2 * x;
        panel.adding_to = ui.onPage(@backingInt(Page.icon));
        _ = try panel.addFrame(.{ .x = x, .y = y, .w = w, .h = scale.y(170) }, paint.textOf(tr("Miniwindow Image")), font);
        inspector.view = try panel.addLabel(
            .{ .x = x + w - scale.x(22) - 64, .y = y + scale.y(20), .w = 64, .h = 64 },
            .{ .font = font, .relief = .groove },
        );
        inspector.browse = try panel.addButton(
            .{ .x = x + scale.x(22), .y = y + scale.y(32), .w = scale.x(120), .h = scale.y(26) },
            .{ .text = paint.textOf(tr("Browse...")), .font = font },
            .init(inspector, chooseIcon),
        );
        const inner_x = x + scale.x(20);
        const inner_w = w - 2 * scale.x(20);
        _ = try panel.addLabel(
            .{ .x = inner_x, .y = y + scale.y(85), .w = inner_w, .h = scale.y(14) },
            .{ .text = paint.textOf(tr("Icon filename:")), .font = font },
        );
        inspector.file = try panel.addField(
            .{ .x = inner_x, .y = y + scale.y(105), .w = inner_w, .h = scale.y(20) },
            font,
            paint.textOf(wdefaults.wDefaultGetIconFile(window.wm_instance, window.wm_class, false)),
            true,
        );
        inspector.file.key_filter = .{ .context = @ptrCast(inspector), .call = useKey };
        inspector.always_user_icon = try panel.addButton(
            .{ .x = inner_x, .y = y + scale.y(130), .w = w - scale.x(30), .h = scale.y(30) },
            .{
                .kind = .@"switch",
                .text = paint.textOf(tr("Ignore client supplied icon")),
                .font = font,
                .selected = common.hasAttribute(window, "always_user_icon"),
            },
            null,
        );

        const frame = try panel.addFrame(
            .{ .x = x, .y = scale.y(225), .w = w, .h = scale.y(70) },
            paint.textOf(tr("Initial Workspace")),
            font,
        );
        frame.hint = paint.textOf(tr("The workspace to place the window when it's first shown."));
        const count: usize = @intCast(screen.workspaceCount());
        const items = try gpa.alloc(ui.PopUp.Item, count + 1);
        defer gpa.free(items);
        items[0] = .{ .text = paint.textOf(tr("Nowhere in particular")) };
        const labels = try gpa.alloc([workspaces.longest_label]u8, count);
        defer gpa.free(labels);
        for (items[1..], labels, 0..) |*item, *label, i| item.* = .{ .text = workspaces.label(screen, i, label) };
        inspector.workspace = try panel.addPopUp(
            .{ .x = inner_x, .y = scale.y(225 + 30), .w = inner_w, .h = scale.y(20) },
            .{ .font = font, .items = items, .selected = savedWorkspace(screen, window.wm_instance, window.wm_class) },
            null,
        );
    }

    /// As the index of the item for it.
    fn savedWorkspace(screen: *screens.Screen, instance: ?[*:0]const u8, class: ?[*:0]const u8) usize {
        const number = wdefaults.wDefaultGetStartWorkspace(screen, instance, class);
        return if (number >= 0 and number < screen.workspaceCount()) @intCast(number + 1) else 0;
    }

    fn changePage(inspector: *Inspector, pages: *ui.Widget) void {
        inspector.dialog.panel.showPage(pages.choice());
    }

    // The names

    fn clickName(inspector: *Inspector, _: *ui.Widget) void {
        inspector.chooseName(inspector.everything);
    }

    fn chooseName(inspector: *Inspector, everything: *ui.Widget) void {
        const window = inspector.window;
        const has_name = window.wm_class != null or window.wm_instance != null;
        // This window is not all windows
        inspector.apply_button.setEnabled(!(everything.isSelected() and has_name));

        var title: [256]u8 = undefined;
        _ = c.snprintf(
            &title,
            title.len,
            tr("Inspecting  %s.%s"),
            window.wm_instance orelse "?",
            window.wm_class orelse "?",
        );
        _ = framewin.wFrameWindowChangeTitle(inspector.dialog.managed.?.frame.?, @ptrCast(&title));
    }

    fn isChosen(name: ?*ui.Widget) bool {
        return if (name) |widget| widget.isSelected() else false;
    }

    /// Lets the user click on another window to inspect.
    fn selectWindow(inspector: *Inspector, _: *ui.Widget) void {
        const window = inspector.window;
        const root = window.screen_ptr.root_win;
        if (!input.wGrabPointer(root, true, c.ButtonPressMask, cursors.shapes.select)) {
            common.warning(@src(), "could not grab mouse pointer", .{});
            return;
        }
        inspector.explanation.setLabel(paint.textOf(tr("Click in the window you wish to inspect.")));
        inspector.dialog.update();
        var event: events.Event = undefined;
        events.wWaitForEvent(c.ButtonPressMask, &event);
        input.wUngrabPointer();
        // It can have gone away in the meantime
        if (inspector.closed) return;

        const chosen: ?*window_zig.Window = window_zig.wWindowFor(event.subwindow);
        if (chosen) |other| if (!other.flags.internal_window and other != window and !other.flags.inspector_open) {
            const managed = inspector.dialog.managed.?;
            open(other, .{ managed.frame_x, managed.frame_y }, .specification) catch common.oom();
            return inspector.close();
        };
        inspector.explanation.setLabel(paint.textOf(tr(specification_text)));
    }

    // The icon

    fn useKey(context: *anyopaque, _: *ui.Widget, key: ui.Key) bool {
        const inspector: *Inspector = @ptrCast(@alignCast(context));
        if (key.symbol != .enter) return false;
        _ = inspector.showIcon() catch common.oom();
        return true;
    }

    fn chooseIcon(inspector: *Inspector, _: *ui.Widget) void {
        if (inspector.chooser != null) return;
        inspector.browse.setEnabled(false);
        const window = inspector.window;
        inspector.chooser = .open(
            window.screen_ptr,
            window.wm_instance,
            window.wm_class,
            .{ .context = @ptrCast(inspector), .call = takeIcon },
        );
    }

    fn takeIcon(context: *anyopaque, file: ?[:0]const u8) void {
        const inspector: *Inspector = @ptrCast(@alignCast(context));
        const dialog = &inspector.dialog;
        dialog.hold();
        defer dialog.letGo();
        inspector.chooser = null;
        inspector.browse.setEnabled(true);
        if (file) |name| {
            inspector.file.setText(name) catch common.oom();
            _ = inspector.showIcon() catch common.oom();
        }
        dialog.update();
    }

    /// The one in the configuration.
    fn showSavedIcon(inspector: *Inspector, instance: ?[*:0]const u8, class: ?[*:0]const u8) error{OutOfMemory}!bool {
        try inspector.file.setText(paint.textOf(wdefaults.wDefaultGetIconFile(instance, class, false)));
        return inspector.showIcon();
    }

    /// The one of the file in the field. Returns whether that is possible, after
    /// telling the user if it is not. The inspector may be closed then.
    fn showIcon(inspector: *Inspector) error{OutOfMemory}!bool {
        const name = try inspector.fileName() orelse {
            inspector.view.setImage(null);
            return true;
        };
        defer gpa.free(name);
        const path = imagefile.FindImage(preferences.icon_path, name) orelse {
            inspector.tell(tr("Error"), tr("Could not find icon \"%s\" specified for this window"), .{name.ptr});
            return false;
        };
        defer common.free(path);
        const image = iconfile.load(inspector.dialog.context, path, ui.colors.gray, 64, 64) orelse {
            inspector.tell(tr("Error"), tr("Could not open specified icon \"%s\":%s"), .{ name.ptr, c.RMessageForError(c.RErrorCode) });
            return false;
        };
        inspector.view.setImage(image);
        return true;
    }

    fn fileName(inspector: *Inspector) error{OutOfMemory}!?[:0]u8 {
        const text = inspector.file.text();
        return if (text.len == 0) null else try gpa.dupeSentinel(u8, text, 0);
    }

    fn tell(inspector: *Inspector, title: [*:0]const u8, format: [*:0]const u8, args: anytype) void {
        var buffer: [1024]u8 = undefined;
        _ = @call(.auto, c.snprintf, .{ &buffer, buffer.len, format } ++ args);
        inspector.dialog.update();
        _ = dialogs.wMessageDialog(inspector.window.screen_ptr, title, @ptrCast(&buffer), tr("OK"), null, null);
    }

    // The settings

    fn clickApply(inspector: *Inspector, _: *ui.Widget) void {
        _ = inspector.apply() catch common.oom();
    }

    fn clickSave(inspector: *Inspector, _: *ui.Widget) void {
        inspector.save() catch common.oom();
    }

    fn set(window: *window_zig.Window, comptime field: []const u8, value: bool) void {
        @field(window.user_flags, field) = value;
        @field(window.defined_user_flags, field) = true;
    }

    /// Returns whether the settings can be saved as well.
    fn apply(inspector: *Inspector) error{OutOfMemory}!bool {
        const has_icon = try inspector.showIcon();
        if (inspector.closed) return false;

        const window = inspector.window;
        const had_no_list = common.hasAttribute(window, "skip_window_list");
        const was_omnipresent = common.hasAttribute(window, "omnipresent");
        const had_no_keys = common.hasAttribute(window, "no_bind_keys");
        const had_no_mouse = common.hasAttribute(window, "no_bind_mouse");

        inline for (window_attributes, inspector.window_switches) |attribute, widget| set(window, attribute.field, widget.isSelected());
        inline for (advanced_options, inspector.advanced_switches) |attribute, widget| set(window, attribute.field, widget.isSelected());
        set(window, "always_user_icon", inspector.always_user_icon.isSelected());

        const no_titlebar = common.hasAttribute(window, "no_titlebar");
        if (no_titlebar and window.flags.shaded) shade.wUnshadeWindow(window);
        set(window, "no_shadeable", no_titlebar);

        const frame = window.frame.?;
        stacking.ChangeStackingLevel(frame.core, if (common.hasAttribute(window, "floating"))
            windowlevels.floating
        else if (common.hasAttribute(window, "sunken"))
            windowlevels.sunken
        else
            windowlevels.normal);

        window.flags.omnipresent = false;
        const has_no_list = common.hasAttribute(window, "skip_window_list");
        if (has_no_list != had_no_list) {
            switchmenu.UpdateSwitchMenu(window.screen_ptr, window, if (has_no_list) switchmenu.news.removed else switchmenu.news.added);
        } else if (common.hasAttribute(window, "omnipresent") != was_omnipresent) {
            notifications.changed_state.tell(.{ .window = window, .is_omnipresent = true });
        }

        const has_no_keys = common.hasAttribute(window, "no_bind_keys");
        if (has_no_keys != had_no_keys) {
            if (has_no_keys)
                input.wUngrabKeys(frame.core.window)
            else
                window_zig.wWindowSetKeyGrabs(window);
        }
        if (common.hasAttribute(window, "no_bind_mouse") != had_no_mouse) window_zig.wWindowResetMouseGrabs(window);

        windowframe.wWindowConfigureBorders(window);
        framepaint.wFrameWindowPaint(frame);
        windowstates.tellActions(window);
        // Not emulate_appicon, that would probably cause problems
        const still_open = try inspector.applyToApplication();
        if (still_open) windowhints.wNETFrameExtents(window);
        return still_open and has_icon;
    }

    /// Returns false if the inspector was closed.
    fn applyToApplication(inspector: *Inspector) error{OutOfMemory}!bool {
        const window = inspector.window;
        const switches = inspector.application_switches orelse return true;
        var application = objects.wApplicationOf(window.main_window);
        if (application == null) return true;
        const leader = application.?.main_window_desc;
        inline for (application_attributes, switches) |attribute, widget| set(leader, attribute.field, widget.isSelected());
        if (common.hasAttribute(leader, "no_appicon")) appicons.unpaint_app_icon(application) else appicons.paint_app_icon(application);

        const file = try inspector.fileName();
        defer if (file) |name| gpa.free(name);
        if (common.hasAttribute(window, "always_user_icon") and file == null) {
            inspector.tell(
                tr("Warning"),
                "%s",
                .{tr("Ignore client supplied icon is set, but icon filename textbox is empty. Using client supplied icon")},
            );
            if (inspector.closed) return false;
            set(window, "always_user_icon", false);
            inspector.always_user_icon.setSelected(false);
            application = objects.wApplicationOf(window.main_window);
            if (application == null) return true;
        }
        const use_file = common.hasAttribute(window, "always_user_icon");
        const app_icon = application.?.app_icon;
        for ([_]?*icon_zig.Icon{ if (app_icon) |its_icon| its_icon.icon else null, window.icon }) |maybe| {
            const icon = maybe orelse continue;
            if (use_file) {
                _ = icon_zig.wIconChangeImageFile(icon, file.?);
            } else if (icon_zig.get_rimage_icon_from_wm_hints(icon)) |image| {
                icon_zig.set_icon_image_from_image(icon, image);
                iconpaint.wIconPaint(icon);
            } else {
                icon_zig.wIconUpdate(icon);
            }
        }
        return true;
    }

    /// Reads the configuration again.
    fn reload(inspector: *Inspector, _: *ui.Widget) void {
        inspector.readAgain() catch common.oom();
    }

    fn readAgain(inspector: *Inspector) error{OutOfMemory}!void {
        const window = inspector.window;
        const both = isChosen(inspector.both);
        const instance = if (both or isChosen(inspector.instance)) window.wm_instance else null;
        const class = if (both or isChosen(inspector.class)) window.wm_class else null;

        window.defined_user_flags = .{};
        window.user_flags = .{};
        window.client_flags = .{};
        var level: c_int = 0;
        var workspace: c_int = 0;
        attributes_zig.wWindowSetupInitialAttributes(window, &level, &workspace);

        inline for (window_attributes, inspector.window_switches) |attribute, widget| widget.setSelected(common.hasAttribute(window, attribute.field));
        inline for (advanced_options, inspector.advanced_switches) |attribute, widget| widget.setSelected(common.hasAttribute(window, attribute.field));
        const application = objects.wApplicationOf(window.main_window);
        if (inspector.application_switches) |switches| if (application != null) {
            const leader = application.?.main_window_desc;
            inline for (application_attributes, switches) |attribute, widget| widget.setSelected(common.hasAttribute(leader, attribute.field));
        };
        inspector.always_user_icon.setSelected(common.hasAttribute(window, "always_user_icon"));
        inspector.workspace.choose(savedWorkspace(window.screen_ptr, instance, class));
        try inspector.file.setText(paint.textOf(wdefaults.wDefaultGetIconFile(instance, class, false)));

        // The window has to be what its flags say
        _ = try inspector.apply();
    }

    // The configuration

    const Entry = struct {
        /// The whole configuration.
        all: *const PropList,
        /// They are for all windows.
        is_default: bool,

        /// Whether the value was put there, because it differs from the one for
        /// all windows.
        fn put(entry: Entry, settings: *PropList, key: [:0]const u8, value: []const u8, is_boolean: bool) bool {
            const new: *PropList = .createString(value);
            defer new.release();
            const default: ?*PropList = if (entry.is_default) null else entry.valueForAll(key);
            const same = if (is_boolean)
                plist.isTrue(new) == plist.isTrue(default)
            else if (default) |old|
                new.eql(old)
            else
                value.len == 0;
            if (!same) settings.set(key, new);
            return !same;
        }

        fn valueForAll(entry: Entry, key: [:0]const u8) ?*PropList {
            return (entry.all.get("*") orelse return null).get(key);
        }
    };

    fn yes(widget: *const ui.Widget) []const u8 {
        return if (widget.isSelected()) "Yes" else "No";
    }

    fn save(inspector: *Inspector) error{OutOfMemory}!void {
        if (!try inspector.apply()) return;
        const window = inspector.window;
        const screen = window.screen_ptr;
        const is_default = inspector.everything.isSelected();
        const name = if (is_default)
            try gpa.dupeSentinel(u8, "*", 0)
        else if (isChosen(inspector.both))
            try nameOf(window)
        else
            try gpa.dupeSentinel(u8, paint.textOf(if (isChosen(inspector.instance)) window.wm_instance else window.wm_class), 0);
        defer gpa.free(name);

        const domain = global.domain.window_attr.?;
        const all = domain.dictionary.?;

        proplist.case_sensitive = true;
        defer proplist.case_sensitive = false;
        const own: *PropList = .create(.{ .dictionary = .empty });
        defer own.release();
        // They belong to the main window of the application
        const shared: *PropList = .create(.{ .dictionary = .empty });
        defer shared.release();
        const entry: Entry = .{ .all = all, .is_default = is_default };
        var has_own = entry.put(own, "AlwaysUserIcon", yes(inspector.always_user_icon), false);
        var has_shared = false;

        if (try inspector.fileName()) |file| {
            defer gpa.free(file);
            if (entry.put(own, "Icon", file, false)) has_own = true;
            if (entry.put(shared, "Icon", file, false)) has_shared = true;
        }
        const workspace = inspector.workspace.choice();
        if (workspace > 0 and workspace <= screen.workspaceCount()) {
            // Only the number is clear if a workspace of another monitor has the same name
            const its_name = workspaces.all(screen)[workspace - 1].name;
            var buffer: [16]u8 = undefined;
            const is_clear = workspaces.wGetWorkspaceNumber(screen, its_name) == @as(c_int, @intCast(workspace - 1));
            const text = if (is_clear) paint.textOf(its_name) else std.fmt.bufPrint(&buffer, "{d}", .{workspace}) catch unreachable;
            if (entry.put(own, "StartWorkspace", text, false)) has_own = true;
        }
        inline for (window_attributes, inspector.window_switches) |attribute, widget| {
            if (entry.put(own, attribute.key, yes(widget), true)) has_own = true;
        }
        inline for (advanced_options, inspector.advanced_switches) |attribute, widget| {
            if (entry.put(own, attribute.key, yes(widget), true)) has_own = true;
        }
        const application = objects.wApplicationOf(window.main_window);
        if (inspector.application_switches) |switches| if (application != null) {
            inline for (application_attributes, switches) |attribute, widget| {
                if (entry.put(shared, attribute.key, yes(widget), true)) has_shared = true;
            }
        };

        const leader: ?[:0]u8 = if (window.fake_group) |group|
            try gpa.dupeSentinel(u8, paint.textOf(group.identifier), 0)
        else if (window.main_window != window.client_win and application != null)
            try nameOf(application.?.main_window_desc)
        else
            null;
        defer if (leader) |string| gpa.free(string);
        const is_leader = if (leader) |string| std.mem.eql(u8, string, name) else window.main_window == window.client_win;
        if (is_leader) {
            own.merge(shared, true);
            has_own = has_own or has_shared;
        } else if (leader) |string| {
            replace(all, string, if (has_shared) shared else null);
        }
        replace(all, name, if (has_own) own else null);
        plist.save(domain);
    }

    /// Its entry comes last then.
    fn replace(all: *PropList, name: [:0]const u8, settings: ?*PropList) void {
        all.unset(name);
        if (settings) |new| all.set(name, new);
    }

    fn nameOf(window: *const window_zig.Window) error{OutOfMemory}![:0]u8 {
        return std.fmt.allocPrintSentinel(gpa, "{s}.{s}", .{ paint.textOf(window.wm_instance), paint.textOf(window.wm_class) }, 0);
    }
};

pub fn wShowInspectorForWindow(window: *window_zig.Window) void {
    if (window.flags.inspector_open) return;
    Inspector.open(window, null, .attributes) catch common.oom();
}

pub fn wHideInspectorForWindow(window: *window_zig.Window) void {
    const inspector = Inspector.of(window) orelse return;
    const managed = inspector.dialog.managed orelse return;
    windowplace.wWindowUnmap(managed);
    managed.flags.hidden = true;
    client.wClientSetState(managed, c.IconicState, c.None);
}

pub fn wUnhideInspectorForWindow(window: *window_zig.Window) void {
    const inspector = Inspector.of(window) orelse return;
    const managed = inspector.dialog.managed orelse return;
    managed.flags.hidden = false;
    managed.flags.mapped = true;
    x11_client.wClientMap(managed);
    cores.wCoreMap(managed.frame.?.core);
    client.wClientSetState(managed, c.NormalState, c.None);
}

pub fn wGetWindowOfInspectorForWindow(window: *window_zig.Window) ?*window_zig.Window {
    const inspector = Inspector.of(window) orelse return null;
    return inspector.dialog.managed;
}

pub fn wCloseInspectorForWindow(window: *window_zig.Window) void {
    if (Inspector.of(window)) |inspector| inspector.close();
}

pub fn wDestroyInspectorPanels() void {
    while (inspectors.items.len > 0) inspectors.items[0].close();
}
