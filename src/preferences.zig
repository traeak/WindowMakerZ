//! What the user has chosen: one variable for each setting (see settings.zig), and the
//! values that they can have.

const c = @import("common.zig").c;
const geometry_zig = @import("geometry.zig");
const textures = @import("texture.zig");

/// List of paths to find pictures, separated by `:`.
pub var pixmap_path: [*c]u8 = null;
/// List of paths to find icons, separated by `:`.
pub var icon_path: [*c]u8 = null;
/// Shell to log the output of programs.
pub var logger_shell: [*c]u8 = null;
/// Titlebar button images.
pub var button_images: [*c]c.RImage = null;
pub var smooth_workspace_back: u8 = 0;
/// Display type for resize geometry.
pub var size_display: i8 = 0;
/// Display type for move geometry.
pub var move_display: i8 = 0;
/// Window placement mode.
pub var window_placement: i8 = 0;
/// Colormap focus mode.
pub var colormap_mode: i8 = 0;
/// Window focusing mode.
pub var focus_mode: i8 = 0;

/// Update window position during move.
pub var opaque_move: u8 = 0;
/// Update window position during resize.
pub var opaque_resize: u8 = 0;
/// Update window position during move and resize with keyboard.
pub var opaque_move_resize_keyboard: u8 = 0;
/// Wrap menus at edge of screen.
pub var wrap_menus: u8 = 0;
/// Let them be scrolled.
pub var scrollable_menus: u8 = 0;
/// Use h/j/k/l to select.
pub var vi_key_menus: u8 = 0;
/// Align menu with their parents.
pub var align_menus: u8 = 0;
/// Turn on SaveUnders for menus, icons etc.
pub var use_saveunders: u8 = 0;
pub var no_window_over_dock: u8 = 0;
pub var no_window_over_icons: u8 = 0;
/// Offset for windows placed on screen.
pub var window_place_origin: geometry_zig.Point = .{ .x = 0, .y = 0 };

/// Don't let windows get bigger than screen.
pub var constrain_window_size: u8 = 0;
/// Windoze cycling.
pub var windows_cycling: u8 = 0;
/// Raise window after Alt-tabbing.
pub var circ_raise: u8 = 0;
pub var ignore_focus_click: u8 = 0;
/// Open transient window in same workspace as parent.
pub var open_transients_with_parent: u8 = 0;
/// Titlebar text alignment.
pub var title_justification: i8 = 0;
pub var window_title_clearance: c_int = 0;
pub var window_title_min_height: c_int = 0;
pub var window_title_max_height: c_int = 0;
pub var menu_title_clearance: c_int = 0;
pub var menu_title_min_height: c_int = 0;
pub var menu_title_max_height: c_int = 0;
pub var menu_text_clearance: c_int = 0;
pub var multi_byte_text: u8 = 0;
/// Only with KEEP_XKB_LOCK_STATUS.
pub var modelock: u8 = 0;
/// Do not dither.
pub var no_dithering: u8 = 0;
/// Do not animate.
pub var no_animations: u8 = 0;
/// Do not change the workspace when a window is moved to the edge.
pub var no_autowrap: u8 = 0;
/// Enable window snapping.
pub var window_snapping: u8 = 0;
/// How far from edge to begin snap.
pub var snap_edge_detect: c_int = 0;
/// How far from corner to begin snap.
pub var snap_corner_detect: c_int = 0;
pub var snap_to_top_maximizes_fullscreen: u8 = 0;
/// Behavior when a maximized window is dragged.
pub var drag_maximized_window: u8 = 0;
/// Move half maximized window between available heads.
pub var move_half_max_between_heads: u8 = 0;
/// Alternative half-maximize feature behavior.
pub var alt_half_maximize: u8 = 0;
pub var pointer_with_half_max_windows: u8 = 0;

/// Show the focused app by highlighting its icon.
pub var highlight_active_app: u8 = 0;
/// Automagically arrange icons.
pub var auto_arrange_icons: u8 = 0;
/// Position to place icons.
pub var icon_box_position: u8 = 0;
/// How windows become icons.
pub var iconification_style: i8 = 0;
/// Disable button events in root window.
pub var disable_root_mouse: u8 = 0;
/// Focus window when it's mapped.
pub var auto_focus: u8 = 0;
/// Background image for icons.
pub var icon_back_file: [*c]u8 = null;
/// Auto-shrink icon images.
pub var enforce_icon_margin: u8 = 0;
/// Allow focus window with mouse wheel.
pub var mouse_wheel_focus: u8 = 0;

/// Initial position of the root menu.
pub var root_menu_pos: [*c]geometry_zig.Point = null;
pub var app_menu_pos: [*c]geometry_zig.Point = null;
pub var win_menu_pos: [*c]geometry_zig.Point = null;

/// Aka iconbox.
pub var icon_yard: i8 = 0;

/// Delay for autoraise. 0 is disabled.
pub var raise_delay: c_int = 0;

/// Size of the icon.
pub var icon_size: c_int = 0;
/// Menu decoration style.
pub var menu_style: i8 = 0;
pub var workspace_name_display_position: i8 = 0;
/// Mask to use as kbd modifier.
pub var modifier_mask: c_uint = 0;
/// Names of the modifiers.
pub var modifier_labels: [7][*c]u8 = @splat(null);
/// Short names of the modifiers.
pub var modifier_short_labels: [9][*c]u8 = @splat(null);

/// Create new workspace and advance.
pub var ws_advance: u8 = 0;
/// Cycle existing workspaces.
pub var ws_cycle: u8 = 0;
/// Automatically save session on exit.
pub var save_session_on_exit: u8 = 0;
/// If miniwindows will be omnipresent.
pub var sticky_icons: u8 = 0;
/// Do not confirm Kill application.
pub var dont_confirm_kill: u8 = 0;
pub var disable_miniwindows: u8 = 0;
pub var enable_workspace_pager: u8 = 0;
pub var ignore_gtk_decoration_hints: u8 = 0;

/// Do not blink icon selection.
pub var dont_blink: u8 = 0;
/// Keep dock on primary head.
pub var keep_dock_on_primary_head: u8 = 0;
/// Auto-(de)activate monitors. Only with USE_RANDR.
pub var hotplug_monitor: u8 = 0;

// Appearance options

/// Use newstyle buttons.
pub var new_style: u8 = 0;
/// Use superfluous things.
pub var superfluous: u8 = 0;

// Root window mouse bindings

/// Action for left mouse button.
pub var mouse_button1: i8 = 0;
/// Action for middle mouse button.
pub var mouse_button2: i8 = 0;
/// Action for right mouse button.
pub var mouse_button3: i8 = 0;
/// Action for 4th button aka backward mouse button.
pub var mouse_button8: i8 = 0;
/// Action for 5th button aka forward mouse button.
pub var mouse_button9: i8 = 0;
/// Action for mouse wheel scroll.
pub var mouse_wheel_scroll: i8 = 0;
/// Action for mouse wheel tilt.
pub var mouse_wheel_tilt: i8 = 0;

// Balloon text

pub var window_balloon: u8 = 0;
pub var miniwin_title_balloon: u8 = 0;
pub var miniwin_preview_balloon: u8 = 0;
pub var appicon_balloon: u8 = 0;
pub var help_balloon: u8 = 0;

// Some constants

/// Double click delay time in ms.
pub var dblclick_time: c_int = 0;

// Animate menus

/// How fast menus are scrolled.
pub var menu_scroll_speed: i8 = 0;

// Animate icon sliding

/// Icon slide animation speed.
pub var icon_slide_speed: i8 = 0;

// Shading animation

pub var shade_speed: i8 = 0;

// Bouncing animation

pub var bounce_appicons_when_urgent: u8 = 0;
pub var raise_appicons_when_bouncing: u8 = 0;
pub var do_not_make_appicons_bounce: u8 = 0;

pub var edge_resistance: c_int = 0;
pub var resize_increment: c_int = 0;
pub var attract: u8 = 0;

/// Size in pixels of the workspace border.
pub var workspace_border_size: c_uint = 0;
/// Where to leave a workspace border.
pub var workspace_border_position: u8 = 0;
/// Single click to launch applications.
pub var single_click: u8 = 0;
/// History of "Run..." dialog.
pub var history_lines: c_int = 0;
/// Cycle only windows on the active head.
pub var cycle_active_head_only: u8 = 0;
/// Cycle all windows from all workspaces.
pub var cycle_all_workspaces: u8 = 0;
/// Ignore minimized windows when cycling.
pub var cycle_ignore_minimized: u8 = 0;
/// Double click on titlebar maximize a window to full screen.
pub var double_click_fullscreen: u8 = 0;
/// Close application menu when mouse (left or right) is clicked outside focus.
pub var close_rootmenu_left_right_click: u8 = 0;
/// Don't close switch panel when shift is released.
pub var strict_windoze_cycle: u8 = 0;
/// Only open the switch panel; don't switch.
pub var panel_only_open: u8 = 0;
/// Size of Mini-Previews in pixels.
pub var minipreview_size: c_int = 0;

// All delays here are in ms. 0 means instant auto-action.

/// Delay after which the clip will be raised when entered.
pub var clip_auto_raise_delay: c_int = 0;
/// Delay after which the clip will be lowered when leaved.
pub var clip_auto_lower_delay: c_int = 0;
/// Delay after which the clip will expand when entered.
pub var clip_auto_expand_delay: c_int = 0;
/// Delay after which the clip will collapse when leaved.
pub var clip_auto_collapse_delay: c_int = 0;

/// Delay after which a keychain is reset, 0 means disabled.
pub var keychain_timeout_delay: c_int = 0;

pub var swtileImage: [*c]c.RImage = null;
pub var swbackImage: [9][*c]c.RImage = @splat(null);

pub var wsmbackTexture: [*c]textures.Texture = null;

pub var show_clip_title: u8 = 0;

/// Let corners execute actions.
pub var hot_corners: u8 = 0;
/// Delay after which the hot corner is triggered.
pub var hot_corner_delay: c_int = 0;
/// Hot corner edge size.
pub var hot_corner_edge: c_int = 0;
/// Action of each corner.
pub var hot_corner_actions: [4][*c]u8 = @splat(null);
/// Show app icons in window list.
pub var window_list_app_icons: u8 = 0;

/// Internal ones.
pub var flags: struct {
    /// Replace existing window manager. Only with USE_ICCCM_WMREPLACE.
    replace: bool = false,
    /// Don't display the dock.
    nodock: bool = false,
    /// Don't display the clip.
    noclip: bool = false,
    /// Disable clip, switch workspaces with dock.
    clip_merged_in_dock: bool = false,
    /// Don't use drawers.
    nodrawer: bool = false,
    /// Whether to wrap appicons when Dock is moved up and down.
    wrap_appicons_in_dock: bool = false,
    /// Don't change the files of the user (-static).
    noupdates: bool = false,
    /// Don't autolaunch apps.
    noautolaunch: bool = false,
    /// Don't restore session.
    norestore: bool = false,
    restarting: u8 = 0,
} = .{};

/// Icon size in switch panel.
pub var switch_panel_icon_size: c_int = 0;
/// Strftime format for screenshot filenames.
pub var screenshot_filename_template: [*c]u8 = null;

// The values

/// Where the size or the position is shown while a window is resized or moved.
pub const geometry = struct {
    pub const line: c_int = 0;
    pub const center: c_int = 1;
    pub const corner: c_int = 2;
    pub const floating: c_int = 3;
    pub const none: c_int = 4;
};

/// What gives a window the focus.
pub const focus = struct {
    pub const click: c_int = 0;
    pub const sloppy: c_int = 2;
};

/// Which window has its colormap installed.
pub const colormaps = struct {
    pub const click: c_int = 0;
    pub const pointer: c_int = 1;
};

/// Where new windows go.
pub const placement = struct {
    pub const manual: c_int = 0;
    pub const cascade: c_int = 1;
    pub const smart: c_int = 2;
    pub const random: c_int = 3;
    pub const auto: c_int = 4;
    pub const center: c_int = 5;
};

/// Where the title is in its bar.
pub const justification = struct {
    pub const center: c_int = 0;
    pub const left: c_int = 1;
    pub const right: c_int = 2;
};

/// How a window becomes an icon.
pub const iconification = struct {
    pub const zoom: c_int = 0;
    pub const twist: c_int = 1;
    pub const flip: c_int = 2;
    pub const none: c_int = 3;
    pub const random: c_int = 4;
};

/// Of animations.
pub const speed = struct {
    pub const ultra_fast: c_int = 0;
    pub const fast: c_int = 1;
    pub const medium: c_int = 2;
    pub const slow: c_int = 3;
    pub const ultra_slow: c_int = 4;
};

/// Where the icons are, one of each pair.
pub const yard = struct {
    pub const vertical: c_int = 1;
    pub const horizontal: c_int = 0;
    pub const top: c_int = 2;
    pub const bottom: c_int = 0;
    pub const right: c_int = 4;
    pub const left: c_int = 0;
};

/// What menus look like.
pub const menus = struct {
    pub const normal: c_int = 0;
    pub const single_texture: c_int = 1;
    pub const flat: c_int = 2;
};

/// What a button or the wheel does on the root window.
pub const root_action = struct {
    pub const none: c_int = 0;
    pub const select_windows: c_int = 1;
    pub const open_applications: c_int = 2;
    pub const open_window_list: c_int = 3;
    pub const switch_workspaces: c_int = 4;
    pub const previous_workspace: c_int = 5;
    pub const next_workspace: c_int = 6;
    pub const switch_windows: c_int = 7;
    pub const previous_window: c_int = 8;
    pub const next_window: c_int = 9;
};

/// Where the name of the workspace is shown.
pub const name_position = struct {
    pub const none: c_int = 0;
    pub const center: c_int = 1;
    pub const top: c_int = 2;
    pub const bottom: c_int = 3;
    pub const top_left: c_int = 4;
    pub const top_right: c_int = 5;
    pub const bottom_left: c_int = 6;
    pub const bottom_right: c_int = 7;
};

/// What title bars look like.
pub const titlebars = struct {
    pub const new: c_int = 0;
    pub const old: c_int = 1;
    pub const next: c_int = 2;
};

/// Where a border around the workspace is left free.
pub const workspace_border = struct {
    pub const none: c_int = 0;
    pub const left_right: c_int = 1;
    pub const top_bottom: c_int = 2;
    pub const all: c_int = 3;
};

/// What happens when a maximized window is dragged.
pub const maximized_drag = struct {
    pub const move: c_int = 0;
    pub const restore: c_int = 1;
    pub const unmaximize: c_int = 2;
    pub const no_move: c_int = 3;
};
