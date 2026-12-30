//! What programs of GNUstep agree upon with the window manager.

const c = @import("common.zig").c;

/// What a program of GNUstep wants for a window.
pub const Attributes = extern struct {
    /// See given.
    flags: c.CARD32,
    window_style: c.CARD32,
    window_level: c.CARD32,
    reserved: c.CARD32,
    miniaturize_pixmap: c.Pixmap,
    close_pixmap: c.Pixmap,
    miniaturize_mask: c.Pixmap,
    close_mask: c.Pixmap,
    /// See extra.
    extra_flags: c.CARD32,
};

pub const atoms = struct {
    pub const attributes = "_GNUSTEP_WM_ATTR";
    pub const miniaturize = "_GNUSTEP_WM_MINIATURIZE_WINDOW";
    pub const titlebar_state = "_GNUSTEP_TITLEBAR_STATE";
};

/// Which fields of the attributes are used.
pub const given = struct {
    pub const window_style: c_int = 1 << 0;
    pub const window_level: c_int = 1 << 1;
    pub const miniaturize_pixmap: c_int = 1 << 3;
    pub const close_pixmap: c_int = 1 << 4;
    pub const miniaturize_mask: c_int = 1 << 5;
    pub const close_mask: c_int = 1 << 6;
    pub const extra_flags: c_int = 1 << 7;
};

/// Extra flags of the attributes.
pub const extra = struct {
    pub const document_edited: c_int = 1 << 0;
    pub const no_application_icon: c_int = 1 << 5;
};

/// What a window has, as flags.
pub const style = struct {
    pub const borderless: c_int = 0;
    pub const titled: c_int = 1 << 0;
    pub const closable: c_int = 1 << 1;
    pub const miniaturizable: c_int = 1 << 2;
    pub const resizable: c_int = 1 << 3;
};

/// Levels of windows as programs know them. We have others, see windowlevels.zig.
pub const level = struct {
    pub const submenu: c_int = 3;
    pub const main_menu: c_int = 20;
};

/// The state of a title bar that a program wants.
pub const titlebar = struct {
    pub const key: c_int = 0;
    pub const normal: c_int = 1;
    pub const main: c_int = 2;
};

/// What a program asks for with a message.
pub const request = struct {
    pub const hide_other_applications: c_int = 10;
    pub const hide_application: c_int = 12;
};
