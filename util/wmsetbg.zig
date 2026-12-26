//! Sets the background of the screen, and also those of single workspaces for the window manager.

const std = @import("std");
const common = @import("common.zig");
const helper = @import("wmsetbg/helper.zig");
const settings = @import("wmsetbg/settings.zig");
const show = @import("wmsetbg/show.zig").show;
const Texture = @import("wmsetbg/texture.zig").Texture;
const view_file = @import("wmsetbg/view.zig");
const c = common.c;
const gpa = common.gpa;
const SIG = std.posix.SIG;

const Option = enum { helper, display, style, dither, match, smooth, stretch, update, domain, ignored, color, texture, workspace, version, help };

const names = .{
    .{ "-helper", .helper },
    .{ "-display", .display },
    .{ "-s", .style },
    .{ "--scale", .style },
    .{ "-t", .style },
    .{ "--tile", .style },
    .{ "-e", .style },
    .{ "--center", .style },
    .{ "-a", .style },
    .{ "--maxscale", .style },
    .{ "-f", .style },
    .{ "--fillscale", .style },
    .{ "-d", .dither },
    .{ "--dither", .dither },
    .{ "-m", .match },
    .{ "--match", .match },
    .{ "-S", .smooth },
    .{ "--smooth", .smooth },
    .{ "-u", .update },
    .{ "--update-wmaker", .update },
    .{ "-D", .domain },
    .{ "--update-domain", .domain },
    // Was for screens with a palette; menus may still have it
    .{ "-c", .ignored },
    .{ "--colors", .ignored },
    .{ "-b", .color },
    .{ "--back-color", .color },
    .{ "-p", .texture },
    .{ "--parse", .texture },
    .{ "-w", .workspace },
    .{ "--workspace", .workspace },
    .{ "-v", .version },
    .{ "--version", .version },
    .{ "-h", .help },
    .{ "--help", .help },
} ++ if (has_monitors) .{ .{ "-X", .stretch }, .{ "--xinerama", .stretch } } else .{};

const options: std.StaticStringMap(Option) = .initComptime(names);
const has_monitors = @hasDecl(c, "USE_XINERAMA");

const Request = struct {
    program: [*:0]const u8,
    is_helper: bool = false,
    view: view_file.Options = .{},
    style: [*:0]const u8 = "spixmap",
    color: [*:0]const u8 = "gray20",
    image: ?[*:0]const u8 = null,
    /// Instead of the three before
    texture: ?[*:0]const u8 = null,
    updates: bool = false,
    domain: [*:0]const u8 = "WindowMaker",
    /// All of them if it is below 0
    workspace: c_int = -1,

    fn parse(arguments: []const [*:0]const u8) error{ Told, Done }!Request {
        var request: Request = .{ .program = arguments[0] };
        var i: usize = 1;
        while (i < arguments.len) : (i += 1) {
            const argument = arguments[i];
            const option = options.get(std.mem.span(argument)) orelse {
                if (argument[0] != '-') {
                    request.image = argument;
                    continue;
                }
                _ = c.printf("%s: invalid argument '%s'\n", request.program, argument);
                request.pointToHelp();
                return error.Told;
            };
            const value: [*:0]const u8 = switch (option) {
                .display, .domain, .ignored, .color, .texture, .workspace => value: {
                    i += 1;
                    if (i < arguments.len) break :value arguments[i];
                    common.fatal(@src(), "too few arguments for %s", .{argument});
                    return error.Told;
                },
                else => "",
            };
            switch (option) {
                .helper => request.is_helper = true,
                .display => request.view.display = value,
                .style => request.style = styleOf(argument),
                .dither => request.view.dither = true,
                .match => request.view.dither = false,
                .smooth => request.view.smooth = true,
                .stretch => request.view.stretch = true,
                .update => request.updates = true,
                .domain => {
                    request.updates = true;
                    request.domain = value;
                },
                .ignored => {},
                .color => request.color = value,
                .texture => request.texture = value,
                .workspace => if (c.sscanf(value, "%i", &request.workspace) != 1) {
                    common.fatal(@src(), "bad value for workspace number: \"%s\"", .{value});
                    return error.Told;
                },
                .version => {
                    _ = c.printf("%s (Window Maker %s)\n", request.program, c.VERSION);
                    return error.Done;
                },
                .help => {
                    _ = c.printf("Usage: %s [options] [image]\n", request.program);
                    _ = c.puts(help);
                    return error.Done;
                },
            }
        }
        if (request.image == null and request.texture == null and !request.is_helper) {
            _ = c.printf("%s: you must specify a image file name or a texture\n", request.program);
            request.pointToHelp();
            return error.Told;
        }
        return request;
    }

    fn pointToHelp(request: Request) void {
        _ = c.printf("Try '%s --help' for more information\n", request.program);
    }
};

fn styleOf(argument: [*:0]const u8) [*:0]const u8 {
    const name = std.mem.trimStart(u8, std.mem.span(argument), "-");
    return switch (name[0]) {
        's' => "spixmap",
        't' => "tpixmap",
        'e', 'c' => "cpixmap",
        'a', 'm' => "mpixmap",
        else => "fpixmap",
    };
}

const help =
    \\Sets the workspace background to the specified image or a texture and
    \\optionally update Window Maker configuration
    \\
    \\ -display <display>            display to use
    \\ -d, --dither                  dither image
    \\ -m, --match                   match  colors
    \\ -S, --smooth                  smooth scaled image
    \\
++ (if (has_monitors) " -X, --xinerama                stretch image across Xinerama heads\n" else "") ++
    \\ -b, --back-color <color>      background color
    \\ -t, --tile                    tile   image
    \\ -e, --center                  center image
    \\ -s, --scale                   scale  image (default)
    \\ -a, --maxscale                scale  image and keep aspect ratio
    \\ -f, --fillscale               scale  image to fill screen and keep aspect ratio
    \\ -u, --update-wmaker           update WindowMaker domain database
    \\ -D, --update-domain <domain>  update <domain> database
    \\ -p, --parse <texture>         proplist style texture specification
    \\ -w, --workspace <workspace>   update background for the specified workspace (from 0)
    \\ -v, --version                 show version of wmsetbg and exit
    \\ -h, --help                    show this help and exit
;

pub export fn main(count: c_int, arguments: [*]const [*:0]const u8) c_int {
    // The window manager may ignore some
    for ([_]SIG{ .INT, .TERM, .QUIT, .SEGV, .BUS, .FPE, .ABRT, .HUP, .PIPE, .CHLD }) |signal| {
        std.posix.sigaction(signal, &.{ .handler = .{ .handler = SIG.DFL }, .mask = std.posix.sigemptyset(), .flags = 0 }, null);
    }
    var left = count;
    c.WMInitializeApplication("wmsetbg", &left, @ptrCast(@constCast(arguments)));
    defer c.WMReleaseApplication();

    const request = Request.parse(arguments[0..@intCast(left)]) catch |e| return @intFromBool(e == error.Told);
    handle(request) catch return 1;
    return 0;
}

fn handle(request: Request) error{ Told, Failed }!void {
    const dirs = settings.imageDirs(request.domain);
    var view_options = request.view;
    if (!view_options.smooth) view_options.smooth = settings.wantsSmooth(request.domain);
    const view: view_file.View = try .open(view_options);

    if (request.is_helper) {
        // Not at the cost of the programs
        if (c.nice(15) == -1) common.warning(@src(), "error could not nice process", .{});
        return helper.run(&view, dirs);
    }

    const text = request.texture orelse textureFor(request, dirs);
    const change: settings.Change = .{ .domain = request.domain, .smooth = view_options.smooth };
    const is_for_all = request.workspace < 0;
    if (request.updates and is_for_all) change.forAll(text);
    const texture = Texture.create(&view, dirs, text) orelse return error.Told;
    if (is_for_all) show(&view, texture) else change.forWorkspace(text, request.workspace);
}

fn textureFor(request: Request, dirs: [*:0]const u8) [*:0]const u8 {
    const path = pathOf(request.image.?, dirs);
    defer gpa.free(path);
    // It can also have the quotes that it needs in a texture
    const quoted: ?*c.WMPropList = if (request.color[0] == '"') c.WMCreatePropListFromDescription(request.color) else null;
    const color = quoted orelse c.WMCreatePLString(request.color);
    const list = c.WMCreatePLArray(c.WMCreatePLString(request.style), c.WMCreatePLString(path), color, @as(?*c.WMPropList, null));
    defer c.WMReleasePropList(list);
    return c.WMGetPropListDescription(list, c.False);
}

/// The window manager runs in another folder.
fn pathOf(file: [*:0]const u8, dirs: [*:0]const u8) [:0]u8 {
    if (@as(?[*:0]u8, c.wfindfile(dirs, file))) |found| {
        c.wfree(found);
        return gpa.dupeSentinel(u8, std.mem.span(file), 0) catch common.oom();
    }
    const here = c.getcwd(null, 0);
    defer c.free(here);
    const folder = if (here != null) std.mem.span(here) else "";
    return std.fmt.allocPrintSentinel(gpa, "{s}/{s}", .{ folder, file }, 0) catch common.oom();
}
