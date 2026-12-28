//! Where the files of the user are.

const std = @import("std");
const paths = @import("base").paths;
const span = std.mem.span;

/// Do not free it.
export fn wuserconfigpath() [*:0]const u8 {
    return paths.userConfig();
}

/// Do not free it.
export fn wuserstatepath() [*:0]const u8 {
    return paths.userState();
}

/// Free it.
export fn wdefaultspathfordomain(domain: [*:0]const u8) [*:0]u8 {
    return paths.ofDomain(span(domain));
}

/// The settings of the system. Free it.
export fn wglobaldefaultspathfordomain(domain: [*:0]const u8) [*:0]u8 {
    return paths.ofGlobalDomain(span(domain));
}

/// Creates the directory of a file. A path that ends in a slash is a directory
/// itself. Refuses to create anything outside of our directories.
///
/// Returns 1 on success, 0 on failure
export fn wmkdirhier(path: [*:0]const u8) c_int {
    return @intFromBool(paths.createDirectoryOf(span(path)));
}

/// Removes a directory with everything in it. Refuses to remove anything
/// outside of our directories.
///
/// Returns 1 on success, 0 on failure
export fn wrmdirhier(path: [*:0]const u8) c_int {
    return @intFromBool(paths.removeDirectory(span(path)));
}
