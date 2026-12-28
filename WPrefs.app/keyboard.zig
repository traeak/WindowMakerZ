//! What the keys of the keyboard mean.

const common = @import("common.zig");
const c = common.c;

/// The symbol of a key while so many modifiers of its own change it. XKeycodeToKeysym() is deprecated.
pub fn symbolOf(display: *c.Display, code: c.KeyCode, level: usize) c.KeySym {
    var first: c_int = 0;
    var last: c_int = 0;
    _ = c.XDisplayKeycodes(display, &first, &last);
    if (code < first or code > last) return c.NoSymbol;
    var count: c_int = 0;
    const symbols = c.XGetKeyboardMapping(display, code, 1, &count) orelse return c.NoSymbol;
    defer _ = c.XFree(symbols);
    return if (level < count) symbols[level] else c.NoSymbol;
}
