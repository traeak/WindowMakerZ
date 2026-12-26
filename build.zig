//! Builds the existing C sources of Window Maker, so that they can be replaced
//! by Zig one file at a time. Targets glibc Linux. See BUILDING.md.

const std = @import("std");
const Build = std.Build;
const LazyPath = Build.LazyPath;
const Module = Build.Module;

const base_flags = [_][]const u8{
    "-std=gnu23",
    "-DHAVE_CONFIG_H",
    "-DNDEBUG",
    "-D_XOPEN_SOURCE=700",
    "-D_GNU_SOURCE",
    "-Wall",
    "-Wextra",
    "-Wno-sign-compare",
    "-Wno-deprecated",
    "-Wno-deprecated-declarations",
};

const Context = struct {
    b: *Build,
    target: Build.ResolvedTarget,
    optimize: std.builtin.Optimize,
    sanitize_c: std.zig.SanitizeC,
    gen: LazyPath,

    /// The directories in `first` are searched first: both src/ and WINGs/ have
    /// a header named wconfig.h.
    fn module(cx: Context, first: []const LazyPath) *Module {
        const m = cx.b.createModule(.{
            .target = cx.target,
            .optimize = cx.optimize,
            .link_libc = true,
            .sanitize_c = cx.sanitize_c,
        });
        for (first) |dir| m.addIncludePath(dir);
        m.addIncludePath(cx.gen);
        m.addIncludePath(cx.gen.path(cx.b, "wraster"));
        m.addIncludePath(cx.b.path("WINGs"));
        return m;
    }

    fn library(cx: Context, name: []const u8, m: *Module) *Build.Step.Compile {
        return cx.b.addLibrary(.{ .name = name, .root_module = m });
    }
};

/// The module c of the utilities.
fn utilityHeaders(b: *Build, cx: Context, path: []const u8) *Module {
    const headers = b.addTranslateC(.{ .root_source_file = b.path(path), .target = cx.target, .optimize = cx.optimize });
    for ([_]LazyPath{ cx.gen.path(b, "src"), cx.gen, cx.gen.path(b, "wraster"), b.path("WINGs") }) |dir| headers.addIncludePath(dir);
    headers.defineCMacro("_GNU_SOURCE", "1");
    headers.linkSystemLibrary("pango", .{ .use_pkg_config = .force });
    return headers.createModule();
}

fn sources(m: *Module, b: *Build, dir: []const u8, files: []const []const u8, extra: []const []const u8) void {
    m.addCSourceFiles(.{
        .root = b.path(dir),
        .files = files,
        .flags = std.mem.concat(b.allocator, []const u8, &.{ &base_flags, extra }) catch @panic("OOM"),
    });
}

fn pkg(m: *Module, names: []const []const u8) void {
    for (names) |name| m.linkSystemLibrary(name, .{ .use_pkg_config = .force });
}

fn words(b: *Build, argv: []const []const u8) []const []const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    var it = std.mem.tokenizeAny(u8, b.run(argv), " \n");
    while (it.next()) |word| list.append(b.allocator, word) catch @panic("OOM");
    return list.items;
}

/// Runs a template through sed, replacing each key by a path below the prefix.
fn substitute(b: *Build, input: LazyPath, name: []const u8, keys: []const [2][]const u8) LazyPath {
    const run = b.addSystemCommand(&.{"sed"});
    substituteArgs(run, keys);
    run.addFileArg(input);
    return run.captureStdOut(.{ .basename = name });
}

fn substituteArgs(run: *Build.Step.Run, keys: []const [2][]const u8) void {
    for (keys) |key| {
        run.addArg("-e");
        run.addDirectoryArg2(
            .{ .relative = .{ .base = .deployed_prefix, .sub_path = key[1] } },
            .{ .prefix = run.step.owner.fmt("s|{s}|", .{key[0]}), .suffix = "|g", .make_absolute = true },
        );
    }
}

/// Same as the `replace-ac-keywords.sh --filter` rules of the Makefiles.
fn filterKeywords(b: *Build, config_h: LazyPath, keys: []const []const u8, input: LazyPath, name: []const u8) LazyPath {
    const run = b.addSystemCommand(&.{"sh"});
    run.addFileArg(b.path("script/replace-ac-keywords.sh"));
    run.addArg("--header");
    run.addFileArg(config_h);
    for (keys) |key| run.addArgs(&.{ "--filter", key });
    run.addArg("-o");
    const out = run.addOutputFileArg(name);
    run.addFileArg(input);
    return out;
}

pub fn build(b: *Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const sanitize = b.option(bool, "sanitize-c", "Trap undefined behaviour in the C code (default: false)") orelse false;
    const formats = .{
        .{ "jxl", "USE_JXL", "libjxl" },
        .{ "webp", "USE_WEBP", "libwebp" },
    };

    var config_tail: []const u8 = "";
    var enabled: [formats.len]bool = undefined;
    inline for (formats, 0..) |f, i| {
        enabled[i] = b.option(bool, f[0], "Support " ++ f[0] ++ " images (default: true)") orelse true;
        if (enabled[i]) config_tail = b.fmt("{s}#define {s} 1\n", .{ config_tail, f[1] });
    }

    const nls = b.option(bool, "nls", "Install translations; needs msgfmt (default: true)") orelse true;
    if (nls) config_tail = b.fmt("{s}#define I18N 1\n", .{config_tail});

    const wmreplace = b.option(bool, "wmreplace", "Hand over to and take over from other window managers, with --replace (default: false)") orelse false;
    if (wmreplace) config_tail = b.fmt("{s}#define USE_ICCCM_WMREPLACE 1\n", .{config_tail});

    const usermenu = b.option(bool, "usermenu", "Menus of your own for programs (default: false)") orelse false;
    if (usermenu) config_tail = b.fmt("{s}#define USER_MENU 1\n", .{config_tail});

    const modelock = b.option(bool, "modelock", "Keyboard layout per window, with a button (default: false)") orelse false;
    if (modelock) config_tail = b.fmt("{s}#define XKB_MODELOCK 1\n", .{config_tail});

    // Generated headers
    const prefix_key = [_][2][]const u8{.{ "@prefix@", "" }};
    const config_run = b.addSystemCommand(&.{ "sh", "-c", "cat \"$1\"; printf %s \"$2\"", "sh" });
    config_run.addFileArg(b.path("build/config-linux.h.in"));
    config_run.addArg(config_tail);
    const config_h = config_run.captureStdOut(.{ .basename = "config.h" });

    const headers = b.addWriteFiles();
    _ = headers.addCopyFile(config_h, "config.h");
    _ = headers.addCopyFile(substitute(b, b.path("build/config-paths.h.in"), "config-paths.h", &prefix_key), "config-paths.h");
    _ = headers.addCopyFile(b.path("src/wconfig.h.in"), "src/wconfig.h");
    _ = headers.addCopyFile(filterKeywords(b, config_h, &.{"USE_PANGO"}, b.path("WINGs/WINGs/WINGsP.h.in"), "WINGsP.h"), "WINGs/WINGsP.h");
    _ = headers.addCopyFile(b.path("wrlib/wraster.h"), "wraster/wraster.h");

    const cx: Context = .{
        .b = b,
        .target = target,
        .optimize = optimize,
        .sanitize_c = if (sanitize) .full else .off,
        .gen = headers.getDirectory(),
    };

    const config_c = b.addTranslateC(.{
        .root_source_file = headers.getDirectory().path(b, "config.h"),
        .target = target,
        .optimize = optimize,
    }).createModule();

    // Libraries
    const image_m = b.createModule(.{ .root_source_file = b.path("lib/image.zig"), .target = target, .optimize = optimize, .link_libc = true });
    const wraster_m = cx.module(&.{});
    wraster_m.root_source_file = b.path("wrlib/wraster.zig");
    wraster_m.addImport("config", config_c);
    wraster_m.addImport("image", image_m);
    const wraster_c = b.addTranslateC(.{ .root_source_file = b.path("wrlib/x11_c.h"), .target = target, .optimize = optimize });
    wraster_c.addIncludePath(b.path("wrlib"));
    wraster_c.linkSystemLibrary("x11", .{ .use_pkg_config = .force });
    wraster_m.addImport("x11_c", wraster_c.createModule());
    const formats_c = b.addTranslateC(.{ .root_source_file = b.path("wrlib/formats_c.h"), .target = target, .optimize = optimize });
    for ([_][]const u8{ "libpng", "libjpeg" }) |lib| formats_c.linkSystemLibrary(lib, .{ .use_pkg_config = .force });
    wraster_m.addImport("formats_c", formats_c.createModule());
    sources(wraster_m, b, "wrlib", &.{"guard.c"}, &.{});
    inline for (formats, 0..) |f, i| {
        if (enabled[i]) {
            formats_c.defineCMacro(f[1], "1");
            formats_c.linkSystemLibrary(f[2], .{ .use_pkg_config = .force });
            pkg(wraster_m, &.{f[2]});
        }
    }
    pkg(wraster_m, &.{ "libpng", "libjpeg", "x11" });
    const wraster = cx.library("wraster", wraster_m);

    const cast_m = b.createModule(.{ .root_source_file = b.path("lib/cast.zig"), .target = target, .optimize = optimize });
    const wutil_m = cx.module(&.{});
    wutil_m.root_source_file = b.path("WINGs/wutil.zig");
    wutil_m.addImport("cast", cast_m);
    wutil_m.addImport("config", config_c);
    wutil_m.addIncludePath(b.path("WINGs/WINGs"));
    wutil_m.addIncludePath(cx.gen.path(b, "WINGs"));
    pkg(wutil_m, &.{ "x11", "pango" }); // pango is for the headers only
    const wutil = cx.library("WUtil", wutil_m);

    const wings_m = cx.module(&.{});
    wings_m.addIncludePath(b.path("WINGs/WINGs"));
    wings_m.addIncludePath(cx.gen.path(b, "WINGs"));
    wings_m.addIncludePath(b.path("src"));
    sources(wings_m, b, "WINGs", &wings_sources, &.{});
    pkg(wings_m, &.{ "x11", "xext", "xft", "fontconfig", "pangoxft" });
    wings_m.linkLibrary(wutil);
    wings_m.linkLibrary(wraster);
    const wings = cx.library("WINGs", wings_m);

    const wmlib_m = cx.module(&.{});
    sources(wmlib_m, b, "wmlib", &wmlib_sources, &.{});
    pkg(wmlib_m, &.{"x11"});
    b.installArtifact(cx.library("WMaker", wmlib_m));

    // Has no X library, so that nothing of X can get into it
    const text_c = b.addTranslateC(.{ .root_source_file = b.path("render/text_c.h"), .target = target, .optimize = optimize });
    const render_m = b.createModule(.{ .root_source_file = b.path("render/render.zig"), .target = target, .optimize = optimize, .link_libc = true });
    for ([_][]const u8{ "pangoft2", "freetype2", "fontconfig" }) |name| {
        text_c.linkSystemLibrary(name, .{ .use_pkg_config = .force });
    }
    pkg(render_m, &.{ "pangoft2", "freetype2", "fontconfig" });
    render_m.addImport("text_c", text_c.createModule());
    render_m.addImport("image", image_m);

    const fontsettings_m = b.createModule(.{ .root_source_file = b.path("lib/fontsettings.zig"), .target = target, .optimize = optimize });
    fontsettings_m.addImport("render", render_m);

    // The same goes for the widgets of the dialogs
    const ui_m = b.createModule(.{ .root_source_file = b.path("ui/ui.zig"), .target = target, .optimize = optimize, .link_libc = true });
    ui_m.addImport("render", render_m);

    // The window manager
    const wm_headers = b.addTranslateC(.{
        .root_source_file = b.path("src/wm.h"),
        .target = target,
        .optimize = optimize,
    });
    for ([_]LazyPath{ cx.gen.path(b, "src"), b.path("src"), cx.gen, cx.gen.path(b, "wraster"), b.path("WINGs") }) |dir| {
        wm_headers.addIncludePath(dir);
    }
    wm_headers.defineCMacro("HAVE_CONFIG_H", "1");
    wm_headers.defineCMacro("_GNU_SOURCE", "1");
    for ([_][]const u8{ "pango", "x11-xcb", "xrender", "fontconfig" }) |name| wm_headers.linkSystemLibrary(name, .{ .use_pkg_config = .force });
    const wm_c = wm_headers.createModule();

    const wmaker_m = cx.module(&.{ cx.gen.path(b, "src"), b.path("src") });
    wmaker_m.root_source_file = b.path("src/wmaker.zig");
    wmaker_m.addImport("c", wm_c);
    wmaker_m.addImport("cast", cast_m);
    wmaker_m.addImport("render", render_m);
    wmaker_m.addImport("ui", ui_m);
    wmaker_m.addImport("fontsettings", fontsettings_m);
    pkg(wmaker_m, &.{ "x11", "x11-xcb", "xcb", "xcb-res", "xext", "xrandr", "xinerama", "xrender", "fontconfig", "pango" });
    wmaker_m.linkLibrary(wings);
    wmaker_m.linkLibrary(wutil);
    wmaker_m.linkLibrary(wraster);
    const wmaker = b.addExecutable(.{ .name = "wmaker", .root_module = wmaker_m });
    b.installArtifact(wmaker);

    // WPrefs
    const wprefs_m = cx.module(&.{});
    sources(wprefs_m, b, "WPrefs.app", &wprefs_sources, &.{"-DBUILDING_WPREFS"});
    pkg(wprefs_m, &.{ "x11", "xext", "fontconfig", "pango" });
    // The sections that are written in Zig
    const sections_m = cx.module(&.{});
    sections_m.root_source_file = b.path("WPrefs.app/wprefs.zig");
    sections_m.addImport("c", utilityHeaders(b, cx, "WPrefs.app/headers.h"));
    sections_m.addImport("render", render_m);
    sections_m.addImport("ui", ui_m);
    sections_m.addImport("fontsettings", fontsettings_m);
    pkg(sections_m, &.{ "x11", "xrender", "fontconfig" });
    wprefs_m.linkLibrary(cx.library("Sections", sections_m));
    wprefs_m.linkLibrary(wings);
    wprefs_m.linkLibrary(wutil);
    wprefs_m.linkLibrary(wraster);
    b.installArtifact(b.addExecutable(.{ .name = "WPrefs", .root_module = wprefs_m }));

    // Command line utilities
    const util_c = utilityHeaders(b, cx, "util/util.h");
    for (utilities) |u| {
        const m = cx.module(&.{});
        m.root_source_file = b.path(u.root);
        m.addImport("c", if (u.headers) |path| utilityHeaders(b, cx, path) else util_c);
        pkg(m, u.libs);
        if (u.wings) {
            m.linkLibrary(wings);
            m.linkLibrary(wraster);
        }
        m.linkLibrary(wutil);
        b.installArtifact(b.addExecutable(.{ .name = u.name, .root_module = m }));
    }

    installData(b);
    installManPages(b, config_h);
    if (nls) installTranslations(b);
    b.installFile("wmlib/WMaker.h", "include/WMaker.h");

    // Unit tests
    const structs_m = b.createModule(.{
        .root_source_file = b.path("test/structs.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "c", .module = wm_c }},
    });
    for ([_]LazyPath{ cx.gen.path(b, "src"), b.path("src"), cx.gen, cx.gen.path(b, "wraster"), b.path("WINGs") }) |dir| {
        structs_m.addIncludePath(dir);
    }
    sources(structs_m, b, "test", &.{"structs.c"}, &.{});
    pkg(structs_m, &.{ "x11", "pango" });
    const test_step = b.step("test", "Run the unit tests");
    test_step.dependOn(&wmaker.step);
    const freespace_m = b.createModule(.{ .root_source_file = b.path("src/freespace.zig"), .target = target, .optimize = optimize });
    const heads_m = b.createModule(.{
        .root_source_file = b.path("src/heads.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "c", .module = wm_c }},
    });
    const stack_m = b.createModule(.{
        .root_source_file = b.path("src/stack.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "c", .module = wm_c }},
    });
    const iconchoice_m = b.createModule(.{ .root_source_file = b.path("src/iconchoice.zig"), .target = target, .optimize = optimize });
    const resistance_m = b.createModule(.{ .root_source_file = b.path("src/resistance.zig"), .target = target, .optimize = optimize });
    const directions_m = b.createModule(.{
        .root_source_file = b.path("src/directions.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "c", .module = wm_c }},
    });
    const classname_m = b.createModule(.{ .root_source_file = b.path("src/classname.zig"), .target = target, .optimize = optimize });
    const corners_m = b.createModule(.{ .root_source_file = b.path("src/corners.zig"), .target = target, .optimize = optimize });
    const shorten_m = b.createModule(.{ .root_source_file = b.path("src/shorten.zig"), .target = target, .optimize = optimize });
    const windowsize_m = b.createModule(.{ .root_source_file = b.path("src/windowsize.zig"), .target = target, .optimize = optimize });
    const processes_m = b.createModule(.{ .root_source_file = b.path("src/processes.zig"), .target = target, .optimize = optimize, .link_libc = true });
    const util_m = b.createModule(.{
        .root_source_file = b.path("util/tests.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "c", .module = util_c }},
    });
    util_m.linkLibrary(wutil);
    const autostart_m = b.createModule(.{ .root_source_file = b.path("WPrefs.app/autostart.zig"), .target = target, .optimize = optimize, .link_libc = true });
    const slots_m = b.createModule(.{ .root_source_file = b.path("src/slots.zig"), .target = target, .optimize = optimize });
    for ([_]*Module{ util_m, autostart_m, processes_m, slots_m, windowsize_m, structs_m, wutil_m, wraster_m, cast_m, image_m, render_m, ui_m, freespace_m, heads_m, stack_m, directions_m, iconchoice_m, resistance_m, classname_m, corners_m, shorten_m }) |m| {
        test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = m })).step);
    }

    // Smoke test: drives the window manager as an X client inside Xvfb
    const smoke_c = b.addTranslateC(.{
        .root_source_file = b.path("test/smoke_c.h"),
        .target = target,
        .optimize = optimize,
    });
    const smoke_m = b.createModule(.{
        .root_source_file = b.path("test/smoke.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "c", .module = smoke_c.createModule() }},
    });
    pkg(smoke_m, &.{ "xcb", "xcb-xtest" });
    const smoke = b.addExecutable(.{ .name = "wmaker-smoke", .root_module = smoke_m });
    const install_smoke = b.addInstallArtifact(smoke, .{ .dest_dir = .{ .override = .{ .custom = "libexec" } } });
    const run_smoke = b.addRunArtifact(smoke);
    run_smoke.has_side_effects = true;
    run_smoke.addDirectoryArg2(.{ .relative = .{ .base = .install_prefix, .sub_path = "bin/wmaker" } }, .{ .make_absolute = true });
    run_smoke.addDirectoryArg2(b.tmpPath(), .{ .make_absolute = true });
    run_smoke.step.dependOn(b.getInstallStep());
    const smoke_step = b.step("smoke", "Run the window manager smoke test in Xvfb");
    smoke_step.dependOn(&run_smoke.step);
    smoke_step.dependOn(&install_smoke.step);

    // Every option in the output of --help has to be in the man page
    for ([_][]const u8{ "wmaker", "WPrefs" } ++ utility_names) |name| {
        const check = b.addSystemCommand(&.{"sh"});
        check.addFileArg(b.path("script/check-cmdline-options-doc.sh"));
        check.has_side_effects = true;
        check.addArg("--program");
        check.addDirectoryArg2(.{ .relative = .{ .base = .install_prefix, .sub_path = b.fmt("bin/{s}", .{name}) } }, .{ .make_absolute = true });
        check.addArg("--man-page");
        check.addDirectoryArg2(.{ .relative = .{ .base = .install_prefix, .sub_path = b.fmt("share/man/man1/{s}.1", .{name}) } }, .{ .make_absolute = true });
        check.step.dependOn(b.getInstallStep());
        smoke_step.dependOn(&check.step);
    }
}

fn installManPages(b: *Build, config_h: LazyPath) void {
    const install = b.getInstallStep();
    for (man_pages) |page| {
        b.installFile(b.fmt("doc/{s}", .{page}), b.fmt("share/man/man1/{s}", .{page}));
    }
    for ([_][]const u8{ "cs", "ru", "sk" }) |language| {
        for (translated_man_pages) |page| {
            b.installFile(b.fmt("doc/{s}/{s}", .{ language, page }), b.fmt("share/man/{s}/man1/{s}", .{ language, page }));
        }
    }
    const wmaker = substitute(b, b.path("doc/wmaker.in"), "wmaker.in", &.{
        .{ "@pkgdatadir@", "share/WindowMaker" },
        .{ "@pkgconfdir@", "etc/WindowMaker" },
    });
    inline for (.{ .{ "wmaker.1", wmaker }, .{ "wmsetbg.1", b.path("doc/wmsetbg.in") } }) |page| {
        const out = filterKeywords(b, config_h, &.{ "USE_ICCCM_WMREPLACE", "USE_XINERAMA" }, page[1], page[0]);
        install.dependOn(&b.addInstallFile(out, "share/man/man1/" ++ page[0]).step);
    }
}

fn installTranslations(b: *Build) void {
    for (translations) |t| {
        var languages = std.mem.tokenizeScalar(u8, t.languages, ' ');
        while (languages.next()) |language| {
            const run = b.addSystemCommand(&.{ "msgfmt", "-c", "-o" });
            const mo = run.addOutputFileArg(b.fmt("{s}.mo", .{t.domain}));
            run.addFileArg(b.path(b.fmt("{s}/{s}.po", .{ t.dir, language })));
            b.getInstallStep().dependOn(&b.addInstallFile(
                mo,
                b.fmt("share/locale/{s}/LC_MESSAGES/{s}.mo", .{ language, t.domain }),
            ).step);
        }
    }
}

fn installData(b: *Build) void {
    const install = b.getInstallStep();
    const data = "share/WindowMaker/";
    inline for (.{ "Backgrounds", "Icons", "Pixmaps", "Styles", "Themes" }) |dir| {
        b.installDirectory(.{
            .source_dir = b.path("WindowMaker/" ++ dir),
            .install_dir = .prefix,
            .install_subdir = data ++ dir,
            .exclude_extensions = &.{"Makefile.am"},
        });
    }
    b.installFile("WPrefs.app/WPrefs.png", "share/WPrefs/WPrefs.png");
    b.installFile("WINGs/Resources/Images.png", "share/WINGs/Images.png");
    b.installFile("WINGs/Resources/defaultIcon.png", "share/WINGs/defaultIcon.png");

    b.installDirectory(.{
        .source_dir = b.path("WPrefs.app/images"),
        .install_dir = .prefix,
        .install_subdir = "share/WPrefs/images",
        .include_extensions = &.{".png"},
    });
    const desktop = substitute(b, b.path("WPrefs.app/WPrefs.desktop.in"), "WPrefs.desktop", &.{
        .{ "#wprefs_bindir#", "bin" },
        .{ "#wprefs_datadir#", "share/WPrefs" },
    });
    install.dependOn(&b.addInstallFile(desktop, "share/applications/WPrefs.desktop").step);

    const menu_keys = [_][2][]const u8{ .{ "#wprefs#", "bin/WPrefs" }, .{ "#wmdatadir#", "share/WindowMaker" } };
    for (generated_menus) |name| {
        const out = substitute(b, b.path(b.fmt("WindowMaker/{s}.in", .{name})), name, &menu_keys);
        install.dependOn(&b.addInstallFile(out, b.fmt("{s}{s}", .{ data, name })).step);
    }
    for (plain_data) |name| b.installFile(b.fmt("WindowMaker/{s}", .{name}), b.fmt("{s}{s}", .{ data, name }));

    // Run by wmaker to set up the home directory of a new user
    const inst = b.addSystemCommand(&.{ "sh", "-c", "out=$1; shift; sed \"$@\" > \"$out\" && chmod 755 \"$out\"", "sh" });
    const inst_out = inst.addOutputFileArg("wmaker.inst");
    inst.addArgs(&.{ "-e", "s|#version#|0.96.0|" });
    substituteArgs(inst, &.{
        .{ "#pkgdatadir#", "share/WindowMaker" },
        .{ "#sysconfdir#", "etc/WindowMaker" },
        .{ "#bindir#", "bin" },
    });
    inst.addFileArg(b.path("util/wmaker.inst.in"));
    install.dependOn(&b.addInstallBinFile(inst_out, "wmaker.inst").step);
    inline for (.{ "wm-oldmenu2new", "wkdemenu.pl" }) |name| b.installBinFile("util/" ++ name, name);

    // System-wide defaults
    const conf = "etc/WindowMaker/";
    const keys = [_][2][]const u8{
        .{ "#wprefs#", "bin/WPrefs" },
        .{ "#pkgdatadir#", "share/WindowMaker" },
        .{ "#pixmapdir#", "share/pixmaps" },
    };
    inline for (.{ "WindowMaker.json", "WMState.json" }) |name| {
        const out = substitute(b, b.path("WindowMaker/Defaults/" ++ name ++ ".in"), name, &keys);
        install.dependOn(&b.addInstallFile(out, conf ++ name).step);
    }
    b.installFile("WindowMaker/Defaults/WMGLOBAL.json", conf ++ "WMGLOBAL.json");
    const root_menu = substitute(b, b.path("WindowMaker/plmenu.in"), "WMRootMenu.json", &menu_keys);
    install.dependOn(&b.addInstallFile(root_menu, conf ++ "WMRootMenu.json").step);

    b.installFile("WindowMaker/wmaker.desktop", "share/xsessions/wmaker.desktop");

    b.installFile("WindowMaker/Defaults/WMWindowAttributes.json", conf ++ "WMWindowAttributes.json");
    b.installFile("WindowMaker/Defaults/WMWindowAttributes.json", data ++ "IconSets/Default.iconset");
}

const Utility = struct {
    name: []const u8,
    libs: []const []const u8 = &.{"x11"},
    wings: bool = false,
    root: []const u8,
    /// For the module c, if util.h does not have everything
    headers: ?[]const u8 = null,
};

const utilities = [_]Utility{
    .{ .name = "wxcopy", .root = "util/wxcopy.zig" },
    .{ .name = "wxpaste", .root = "util/wxpaste.zig" },
    .{ .name = "wdwrite", .root = "util/wdwrite.zig" },
    .{ .name = "wdread", .root = "util/wdread.zig" },
    .{ .name = "getstyle", .root = "util/getstyle.zig" },
    .{ .name = "setstyle", .root = "util/setstyle.zig" },
    .{ .name = "convertfonts", .root = "util/convertfonts.zig" },
    .{ .name = "seticons", .root = "util/seticons.zig" },
    .{ .name = "geticonset", .root = "util/geticonset.zig" },
    .{ .name = "wmsetbg", .libs = &.{ "x11", "xinerama", "pango" }, .wings = true, .root = "util/wmsetbg.zig" },
    .{ .name = "wmagnify", .libs = &.{ "x11", "pango" }, .wings = true, .root = "util/wmagnify.zig" },
    .{ .name = "wmgenmenu", .root = "util/wmgenmenu.zig" },
    .{ .name = "wmmenugen", .root = "util/wmmenugen.zig" },
    .{ .name = "wmiv", .libs = &.{ "x11", "xrandr", "pango", "libarchive" }, .wings = true, .root = "util/wmiv.zig", .headers = "util/wmiv/headers.h" },
};

/// convertfonts has no man page.
const utility_names = blk: {
    var names: [utilities.len - 1][]const u8 = undefined;
    var n = 0;
    for (utilities) |u| {
        if (std.mem.eql(u8, u.name, "convertfonts")) continue;
        names[n] = u.name;
        n += 1;
    }
    break :blk names;
};

const wings_sources = [_][]const u8{
    "configuration.c",
    "dragcommon.c",
    "dragdestination.c",
    "dragsource.c",
    "selection.c",
    "wappresource.c",
    "wballoon.c",
    "wbox.c",
    "wbrowser.c",
    "wbutton.c",
    "wcolor.c",
    "wcolorpanel.c",
    "wcolorwell.c",
    "wevent.c",
    "wfilepanel.c",
    "wframe.c",
    "wfont.c",
    "wfontpanel.c",
    "widgets.c",
    "winputmethod.c",
    "wlabel.c",
    "wlist.c",
    "wmenuitem.c",
    "wmisc.c",
    "wpanel.c",
    "wpixmap.c",
    "wpopupbutton.c",
    "wprogressindicator.c",
    "wruler.c",
    "wscroller.c",
    "wscrollview.c",
    "wslider.c",
    "wsplitview.c",
    "wtabview.c",
    "wtext.c",
    "wtextfield.c",
    "wview.c",
    "wwindow.c",
};

const wmlib_sources = [_][]const u8{
    "menu.c",
    "app.c",
    "event.c",
    "command.c",
};

const wprefs_sources = [_][]const u8{
    "main.c",
    "WPrefs.c",
    "Appearance.c",
    "Expert.c",
    "FontSimple.c",
    "KeyboardShortcuts.c",
    "Menu.c",
    "Paths.c",
    "TexturePanel.c",
    "editmenu.c",
    "xmodifier.c",
};

const generated_menus = [_][]const u8{
    "appearance.menu.fy",
    "appearance.menu",
    "appearance.menu.nl",
    "appearance.menu.sr",
    "menu.bg",
    "menu.fi",
    "menu.fy",
    "menu.hu",
    "menu",
    "menu.ko",
    "menu.nl",
    "menu.ro",
    "menu.sk",
    "menu.sr",
    "menu.zh_TW",
    "plmenu.bg",
    "plmenu.es",
    "plmenu.fi",
    "plmenu.fy",
    "plmenu",
    "plmenu.ja",
    "plmenu.ko",
    "plmenu.nl",
    "plmenu.pl",
    "plmenu.ro",
    "plmenu.sk",
    "plmenu.sr",
    "plmenu.zh_CN",
    "plmenu.zh_TW",
    "wmmacros",
};

const plain_data = [_][]const u8{
    "README",
    "README.themes",
    "autostart.sh",
    "background.menu",
    "background.menu.fy",
    "background.menu.nl",
    "background.menu.sr",
    "exitscript.sh",
    "menu.ca",
    "menu.cz",
    "menu.da",
    "menu.de",
    "menu.el",
    "menu.es",
    "menu.fr",
    "menu.gl",
    "menu.he",
    "menu.hr",
    "menu.it",
    "menu.ja",
    "menu.no",
    "menu.pl",
    "menu.pt",
    "menu.ru",
    "menu.se",
    "menu.sl",
    "menu.tr",
    "menu.zh_CN",
    "plmenu.da",
    "plmenu.de",
    "plmenu.fr",
    "plmenu.hr",
    "plmenu.it",
};

const man_pages = [_][]const u8{
    "WPrefs.1",
    "WindowMaker.1",
    "geticonset.1",
    "getstyle.1",
    "seticons.1",
    "setstyle.1",
    "wdread.1",
    "wdwrite.1",
    "wmagnify.1",
    "wmgenmenu.1",
    "wmiv.1",
    "wmmenugen.1",
    "wxcopy.1",
    "wxpaste.1",
};

const translated_man_pages = [_][]const u8{
    "geticonset.1",
    "getstyle.1",
    "seticons.1",
    "setstyle.1",
    "wdwrite.1",
    "wmaker.1",
    "wmsetbg.1",
    "wxcopy.1",
    "wxpaste.1",
};

const translations = [_]struct { domain: []const u8, dir: []const u8, languages: []const u8 }{
    .{ .domain = "WindowMaker", .dir = "po", .languages = "be bg bs ca cs da de el es et fi fr fy gl hr hu hy it ja ko ms nl no pl pt pt_BR ro ru sk sr sv tr uk zh_CN zh_TW" },
    .{ .domain = "WINGs", .dir = "WINGs/po", .languages = "bg ca cs de fr fy hu nl sk sr" },
    .{ .domain = "WRaster", .dir = "wrlib/po", .languages = "fr sr" },
    .{ .domain = "WPrefs", .dir = "WPrefs.app/po", .languages = "bg ca cs de es et fi fr fy hr hu it ja ko nl pt ru sk sr tr uk zh_CN zh_TW" },
    .{ .domain = "wmgenmenu", .dir = "util/po", .languages = "de es fr fy nl pt sr" },
};
