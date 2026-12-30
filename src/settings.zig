//! All settings of the file WindowMaker, with their defaults.
//! Somebody who adds one should also add it to WindowMaker/Defaults/WindowMaker.json.in.

const std = @import("std");
const common = @import("common.zig");
const notifications = @import("notifications.zig");
const setting = @import("setting.zig");
const effects = @import("settingeffects.zig");
const shortcuts = @import("settingshortcuts.zig");
const backgrounds = @import("backgrounds.zig");
const cursors = @import("x11/cursors.zig");
const framewin = @import("framewin.zig");
const iconpaint = @import("iconpaint.zig");
const keybindings = @import("keybindings.zig");
const menus = @import("menu.zig");
const preferences = @import("preferences.zig");
const screens = @import("screen.zig");
const workspaces = @import("workspace.zig");
const c = common.c;
const proplist = @import("base").proplist;
const Plist = proplist.PropList;
const Name = setting.Name;
const Refresh = setting.Refresh;
const Setting = setting.Setting;
const In = setting.In;
const InThen = setting.InThen;
const OwnedIn = setting.OwnedIn;
const choice = setting.choice;
const make = setting.make;

fn flag(comptime key: [:0]const u8, comptime default: [:0]const u8, comptime field: []const u8) Setting {
    return make(key, default, setting.flag, In(field).use);
}

fn number(comptime key: [:0]const u8, comptime default: [:0]const u8, comptime field: []const u8) Setting {
    return make(key, default, setting.number, In(field).use);
}

fn shortcut(comptime key: [:0]const u8, comptime default: [:0]const u8, comptime index: usize) Setting {
    var result = make(key, default, shortcuts.read, struct {
        fn use(screen: *screens.Screen, value: keybindings.Shortcut) Refresh {
            return shortcuts.use(screen, index, value);
        }
    }.use);
    result.shortcut = index;
    return result;
}

const focus_modes = [_]Name{
    .{ .name = "Manual", .value = preferences.focus.click },
    .{ .name = "ClickToFocus", .value = preferences.focus.click, .is_alias = true },
    .{ .name = "Sloppy", .value = preferences.focus.sloppy },
    .{ .name = "SemiAuto", .value = preferences.focus.sloppy, .is_alias = true },
    .{ .name = "Auto", .value = preferences.focus.sloppy, .is_alias = true },
};

const titlebars = [_]Name{
    .{ .name = "new", .value = preferences.titlebars.new },
    .{ .name = "old", .value = preferences.titlebars.old },
    .{ .name = "next", .value = preferences.titlebars.next },
};

const colormap_modes = [_]Name{
    .{ .name = "Manual", .value = preferences.colormaps.click },
    .{ .name = "ClickToFocus", .value = preferences.colormaps.click, .is_alias = true },
    .{ .name = "Auto", .value = preferences.colormaps.pointer },
    .{ .name = "FocusFollowMouse", .value = preferences.colormaps.pointer, .is_alias = true },
};

const placements = [_]Name{
    .{ .name = "Auto", .value = preferences.placement.auto },
    .{ .name = "Smart", .value = preferences.placement.smart },
    .{ .name = "Cascade", .value = preferences.placement.cascade },
    .{ .name = "Random", .value = preferences.placement.random },
    .{ .name = "Manual", .value = preferences.placement.manual },
    .{ .name = "Center", .value = preferences.placement.center },
};

const geometry_displays = [_]Name{
    .{ .name = "None", .value = preferences.geometry.none },
    .{ .name = "Center", .value = preferences.geometry.center },
    .{ .name = "Corner", .value = preferences.geometry.corner },
    .{ .name = "Floating", .value = preferences.geometry.floating },
    .{ .name = "Line", .value = preferences.geometry.line },
};

const speeds = [_]Name{
    .{ .name = "UltraFast", .value = preferences.speed.ultra_fast },
    .{ .name = "Fast", .value = preferences.speed.fast },
    .{ .name = "Medium", .value = preferences.speed.medium },
    .{ .name = "Slow", .value = preferences.speed.slow },
    .{ .name = "UltraSlow", .value = preferences.speed.ultra_slow },
};

const button_actions = [_]Name{
    .{ .name = "None", .value = preferences.root_action.none },
    .{ .name = "SelectWindows", .value = preferences.root_action.select_windows },
    .{ .name = "OpenApplicationsMenu", .value = preferences.root_action.open_applications },
    .{ .name = "OpenWindowListMenu", .value = preferences.root_action.open_window_list },
    .{ .name = "MoveToPrevWorkspace", .value = preferences.root_action.previous_workspace },
    .{ .name = "MoveToNextWorkspace", .value = preferences.root_action.next_workspace },
    .{ .name = "MoveToPrevWindow", .value = preferences.root_action.previous_window },
    .{ .name = "MoveToNextWindow", .value = preferences.root_action.next_window },
};

const wheel_actions = [_]Name{
    .{ .name = "None", .value = preferences.root_action.none },
    .{ .name = "SwitchWorkspaces", .value = preferences.root_action.switch_workspaces },
    .{ .name = "SwitchWindows", .value = preferences.root_action.switch_windows },
};

const iconifications = [_]Name{
    .{ .name = "Zoom", .value = preferences.iconification.zoom },
    .{ .name = "Twist", .value = preferences.iconification.twist },
    .{ .name = "Flip", .value = preferences.iconification.flip },
    .{ .name = "None", .value = preferences.iconification.none },
    .{ .name = "random", .value = preferences.iconification.random },
};

const justifications = [_]Name{
    .{ .name = "Left", .value = preferences.justification.left },
    .{ .name = "Center", .value = preferences.justification.center },
    .{ .name = "Right", .value = preferences.justification.right },
};

const icon_positions = [_]Name{
    .{ .name = "blv", .value = preferences.yard.bottom | preferences.yard.left | preferences.yard.vertical },
    .{ .name = "blh", .value = preferences.yard.bottom | preferences.yard.left | preferences.yard.horizontal },
    .{ .name = "brv", .value = preferences.yard.bottom | preferences.yard.right | preferences.yard.vertical },
    .{ .name = "brh", .value = preferences.yard.bottom | preferences.yard.right | preferences.yard.horizontal },
    .{ .name = "tlv", .value = preferences.yard.top | preferences.yard.left | preferences.yard.vertical },
    .{ .name = "tlh", .value = preferences.yard.top | preferences.yard.left | preferences.yard.horizontal },
    .{ .name = "trv", .value = preferences.yard.top | preferences.yard.right | preferences.yard.vertical },
    .{ .name = "trh", .value = preferences.yard.top | preferences.yard.right | preferences.yard.horizontal },
};

const menu_styles = [_]Name{
    .{ .name = "normal", .value = preferences.menus.normal },
    .{ .name = "singletexture", .value = preferences.menus.single_texture },
    .{ .name = "flat", .value = preferences.menus.flat },
};

const display_positions = [_]Name{
    .{ .name = "none", .value = preferences.name_position.none },
    .{ .name = "center", .value = preferences.name_position.center },
    .{ .name = "top", .value = preferences.name_position.top },
    .{ .name = "bottom", .value = preferences.name_position.bottom },
    .{ .name = "topleft", .value = preferences.name_position.top_left },
    .{ .name = "topright", .value = preferences.name_position.top_right },
    .{ .name = "bottomleft", .value = preferences.name_position.bottom_left },
    .{ .name = "bottomright", .value = preferences.name_position.bottom_right },
};

const borders = [_]Name{
    .{ .name = "None", .value = preferences.workspace_border.none },
    .{ .name = "LeftRight", .value = preferences.workspace_border.left_right },
    .{ .name = "TopBottom", .value = preferences.workspace_border.top_bottom },
    .{ .name = "AllDirections", .value = preferences.workspace_border.all },
};

const maximized_drags = [_]Name{
    .{ .name = "Move", .value = preferences.maximized_drag.move },
    .{ .name = "RestoreGeometry", .value = preferences.maximized_drag.restore },
    .{ .name = "Unmaximize", .value = preferences.maximized_drag.unmaximize },
    .{ .name = "NoMove", .value = preferences.maximized_drag.no_move },
};

/// These have no effect before the window manager starts again. There is no screen yet when they are read.
const lasting = [_]Setting{
    flag("DisableDithering", "NO", "no_dithering"),
    number("IconSize", "64", "icon_size"),
    make("ModifierKey", "Mod1", setting.modifier, In("modifier_mask").use),
    choice("FocusMode", "manual", &focus_modes, In("focus_mode").use),
    choice("NewStyle", "new", &titlebars, In("new_style").use),
    make("DisableDock", "NO", setting.flag, effects.setNoDock),
    make("DisableClip", "NO", setting.flag, effects.setNoClip),
    make("DisableDrawers", "NO", setting.flag, effects.setNoDrawers),
    make("ClipMergedInDock", "NO", setting.flag, effects.setClipInDock),
    flag("DisableMiniwindows", "NO", "disable_miniwindows"),
    flag("EnableWorkspacePager", "NO", "enable_workspace_pager"),
    number("SwitchPanelIconSize", "64", "switch_panel_icon_size"),
};

/// The order is that in which they get their values.
const changeable = [_]Setting{
    // dynamic options
    choice("IconPosition", "blh", &icon_positions, InThen("icon_yard", effects.arrangeIcons).use),
    choice("IconificationStyle", "Zoom", &iconifications, In("iconification_style").use),
    flag("EnforceIconMargin", "NO", "enforce_icon_margin"),
    flag("DisableWSMouseActions", "NO", "disable_root_mouse"),
    choice("MouseLeftButtonAction", "SelectWindows", &button_actions, In("mouse_button1").use),
    choice("MouseMiddleButtonAction", "OpenWindowListMenu", &button_actions, In("mouse_button2").use),
    choice("MouseRightButtonAction", "OpenApplicationsMenu", &button_actions, In("mouse_button3").use),
    choice("MouseBackwardButtonAction", "None", &button_actions, In("mouse_button8").use),
    choice("MouseForwardButtonAction", "None", &button_actions, In("mouse_button9").use),
    choice("MouseWheelAction", "None", &wheel_actions, In("mouse_wheel_scroll").use),
    choice("MouseWheelTiltAction", "None", &wheel_actions, In("mouse_wheel_tilt").use),
    make("PixmapPath", c.DEF_PIXMAP_PATHS, setting.paths, OwnedIn("pixmap_path").use),
    make("IconPath", c.DEF_ICON_PATHS, setting.paths, OwnedIn("icon_path").use),
    choice("ColormapMode", "auto", &colormap_modes, In("colormap_mode").use),
    flag("AutoFocus", "YES", "auto_focus"),
    number("RaiseDelay", "0", "raise_delay"),
    flag("CirculateRaise", "NO", "circ_raise"),
    flag("Superfluous", "YES", "superfluous"),
    flag("AdvanceToNewWorkspace", "NO", "ws_advance"),
    flag("CycleWorkspaces", "NO", "ws_cycle"),
    choice("WorkspaceNameDisplayPosition", "center", &display_positions, In("workspace_name_display_position").use),
    choice("WorkspaceBorder", "None", &borders, InThen("workspace_border_position", effects.updateArea).use),
    make("WorkspaceBorderSize", "0", setting.number, InThen("workspace_border_size", effects.updateArea).use),
    make("StickyIcons", "NO", setting.flag, InThen("sticky_icons", effects.showStickyIcons).use),
    flag("SaveSessionOnExit", "NO", "save_session_on_exit"),
    flag("WrapMenus", "NO", "wrap_menus"),
    flag("ScrollableMenus", "YES", "scrollable_menus"),
    choice("MenuScrollSpeed", "fast", &speeds, In("menu_scroll_speed").use),
    choice("IconSlideSpeed", "fast", &speeds, In("icon_slide_speed").use),
    choice("ShadeSpeed", "fast", &speeds, In("shade_speed").use),
    flag("BounceAppIconsWhenUrgent", "YES", "bounce_appicons_when_urgent"),
    flag("RaiseAppIconsWhenBouncing", "NO", "raise_appicons_when_bouncing"),
    flag("DoNotMakeAppIconsBounce", "NO", "do_not_make_appicons_bounce"),
    make("DoubleClickTime", "250", setting.number, effects.setDoubleClickTime),
    number("ClipAutoraiseDelay", "600", "clip_auto_raise_delay"),
    number("ClipAutolowerDelay", "1000", "clip_auto_lower_delay"),
    number("ClipAutoexpandDelay", "600", "clip_auto_expand_delay"),
    number("ClipAutocollapseDelay", "1000", "clip_auto_collapse_delay"),
    make("WrapAppiconsInDock", "YES", setting.flag, effects.setWrapInDock),
    flag("AlignSubmenus", "NO", "align_menus"),
    flag("ViKeyMenus", "NO", "vi_key_menus"),
    flag("OpenTransientOnOwnerWorkspace", "NO", "open_transients_with_parent"),
    choice("WindowPlacement", "auto", &placements, In("window_placement").use),
    flag("IgnoreFocusClick", "NO", "ignore_focus_click"),
    flag("UseSaveUnders", "NO", "use_saveunders"),
    flag("OpaqueMove", "YES", "opaque_move"),
    flag("OpaqueResize", "NO", "opaque_resize"),
    flag("OpaqueMoveResizeKeyboard", "NO", "opaque_move_resize_keyboard"),
    flag("DisableAnimations", "NO", "no_animations"),
    flag("DontLinkWorkspaces", "YES", "no_autowrap"),
    flag("WindowSnapping", "NO", "window_snapping"),
    number("SnapEdgeDetect", "1", "snap_edge_detect"),
    number("SnapCornerDetect", "10", "snap_corner_detect"),
    flag("SnapToTopMaximizesFullscreen", "NO", "snap_to_top_maximizes_fullscreen"),
    choice("DragMaximizedWindow", "Move", &maximized_drags, In("drag_maximized_window").use),
    flag("MoveHalfMaximizedWindowsBetweenScreens", "NO", "move_half_max_between_heads"),
    flag("AlternativeHalfMaximized", "NO", "alt_half_maximize"),
    flag("PointerWithHalfMaxWindows", "NO", "pointer_with_half_max_windows"),
    flag("HighlightActiveApp", "YES", "highlight_active_app"),
    flag("AutoArrangeIcons", "NO", "auto_arrange_icons"),
    make("NoWindowOverDock", "NO", setting.flag, InThen("no_window_over_dock", effects.updateArea).use),
    make("NoWindowOverIcons", "NO", setting.flag, InThen("no_window_over_icons", effects.updateArea).use),
    make("WindowPlaceOrigin", "(64, 0)", setting.coordinates, In("window_place_origin").use),
    choice("ResizeDisplay", "center", &geometry_displays, In("size_display").use),
    choice("MoveDisplay", "floating", &geometry_displays, In("move_display").use),
    flag("DontConfirmKill", "NO", "dont_confirm_kill"),
    flag("WindowTitleBalloons", "YES", "window_balloon"),
    flag("MiniwindowTitleBalloons", "NO", "miniwin_title_balloon"),
    flag("MiniwindowPreviewBalloons", "NO", "miniwin_preview_balloon"),
    flag("AppIconBalloons", "NO", "appicon_balloon"),
    flag("HelpBalloons", "NO", "help_balloon"),
    number("EdgeResistance", "30", "edge_resistance"),
    number("ResizeIncrement", "0", "resize_increment"),
    flag("Attraction", "NO", "attract"),
    flag("DisableBlinking", "NO", "dont_blink"),
    flag("SingleClickLaunch", "NO", "single_click"),
    flag("StrictWindozeCycle", "YES", "strict_windoze_cycle"),
    flag("SwitchPanelOnlyOpen", "NO", "panel_only_open"),
    number("MiniPreviewSize", "128", "minipreview_size"),
    flag("IgnoreGtkHints", "NO", "ignore_gtk_decoration_hints"),
    make("KeepDockOnPrimaryHead", "NO", setting.flag, InThen("keep_dock_on_primary_head", effects.moveDock).use),
} ++ (if (@hasDecl(c, "USE_RANDR")) [_]Setting{
    flag("HotplugMonitor", "NO", "hotplug_monitor"),
} else [_]Setting{}) ++ [_]Setting{
    flag("HotCorners", "NO", "hot_corners"),
    number("HotCornerDelay", "250", "hot_corner_delay"),
    number("HotCornerEdge", "2", "hot_corner_edge"),
    make("HotCornerActions", "(\"None\", \"None\", \"None\", \"None\")", setting.anything, effects.Texts("HotCornerActions", "hot_corner_actions", "Value for option \"%s\" must be an array of 4 strings", .none_is_empty).use),
    flag("WindowListAppIcons", "NO", "window_list_app_icons"),
    flag("MouseWheelFocus", "NO", "mouse_wheel_focus"),
    number("KeychainTimeoutDelay", "500", "keychain_timeout_delay"),
    make("ScreenshotFilenameTemplate", c.DEF_SCREENSHOT_FILENAME_TEMPLATE, setting.text, OwnedIn("screenshot_filename_template").use),
    // style options
    choice("MenuStyle", "normal", &menu_styles, InThen("menu_style", effects.refreshMenus).use),
    make("WidgetColor", "(solid, gray)", setting.solid, effects.setWidgetColor),
    // Used when the backgrounds are set
    flag("SmoothWorkspaceBack", "NO", "smooth_workspace_back"),
    make("WorkspaceSpecificBack", "()", setting.backgrounds, effects.setWorkspaceBacks),
    // WorkspaceBack must come after WorkspaceSpecificBack or WorkspaceBack won't know WorkspaceSpecificBack was also specified and 2 copies of wmsetbg will be launched
    make("WorkspaceBack", "(solid, \"rgb:50/50/75\")", setting.background, effects.setWorkspaceBack),
    make("IconBack", "(dgradient, \"rgb:a6/a6/b6\", \"rgb:51/55/61\")", setting.texture, effects.setIconBack),
    choice("TitleJustify", "center", &justifications, InThen("title_justification", effects.refreshTitleColors).use),
    make("WindowTitleFont", c.DEF_TITLE_FONT, setting.font, effects.Font("title_font", .{ .window_font = true }).use),
    make("WindowTitleExtendSpace", c.DEF_WINDOW_TITLE_EXTEND_SPACE, setting.number, effects.Space("window_title_clearance").use),
    make("WindowTitleMinHeight", "0", setting.number, effects.Space("window_title_min_height").use),
    make("WindowTitleMaxHeight", std.fmt.comptimePrint("{d}", .{std.math.maxInt(c_int)}), setting.number, effects.Space("window_title_max_height").use),
    make("MenuTitleExtendSpace", c.DEF_MENU_TITLE_EXTEND_SPACE, setting.number, effects.Space("menu_title_clearance").use),
    make("MenuTitleMinHeight", "0", setting.number, effects.Space("menu_title_min_height").use),
    make("MenuTitleMaxHeight", std.fmt.comptimePrint("{d}", .{std.math.maxInt(c_int)}), setting.number, effects.Space("menu_title_max_height").use),
    make("MenuTextExtendSpace", c.DEF_MENU_TEXT_EXTEND_SPACE, setting.number, effects.Space("menu_text_clearance").use),
    make("MenuTitleFont", c.DEF_MENU_TITLE_FONT, setting.font, effects.Font("menu_title_font", .{ .menu_title_font = true }).use),
    make("MenuTextFont", c.DEF_MENU_ENTRY_FONT, setting.font, effects.Font("menu_entry_font", .{ .menu_font = true }).use),
    make("IconTitleFont", c.DEF_ICON_TITLE_FONT, setting.font, effects.Font("icon_title_font", .{ .icon_font = true }).use),
    make("ClipTitleFont", c.DEF_CLIP_TITLE_FONT, setting.font, effects.Font("clip_title_font", .{ .icon_font = true }).use),
    flag("ShowClipTitle", "YES", "show_clip_title"),
    make("LargeDisplayFont", c.DEF_WORKSPACE_NAME_FONT, setting.font, effects.Font("workspace_name_font", .{}).use),
    make("HighlightColor", "white", setting.color, effects.Color("select_color", .{ .menu_color = true }).use),
    make("HighlightTextColor", "black", setting.color, effects.Color("select_text_color", .{ .menu_color = true }).use),
    make("ClipTitleColor", "black", setting.color, effects.ColorAt("clip_title_color", iconpaint.clip_look.normal, .{ .icon_title_color = true }).use),
    make("CClipTitleColor", "\"rgb:61/61/61\"", setting.color, effects.ColorAt("clip_title_color", iconpaint.clip_look.collapsed, .{ .icon_title_color = true }).use),
    make("FTitleColor", "white", setting.color, effects.ColorAt("window_title_color", framewin.Look.focused.index(), .{ .window_title_color = true }).use),
    make("PTitleColor", "white", setting.color, effects.ColorAt("window_title_color", framewin.Look.semi_focused.index(), .{ .window_title_color = true }).use),
    make("UTitleColor", "black", setting.color, effects.ColorAt("window_title_color", framewin.Look.unfocused.index(), .{ .window_title_color = true }).use),
    make("FTitleBack", "(solid, black)", setting.texture, effects.TextureAt("window_title_texture", framewin.Look.focused.index(), .{ .window_textures = true }).use),
    make("PTitleBack", "(solid, gray40)", setting.texture, effects.TextureAt("window_title_texture", framewin.Look.semi_focused.index(), .{ .window_textures = true }).use),
    make("UTitleBack", "(solid, \"rgb:aa/aa/aa\")", setting.texture, effects.TextureAt("window_title_texture", framewin.Look.unfocused.index(), .{ .window_textures = true }).use),
    make("ResizebarBack", "(solid, \"rgb:aa/aa/aa\")", setting.texture, effects.TextureAt("resizebar_texture", 0, .{ .window_textures = true }).use),
    make("MenuTitleColor", "white", setting.color, effects.ColorAt("menu_title_color", 0, .{ .menu_title_color = true }).use),
    make("MenuTextColor", "black", setting.color, effects.setMenuTextColor),
    make("MenuDisabledColor", "gray50", setting.color, effects.setMenuDisabledColor),
    make("MenuTitleBack", "(solid, black)", setting.texture, effects.TextureAt("menu_title_texture", 0, .{ .menu_title_texture = true }).use),
    make("MenuTextBack", "(solid, \"rgb:aa/aa/aa\")", setting.texture, effects.setMenuTextBack),
    make("IconTitleColor", "white", setting.color, effects.Color("icon_title_color", .{ .icon_title_color = true }).use),
    make("IconTitleBack", "black", setting.color, effects.setIconTitleBack),
    make("SwitchPanelImages", "(swtile.png, swback.png, 30, 40)", setting.anything, effects.SwitchPanelImages("SwitchPanelImages").use),
    make("ModifierKeyLabels", "(\"Shift+\", \"Control+\", \"Mod1+\", \"Mod2+\", \"Mod3+\", \"Mod4+\", \"Mod5+\")", setting.anything, effects.Texts("ModifierKeyLabels", "modifier_labels", "Value for option \"%s\" must be an array of 7 strings", .nothing).use),
    make("ModifierKeyShortLabels", "(\"Sh+\", \"^\", \"M1+\", \"M2+\", \"M3+\", \"M4+\", \"M5+\", \"M+\", \"A+\")", setting.anything, effects.Texts("ModifierKeyShortLabels", "modifier_short_labels", "Value for option \"%s\" must be an array of 9 strings", .must_not_be_empty).use),
    make("FrameBorderWidth", "1", setting.number, effects.setBorderWidth),
    make("FrameBorderColor", "black", setting.color, effects.Color("frame_border_color", effects.border).use),
    make("FrameFocusedBorderColor", "black", setting.color, effects.Color("frame_focused_border_color", effects.border).use),
    make("FrameSelectedBorderColor", "white", setting.color, effects.Color("frame_selected_border_color", effects.border).use),
    make("WorkspaceMapBack", "(solid, black)", setting.texture, effects.setWorkspaceMapBack),
    // keybindings
    shortcut("RootMenuKey", "F12", keybindings.root_menu),
    shortcut("WindowListKey", "F11", keybindings.window_list),
    shortcut("WindowMenuKey", "Control+Escape", keybindings.window_menu),
    shortcut("KeychainCancelKey", "None", keybindings.keychain_cancel),
    shortcut("DockRaiseLowerKey", "None", keybindings.raise_or_lower_dock),
    shortcut("ClipRaiseLowerKey", "None", keybindings.raise_or_lower_clip),
    shortcut("MiniaturizeKey", "Mod1+M", keybindings.miniaturize),
    shortcut("MinimizeAllKey", "None", keybindings.minimize_all),
    shortcut("HideKey", "Mod1+H", keybindings.hide),
    shortcut("HideOthersKey", "None", keybindings.hide_others),
    shortcut("MoveResizeKey", "None", keybindings.move_resize),
    shortcut("CloseKey", "None", keybindings.close),
    shortcut("MaximizeKey", "None", keybindings.maximize),
    shortcut("VMaximizeKey", "None", keybindings.maximize_vertically),
    shortcut("HMaximizeKey", "None", keybindings.maximize_horizontally),
    shortcut("LHMaximizeKey", "None", keybindings.maximize_left),
    shortcut("RHMaximizeKey", "None", keybindings.maximize_right),
    shortcut("THMaximizeKey", "None", keybindings.maximize_top),
    shortcut("BHMaximizeKey", "None", keybindings.maximize_bottom),
    shortcut("TLCMaximizeKey", "None", keybindings.maximize_top_left),
    shortcut("TRCMaximizeKey", "None", keybindings.maximize_top_right),
    shortcut("BLCMaximizeKey", "None", keybindings.maximize_bottom_left),
    shortcut("BRCMaximizeKey", "None", keybindings.maximize_bottom_right),
    shortcut("MaximusKey", "None", keybindings.maximus),
    shortcut("CenterKey", "None", keybindings.central),
    shortcut("KeepOnTopKey", "None", keybindings.keep_on_top),
    shortcut("KeepAtBottomKey", "None", keybindings.keep_at_bottom),
    shortcut("OmnipresentKey", "None", keybindings.omnipresent),
    shortcut("RaiseKey", "Mod1+Up", keybindings.raise),
    shortcut("LowerKey", "Mod1+Down", keybindings.lower),
    shortcut("RaiseLowerKey", "None", keybindings.raise_or_lower),
    shortcut("ShadeKey", "None", keybindings.shade),
    shortcut("SelectKey", "None", keybindings.select),
    shortcut("WorkspaceMapKey", "None", keybindings.workspace_map),
    shortcut("FocusNextKey", "Mod1+Tab", keybindings.focus_next),
    shortcut("FocusPrevKey", "Mod1+Shift+Tab", keybindings.focus_previous),
    // Directional window focus
    shortcut("FocusWindowLeftKey", "None", keybindings.focus_left),
    shortcut("FocusWindowRightKey", "None", keybindings.focus_right),
    shortcut("FocusWindowUpKey", "None", keybindings.focus_up),
    shortcut("FocusWindowDownKey", "None", keybindings.focus_down),
    shortcut("GroupNextKey", "None", keybindings.group_next),
    shortcut("GroupPrevKey", "None", keybindings.group_previous),
    shortcut("NextWorkspaceKey", "Mod1+Control+Right", keybindings.next_workspace),
    shortcut("PrevWorkspaceKey", "Mod1+Control+Left", keybindings.previous_workspace),
    shortcut("LastWorkspaceKey", "None", keybindings.last_workspace),
    shortcut("NextWorkspaceLayerKey", "None", keybindings.next_layer),
    shortcut("PrevWorkspaceLayerKey", "None", keybindings.previous_layer),
    shortcut("Workspace1Key", "Mod1+1", keybindings.workspace1),
    shortcut("Workspace2Key", "Mod1+2", keybindings.workspace2),
    shortcut("Workspace3Key", "Mod1+3", keybindings.workspace3),
    shortcut("Workspace4Key", "Mod1+4", keybindings.workspace4),
    shortcut("Workspace5Key", "Mod1+5", keybindings.workspace5),
    shortcut("Workspace6Key", "Mod1+6", keybindings.workspace6),
    shortcut("Workspace7Key", "Mod1+7", keybindings.workspace7),
    shortcut("Workspace8Key", "Mod1+8", keybindings.workspace8),
    shortcut("Workspace9Key", "Mod1+9", keybindings.workspace9),
    shortcut("Workspace10Key", "Mod1+0", keybindings.workspace10),
    shortcut("MoveToWorkspace1Key", "None", keybindings.move_workspace1),
    shortcut("MoveToWorkspace2Key", "None", keybindings.move_workspace2),
    shortcut("MoveToWorkspace3Key", "None", keybindings.move_workspace3),
    shortcut("MoveToWorkspace4Key", "None", keybindings.move_workspace4),
    shortcut("MoveToWorkspace5Key", "None", keybindings.move_workspace5),
    shortcut("MoveToWorkspace6Key", "None", keybindings.move_workspace6),
    shortcut("MoveToWorkspace7Key", "None", keybindings.move_workspace7),
    shortcut("MoveToWorkspace8Key", "None", keybindings.move_workspace8),
    shortcut("MoveToWorkspace9Key", "None", keybindings.move_workspace9),
    shortcut("MoveToWorkspace10Key", "None", keybindings.move_workspace10),
    shortcut("MoveToNextWorkspaceKey", "None", keybindings.move_next_workspace),
    shortcut("MoveToPrevWorkspaceKey", "None", keybindings.move_previous_workspace),
    shortcut("MoveToLastWorkspaceKey", "None", keybindings.move_last_workspace),
    shortcut("MoveToNextWorkspaceLayerKey", "None", keybindings.move_next_layer),
    shortcut("MoveToPrevWorkspaceLayerKey", "None", keybindings.move_previous_layer),
    shortcut("WindowShortcut1Key", "None", keybindings.window1),
    shortcut("WindowShortcut2Key", "None", keybindings.window2),
    shortcut("WindowShortcut3Key", "None", keybindings.window3),
    shortcut("WindowShortcut4Key", "None", keybindings.window4),
    shortcut("WindowShortcut5Key", "None", keybindings.window5),
    shortcut("WindowShortcut6Key", "None", keybindings.window6),
    shortcut("WindowShortcut7Key", "None", keybindings.window7),
    shortcut("WindowShortcut8Key", "None", keybindings.window8),
    shortcut("WindowShortcut9Key", "None", keybindings.window9),
    shortcut("WindowShortcut10Key", "None", keybindings.window10),
    shortcut("MoveTo12to6Head", "None", keybindings.move_12_to_6_head),
    shortcut("MoveTo6to12Head", "None", keybindings.move_6_to_12_head),
    shortcut("WindowRelaunchKey", "None", keybindings.relaunch),
    shortcut("ScreenSwitchKey", "None", keybindings.switch_screen),
    shortcut("RunKey", "None", keybindings.run),
    shortcut("ExitKey", "None", keybindings.exit),
    shortcut("ScreenCaptureKey", "None", keybindings.print_screen),
    shortcut("WindowCaptureKey", "None", keybindings.print_window),
    shortcut("PartialCaptureKey", "None", keybindings.print_part),
    // Vim-like Window Marking
    shortcut("MarkSetKey", "None", keybindings.mark_set),
    shortcut("MarkUnsetKey", "None", keybindings.mark_unset),
    shortcut("MarkBringKey", "None", keybindings.mark_bring),
    shortcut("MarkJumpKey", "None", keybindings.mark_jump),
    shortcut("MarkSwapKey", "None", keybindings.mark_swap),
} ++ (if (@hasDecl(c, "KEEP_XKB_LOCK_STATUS")) [_]Setting{
    shortcut("ToggleKbdModeKey", "None", keybindings.toggle_language),
    flag("KbdModeLock", "NO", "modelock"),
} else [_]Setting{}) ++ [_]Setting{
    make("NormalCursor", "(builtin, left_ptr)", setting.cursor, effects.Cursor(cursors.shapes.root).use),
    make("ArrowCursor", "(builtin, top_left_arrow)", setting.cursor, effects.Cursor(cursors.shapes.arrow).use),
    make("MoveCursor", "(builtin, fleur)", setting.cursor, effects.Cursor(cursors.shapes.move).use),
    make("ResizeCursor", "(builtin, sizing)", setting.cursor, effects.Cursor(cursors.shapes.resize).use),
    make("TopLeftResizeCursor", "(builtin, top_left_corner)", setting.cursor, effects.Cursor(cursors.shapes.resize_top_left).use),
    make("TopRightResizeCursor", "(builtin, top_right_corner)", setting.cursor, effects.Cursor(cursors.shapes.resize_top_right).use),
    make("BottomLeftResizeCursor", "(builtin, bottom_left_corner)", setting.cursor, effects.Cursor(cursors.shapes.resize_bottom_left).use),
    make("BottomRightResizeCursor", "(builtin, bottom_right_corner)", setting.cursor, effects.Cursor(cursors.shapes.resize_bottom_right).use),
    make("VerticalResizeCursor", "(builtin, sb_v_double_arrow)", setting.cursor, effects.Cursor(cursors.shapes.resize_vertically).use),
    make("HorizontalResizeCursor", "(builtin, sb_h_double_arrow)", setting.cursor, effects.Cursor(cursors.shapes.resize_horizontally).use),
    make("WaitCursor", "(builtin, watch)", setting.cursor, effects.Cursor(cursors.shapes.wait).use),
    make("QuestionCursor", "(builtin, question_arrow)", setting.cursor, effects.Cursor(cursors.shapes.question).use),
    make("TextCursor", "(builtin, xterm)", setting.cursor, effects.Cursor(cursors.shapes.text).use),
    make("SelectCursor", "(builtin, cross)", setting.cursor, effects.Cursor(cursors.shapes.select).use),
    make("CaptureCursor", "(builtin, crosshair)", setting.cursor, effects.Cursor(cursors.shapes.capture).use),
    number("DialogHistoryLines", "500", "history_lines"),
    flag("CycleActiveHeadOnly", "NO", "cycle_active_head_only"),
    flag("CycleAllWorkspaces", "NO", "cycle_all_workspaces"),
    flag("CycleIgnoreMinimized", "NO", "cycle_ignore_minimized"),
    flag("DbClickFullScreen", "NO", "double_click_fullscreen"),
    flag("CloseRootMenuByLeftOrRightMouseClick", "NO", "close_rootmenu_left_right_click"),
};

var lasting_defaults: [lasting.len]*Plist = undefined;
var changeable_defaults: [changeable.len]*Plist = undefined;

/// Has to be called before the others.
pub fn prepare() void {
    for (&lasting, &lasting_defaults) |*one, *default| default.* = parse(one.default);
    for (&changeable, &changeable_defaults) |*one, *default| default.* = parse(one.default);
}

fn parse(text: [:0]const u8) *Plist {
    return proplist.parseText(.ofText(text), text, null).?;
}

pub fn readLasting(maybe: ?*Plist) void {
    for (&lasting, lasting_defaults) |*one, default| {
        _ = one.apply(.{ .screen = null, .setting = one, .default = default }, valueOf(maybe, one) orelse default);
    }
}

fn valueOf(maybe: ?*Plist, one: *const Setting) ?*Plist {
    return (maybe orelse return null).get(one.key);
}

/// Looks at what is not the same as in `old`, and puts the defaults of what is missing into the new dictionary.
pub fn read(screen: *screens.Screen, maybe: ?*Plist, old: ?*Plist) void {
    var refresh: Refresh = .{};
    // wmsetbg has to know the usual background if it only starts now
    var needs_background = false;
    for (&changeable, changeable_defaults) |*one, default| {
        const old_value = valueOf(old, one);
        const value = valueOf(maybe, one) orelse value: {
            // What has disappeared stays as it is
            if (old_value != null) continue;
            if (maybe) |dictionary| dictionary.set(one.key, default);
            break :value default;
        };
        const has_helper = screen.flags.backimage_helper_launched;
        if (old_value) |known| if (value.eql(known)) {
            if (!needs_background or !has_helper or !std.mem.eql(u8, one.key, "WorkspaceBack")) continue;
        };
        const change = one.apply(.{ .screen = screen, .setting = one, .default = default }, value) orelse continue;
        refresh = refresh.with(change);
        if (!has_helper and std.mem.eql(u8, one.key, "WorkspaceSpecificBack")) needs_background = true;
    }
    if (refresh.background_helper_unused) backgrounds.stop_bg_helper(screen);
    if (!screen.flags.startup) show(screen, refresh);
}

fn show(screen: *screens.Screen, refresh: Refresh) void {
    tell(&notifications.menu_title_appearance, .{
        .textures = refresh.menu_title_texture,
        .font = refresh.menu_title_font,
        .colors = refresh.menu_title_color,
    });
    tell(&notifications.menu_appearance, .{
        .textures = refresh.menu_texture,
        .font = refresh.menu_font,
        .colors = refresh.menu_color,
    });
    tell(&notifications.window_appearance, .{
        .textures = refresh.window_textures,
        .font = refresh.window_font,
        .colors = refresh.window_title_color,
    });
    if (refresh.icon_tile or refresh.icon_title_color or refresh.icon_title_back or refresh.icon_font) {
        notifications.icon_appearance.tell({});
    }

    if (refresh.workspace_menu) {
        for ([_]?*menus.Menu{ screen.workspace_menu, screen.clip_ws_menu }) |maybe| if (maybe) |menu| workspaces.wWorkspaceMenuUpdate(screen, menu);
        for ([_]?*menus.Menu{ screen.workspace_submenu, screen.clip_submenu }) |maybe| if (maybe) |menu| {
            menu.flags.realized = false;
        };
    }
}

fn tell(observers: anytype, appearance: notifications.Appearance) void {
    if (appearance.hasChanged()) observers.tell(appearance);
}

/// Only the shortcuts, after the keyboard has changed.
pub fn readShortcuts(screen: *screens.Screen, maybe: ?*Plist) void {
    var has_changed = false;
    for (&changeable, changeable_defaults) |*one, default| {
        const index = one.shortcut orelse continue;
        const context: setting.Context = .{ .screen = screen, .setting = one, .default = default };
        const value = shortcuts.read(context, valueOf(maybe, one) orelse default) orelse continue;
        if (!shortcuts.isBound(index, value)) has_changed = true;
        _ = shortcuts.use(screen, index, value);
    }
    if (has_changed) shortcuts.rebuildTree();
}
