//! The hints of Motif: which functions and decorations a program wants for a window.

const common = @import("common.zig");
const properties = @import("x11/properties.zig");
const windows = @import("window.zig");
const attributes = @import("attributes.zig");

/// What the first number says about the others.
const Given = struct {
    const functions = 1 << 0;
    const decorations = 1 << 1;
};

// The bits for moving windows, for the button of the menu and for the one that
// maximizes are not used here: we always allow the first, and have no such buttons.

const Function = struct {
    const all = 1 << 0;
    const resize = 1 << 1;
    const move = 1 << 2;
    const minimize = 1 << 3;
    const maximize = 1 << 4;
    const close = 1 << 5;
    const others = resize | move | minimize | maximize | close;
};

const Decoration = struct {
    const all = 1 << 0;
    const border = 1 << 1;
    const resize_bar = 1 << 2;
    const title = 1 << 3;
    const menu = 1 << 4;
    const minimize = 1 << 5;
    const maximize = 1 << 6;
    const others = border | resize_bar | title | menu | minimize | maximize;
};

pub fn wMWMCheckClientHints(window: *windows.Window) void {
    const name = properties.wAtom("_MOTIF_WM_HINTS");
    var count: c_int = 0;
    const numbers = properties.wGetNumbers(window.client_win, name, name, 0, &count) orelse return;
    defer common.free(numbers);
    // The fourth is the input mode
    if (count < 4) return;
    const flags = &window.client_flags;
    if (numbers[0] & Given.decorations != 0) setDecorations(flags, numbers[2]);
    if (numbers[0] & Given.functions != 0) setFunctions(flags, numbers[1]);
}

/// Together with other bits the one for all means all but those. All bits at once can
/// only be meant as all, though.
fn exceptWhenAll(bits: c_long, others: c_long) c_long {
    const named = bits & others;
    return if (bits & 1 == 0 or named == 0 or named == others) bits else others & ~bits;
}

pub const Parts = struct { border: bool = true, titlebar: bool = true, resizebar: bool = true };

/// Of the frame, for a window that we do not manage yet.
pub fn wantedParts(client: common.c.Window) Parts {
    const name = properties.wAtom("_MOTIF_WM_HINTS");
    const numbers = properties.wGetNumbers(client, name, name, 4, null) orelse return .{};
    defer common.free(numbers);
    if (numbers[0] & Given.decorations == 0) return .{};
    var flags: attributes.Attributes = .{};
    setDecorations(&flags, numbers[2]);
    return .{ .border = !flags.no_border, .titlebar = !flags.no_titlebar, .resizebar = !flags.no_resizebar };
}

fn setDecorations(flags: *attributes.Attributes, numbers: c_long) void {
    const wanted = exceptWhenAll(numbers, Decoration.others);
    const all = wanted & Decoration.all != 0;
    const title = all or wanted & Decoration.title != 0;
    const minimize = all or wanted & Decoration.minimize != 0;
    flags.no_border = !(all or wanted & Decoration.border != 0);
    flags.no_resizebar = !(all or wanted & Decoration.resize_bar != 0);
    flags.no_titlebar = !title;
    flags.no_close_button = !title;
    flags.no_miniaturize_button = !minimize;
    // What has a decoration also has the function
    if (title) flags.no_closable = false;
    if (minimize) flags.no_miniaturizable = false;
    if (all) flags.no_resizable = false;
}

fn setFunctions(flags: *attributes.Attributes, numbers: c_long) void {
    var wanted = exceptWhenAll(numbers, Function.others);
    // What must not change its size cannot be maximized
    if (numbers & Function.resize != 0) wanted &= ~@as(c_long, Function.maximize);
    const all = wanted & Function.all != 0;
    flags.no_closable = !(all or wanted & Function.close != 0);
    flags.no_miniaturizable = !(all or wanted & Function.minimize != 0);
    // And what can be maximized can change its size
    flags.no_resizable = !(all or wanted & (Function.resize | Function.maximize) != 0);
}
