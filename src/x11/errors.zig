//! What the server could not do, and what happens when it is gone.

const std = @import("std");
const common = @import("../common.zig");
const display_zig = @import("display.zig");
const main = @import("../main.zig");
const c = common.c;
const tr = common.tr;

/// From here on the window manager ends when the server does.
pub fn wHandleLostServer() void {
    _ = c.XSetIOErrorHandler(serverIsGone);
}

fn serverIsGone(_: ?*c.Display) callconv(.c) c_int {
    display_zig.dpy = null;
    main.Exit(0);
    return 0;
}

/// From here on errors are only shown.
pub fn wReportErrors() void {
    _ = c.XSetErrorHandler(report);
}

fn report(display: ?*c.Display, failed: [*c]c.XErrorEvent) callconv(.c) c_int {
    const failure = failed.*;
    if (isExpected(failure)) return 0;

    var reason: [256]u8 = undefined;
    _ = c.XGetErrorText(display, failure.error_code, &reason, reason.len);
    var buffer: [512]u8 = undefined;
    const request = if (failure.request_code < request_names.len) request_names[failure.request_code] else "";
    const text = std.fmt.bufPrintSentinel(
        &buffer,
        "{s}\n\tRequest code: {d}{s}{s}\n\tRequest minor code: {d}\n\tResource ID: 0x{x}\n\tError serial: {d}\n",
        .{ std.mem.sliceTo(&reason, 0), failure.request_code, if (request.len > 0) " " else "", request, failure.minor_code, failure.resourceid, failure.serial },
        0,
    ) catch return -1;
    common.warning(@src(), tr("internal X error: %s"), .{text.ptr});
    return -1;
}

/// Windows of programs may be gone before we have noticed it.
fn isExpected(failure: c.XErrorEvent) bool {
    if (failure.resourceid == c.None) return false;
    return switch (failure.error_code) {
        c.BadWindow => true,
        c.BadDrawable => failure.request_code == c.X_GetGeometry,
        c.BadMatch => failure.request_code == c.X_SetInputFocus,
        else => false,
    } or failure.request_code == c.X_InstallColormap;
}

var something_failed = false;
var usual: c.XErrorHandler = null;

/// Finds out whether something works. Errors are not shown until wHaveErrors().
pub fn wExpectErrors() void {
    something_failed = false;
    usual = c.XSetErrorHandler(remember);
}

pub fn wHaveErrors() c.Bool {
    _ = c.XSync(display_zig.dpy, c.False);
    _ = c.XSetErrorHandler(usual);
    return @intFromBool(something_failed);
}

fn remember(_: ?*c.Display, _: [*c]c.XErrorEvent) callconv(.c) c_int {
    something_failed = true;
    return -1;
}

const request_names = [_][]const u8{
    "",
    "X_CreateWindow",
    "X_ChangeWindowAttributes",
    "X_GetWindowAttributes",
    "X_DestroyWindow",
    "X_DestroySubwindows",
    "X_ChangeSaveSet",
    "X_ReparentWindow",
    "X_MapWindow",
    "X_MapSubwindows",
    "X_UnmapWindow",
    "X_UnmapSubwindows",
    "X_ConfigureWindow",
    "X_CirculateWindow",
    "X_GetGeometry",
    "X_QueryTree",
    "X_InternAtom",
    "X_GetAtomName",
    "X_ChangeProperty",
    "X_DeleteProperty",
    "X_GetProperty",
    "X_ListProperties",
    "X_SetSelectionOwner",
    "X_GetSelectionOwner",
    "X_ConvertSelection",
    "X_SendEvent",
    "X_GrabPointer",
    "X_UngrabPointer",
    "X_GrabButton",
    "X_UngrabButton",
    "X_ChangeActivePointerGrab",
    "X_GrabKeyboard",
    "X_UngrabKeyboard",
    "X_GrabKey",
    "X_UngrabKey",
    "X_AllowEvents",
    "X_GrabServer",
    "X_UngrabServer",
    "X_QueryPointer",
    "X_GetMotionEvents",
    "X_TranslateCoords",
    "X_WarpPointer",
    "X_SetInputFocus",
    "X_GetInputFocus",
    "X_QueryKeymap",
    "X_OpenFont",
    "X_CloseFont",
    "X_QueryFont",
    "X_QueryTextExtents",
    "X_ListFonts",
    "X_ListFontsWithInfo",
    "X_SetFontPath",
    "X_GetFontPath",
    "X_CreatePixmap",
    "X_FreePixmap",
    "X_CreateGC",
    "X_ChangeGC",
    "X_CopyGC",
    "X_SetDashes",
    "X_SetClipRectangles",
    "X_FreeGC",
    "X_ClearArea",
    "X_CopyArea",
    "X_CopyPlane",
    "X_PolyPoint",
    "X_PolyLine",
    "X_PolySegment",
    "X_PolyRectangle",
    "X_PolyArc",
    "X_FillPoly",
    "X_PolyFillRectangle",
    "X_PolyFillArc",
    "X_PutImage",
    "X_GetImage",
    "X_PolyText8",
    "X_PolyText16",
    "X_ImageText8",
    "X_ImageText16",
    "X_CreateColormap",
    "X_FreeColormap",
    "X_CopyColormapAndFree",
    "X_InstallColormap",
    "X_UninstallColormap",
    "X_ListInstalledColormaps",
    "X_AllocColor",
    "X_AllocNamedColor",
    "X_AllocColorCells",
    "X_AllocColorPlanes",
    "X_FreeColors",
    "X_StoreColors",
    "X_StoreNamedColor",
    "X_QueryColors",
    "X_LookupColor",
    "X_CreateCursor",
    "X_CreateGlyphCursor",
    "X_FreeCursor",
    "X_RecolorCursor",
    "X_QueryBestSize",
    "X_QueryExtension",
    "X_ListExtensions",
    "X_ChangeKeyboardMapping",
    "X_GetKeyboardMapping",
    "X_ChangeKeyboardControl",
    "X_GetKeyboardControl",
    "X_Bell",
    "X_ChangePointerControl",
    "X_GetPointerControl",
    "X_SetScreenSaver",
    "X_GetScreenSaver",
    "X_ChangeHosts",
    "X_ListHosts",
    "X_SetAccessControl",
    "X_SetCloseDownMode",
    "X_KillClient",
    "X_RotateProperties",
    "X_ForceScreenSaver",
    "X_SetPointerMapping",
    "X_GetPointerMapping",
    "X_SetModifierMapping",
    "X_GetModifierMapping",
};
