//! The levels of windows: those with a higher one are in front of the others. Programs
//! should use levels between desktop and screensaver.

const std = @import("std");

pub const back: c_int = std.math.minInt(c_int) + 1;
pub const desktop: c_int = -1000;
pub const sunken: c_int = -1;
pub const normal: c_int = 0;
pub const floating: c_int = 3;
pub const dock: c_int = 5;
pub const submenu: c_int = 15;
pub const main_menu: c_int = 20;
pub const status: c_int = 21;
pub const fullscreen: c_int = 50;
pub const modal: c_int = 100;
pub const pop_up: c_int = 101;
pub const screensaver: c_int = 1000;
pub const outer_space: c_int = std.math.maxInt(c_int);

/// Of icons.
pub const icons = normal;
