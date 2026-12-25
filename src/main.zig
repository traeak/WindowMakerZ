//! The start of the program: its options, and the variables that all files share.
//! Also starts other programs, and other window managers.

const std = @import("std");
const common = @import("common.zig");
const monitor = @import("monitor.zig");
const startup = @import("startup.zig");
const c = common.c;
const cast = common.cast;
const gpa = common.gpa;
const tr = common.tr;
const eql = std.mem.eql;
const span = std.mem.span;

export var w_global: c.struct_wmaker_global_variables = std.mem.zeroes(c.struct_wmaker_global_variables);
export var wPreferences: c.struct_WPreferences = std.mem.zeroes(c.struct_WPreferences);
/// C compilers rely on this alignment for arrays: the ABI promises it.
export var wKeyBindings: [c.WKBD_LAST]c.WShortKey align(16) = std.mem.zeroes([c.WKBD_LAST]c.WShortKey);
/// Without the directory.
var program_name: [*:0]const u8 = "";

const notifications = [_][:0]const u8{
    "WMNManaged",
    "WMNUnmanaged",
    "WMNChangedWorkspace",
    "WMNChangedState",
    "WMNChangedFocus",
    "WMNChangedStacking",
    "WMNChangedName",
    "WMNWorkspaceCreated",
    "WMNWorkspaceDestroyed",
    "WMNWorkspaceChanged",
    "WMNWorkspaceNameChanged",
    "WMNResetStacking",
};

/// Their variables start with WN.
const appearance_notifications = [_][:0]const u8{
    "WindowAppearanceSettingsChanged",
    "IconAppearanceSettingsChanged",
    "IconTileSettingsChanged",
    "MenuAppearanceSettingsChanged",
    "MenuTitleAppearanceSettingsChanged",
};

comptime {
    for (notifications) |name| exportName(name, name);
    for (appearance_notifications) |name| exportName("WN" ++ name, name);
}

fn exportName(comptime variable: []const u8, comptime name: [:0]const u8) void {
    const Holder = struct {
        const text: [name.len:0]u8 align(16) = name[0..name.len :0].*;
    };
    @export(&Holder.text, .{ .name = variable });
}

/// Null for the one in the environment.
var display_name: ?[*:0]const u8 = null;

/// For when we start ourselves again.
var restart_arguments: ?[:null]?[*:0]const u8 = null;

/// Programs have to be told on which screen they were started.
var several_screens = true;

pub export fn main(count: c_int, arguments: [*c][*c]u8) c_int {
    c.w_global.program.state = c.WSTATE_NORMAL;
    c.w_global.timestamp.last_event = c.CurrentTime;
    c.w_global.timestamp.focus_change = c.CurrentTime;
    c.w_global.shortcut.modifiers_mask = 0xff;

    // The process that watches over the window manager also needs what follows
    var argc = count;
    c.WMInitializeApplication("WindowMaker", &argc, arguments);
    const argv: []const [*:0]const u8 = @ptrCast(arguments[0..cast(usize, argc)]);
    listOtherManagers();
    // The options can have mistakes, which we want to explain
    if (@hasDecl(c, "I18N")) openTranslations();

    const is_monitor = lookForMonitor(argv);
    display_name = c.wDisplayName(display_name);
    _ = c.setenv("DISPLAY", display_name, 1);
    if (is_monitor) return monitor.watch(argv);
    manageWindows(argv);
}

/// What can be started if we crash.
fn listOtherManagers() void {
    c.wPreferences.fallbackWMs = c.WMCreateArray(8);
    if (std.c.getenv("WINDOWMAKER_ALT_WM")) |own| {
        if (std.mem.trim(u8, span(own), " ").len > 0) addManager(own);
    }
    for ([_][*:0]const u8{ "blackbox", "metacity", "fvwm", "twm", "rxvt", "xterm" }) |name| addManager(name);
}

fn addManager(command: [*:0]const u8) void {
    c.WMAddToArray(c.wPreferences.fallbackWMs, c.wstrdup(command));
}

extern "c" fn bindtextdomain(domain: [*:0]const u8, directory: [*:0]const u8) ?[*:0]const u8;
extern "c" fn bind_textdomain_codeset(domain: [*:0]const u8, codeset: [*:0]const u8) ?[*:0]const u8;
extern "c" fn textdomain(domain: [*:0]const u8) ?[*:0]const u8;

fn openTranslations() void {
    _ = bindtextdomain("WindowMaker", std.c.getenv("NLSPATH") orelse c.LOCALEDIR);
    _ = bind_textdomain_codeset("WindowMaker", "UTF-8");
    _ = textdomain("WindowMaker");
}

// Options

const Option = enum {
    first_start,
    restart,
    after_crash,
    no_cpp,
    no_autolaunch,
    dont_restore,
    no_dock,
    no_clip,
    no_drawer,
    replace,
    version,
    global_defaults_path,
    user_config_path,
    user_state_path,
    locale,
    display,
    visual_id,
    static,
    no_polling,
    help,

    fn hasValue(option: Option) bool {
        return option == .locale or option == .display or option == .visual_id;
    }
};

const can_replace = @hasDecl(c, "USE_ICCCM_WMREPLACE");

const OptionName = struct { []const u8, Option };

const option_names = std.StaticStringMap(Option).initComptime([_]OptionName{
    // These are from monitor.watch(), or from ourselves
    .{ "--for-real", .first_start },
    .{ "--for-real=", .restart },
    .{ "--for-real-", .after_crash },
    .{ "-nocpp", .no_cpp },
    .{ "--no-cpp", .no_cpp },
    .{ "-no-autolaunch", .no_autolaunch },
    .{ "--no-autolaunch", .no_autolaunch },
    .{ "-dont-restore", .dont_restore },
    .{ "--dont-restore", .dont_restore },
    .{ "-nodock", .no_dock },
    .{ "--no-dock", .no_dock },
    .{ "-noclip", .no_clip },
    .{ "--no-clip", .no_clip },
    .{ "-nodrawer", .no_drawer },
    .{ "--no-drawer", .no_drawer },
    .{ "-version", .version },
    .{ "--version", .version },
    .{ "--global_defaults_path", .global_defaults_path },
    .{ "--user_config_path", .user_config_path },
    .{ "--user_state_path", .user_state_path },
    .{ "-locale", .locale },
    .{ "--locale", .locale },
    .{ "-display", .display },
    .{ "--display", .display },
    .{ "-visualid", .visual_id },
    .{ "--visual-id", .visual_id },
    .{ "-static", .static },
    .{ "--static", .static },
    .{ "--no-polling", .no_polling },
    .{ "--help", .help },
} ++ if (can_replace) [_]OptionName{
    .{ "-replace", .replace },
    .{ "--replace", .replace },
} else [_]OptionName{});

/// The options, and the values that some of them have.
const Options = struct {
    argv: []const [*:0]const u8,
    index: usize = 0,

    fn next(options: *Options) ?[*:0]const u8 {
        options.index += 1;
        return if (options.index < options.argv.len) options.argv[options.index] else null;
    }

    fn value(options: *Options) [*:0]const u8 {
        const name = options.argv[options.index];
        return options.next() orelse {
            common.warning(@src(), tr("too few arguments for %s"), .{name});
            c.exit(1);
        };
    }
};

/// Whether we are the process that only watches over the window manager. Both processes
/// need the display.
fn lookForMonitor(argv: []const [*:0]const u8) bool {
    var options: Options = .{ .argv = argv };
    while (options.next()) |name| {
        if (std.mem.startsWith(u8, span(name), "--for-real")) return false;
        const option = option_names.get(span(name)) orelse continue;
        // monitor.watch() adds an option, which must not become the value
        if (!option.hasValue()) continue;
        const value = options.value();
        if (option == .display) display_name = value;
    }
    return true;
}

fn readOptions(argv: []const [*:0]const u8) void {
    const flags = &c.wPreferences.flags;
    var options: Options = .{ .argv = argv };
    while (options.next()) |name| {
        const option = option_names.get(span(name)) orelse {
            _ = c.printf(tr("%s: invalid argument '%s'\n"), argv[0], name);
            _ = c.printf(tr("Try '%s --help' for more information\n"), argv[0]);
            c.exit(1);
        };
        switch (option) {
            .first_start => flags.restarting = 0,
            .restart => flags.restarting = 1,
            .after_crash => flags.restarting = 2,
            .no_cpp => common.warning(@src(), tr("option \"%s\" is deprecated, please remove it from your script"), .{name}),
            .no_autolaunch => flags.noautolaunch = true,
            .dont_restore => flags.norestore = true,
            .no_dock => {
                flags.nodock = true;
                flags.nodrawer = true;
            },
            .no_clip => flags.noclip = true,
            .no_drawer => flags.nodrawer = true,
            .replace => if (can_replace) {
                flags.replace = true;
            },
            .version => {
                _ = c.printf("Window Maker %s\n", c.VERSION);
                c.exit(0);
            },
            .global_defaults_path => printPath(c.PKGCONFDIR),
            .user_config_path => printPath(c.wuserconfigpath()),
            .user_state_path => printPath(c.wuserstatepath()),
            .locale => c.w_global.locale = options.value(),
            .display => display_name = options.value(),
            .visual_id => {
                const list = options.value();
                if (!readVisuals(span(list))) {
                    common.warning(@src(), tr("bad value for visualid: \"%s\""), .{list});
                    c.exit(1);
                }
            },
            .static => flags.noupdates = true,
            .no_polling => common.message(@src(), tr("your version of Window Maker was compiled with INotify support, so \"--no-polling\" has no effect"), .{}),
            .help => {
                printHelp();
                c.exit(0);
            },
        }
    }
}

fn printPath(path: [*:0]const u8) noreturn {
    _ = c.puts(path);
    c.exit(0);
}

fn printHelp() void {
    _ = c.printf(tr("Usage: %s [options]\n"), program_name);
    _ = c.puts(tr("The Window Maker window manager for the X window system"));
    _ = c.puts("");
    _ = c.puts(tr(" -display host:dpy\tdisplay to use"));
    if (can_replace) _ = c.puts(tr(" --replace\t\treplace running window manager"));
    _ = c.puts(tr(" --no-dock\t\tdo not open the application Dock"));
    _ = c.puts(tr(" --no-clip\t\tdo not open the workspace Clip"));
    _ = c.puts(tr(" --no-autolaunch\tdo not autolaunch applications"));
    _ = c.puts(tr(" --no-drawer\t\tdisable drawers in the dock"));
    _ = c.puts(tr(" --dont-restore\t\tdo not restore saved session"));
    _ = c.puts(tr(" --locale locale\tlocale to use"));
    _ = c.puts(tr(" --visual-id visualid\tvisual id of visual to use"));
    _ = c.puts(tr(" --static\t\tdo not update or save configurations"));
    _ = c.puts(tr(" --global_defaults_path\tprint the path for default config and exit"));
    _ = c.puts(tr(" --user_config_path\tprint the path for the user's config and exit"));
    _ = c.puts(tr(" --user_state_path\tprint the path for the user's saved state and exit"));
    _ = c.puts(tr(" --version\t\tprint version and exit"));
    _ = c.puts(tr(" --help\t\t\tshow this message"));
}

/// One for each screen, from the user.
var visuals: std.ArrayList(c_int) = .empty;

/// Returns -1 if the user has not chosen one.
export fn getWVisualID(screen: c_int) c_int {
    return if (screen >= 0 and screen < visuals.items.len) visuals.items[@intCast(screen)] else -1;
}

/// A list with commas. The numbers can be decimal, octal or hexadecimal, as in C.
fn readVisuals(list: []const u8) bool {
    var numbers = std.mem.splitScalar(u8, list, ',');
    var screen: usize = 0;
    while (numbers.next()) |number| : (screen += 1) {
        const text = gpa.dupeSentinel(u8, number, 0) catch common.oom();
        defer gpa.free(text);
        var id: c_int = undefined;
        if (c.sscanf(text, "%i", &id) != 1) return false;
        // The option may be there twice
        if (screen < visuals.items.len) visuals.items[screen] = id else visuals.append(gpa, id) catch common.oom();
    }
    return true;
}

// The window manager

fn manageWindows(argv: []const [*:0]const u8) noreturn {
    c.wsetabort(wAbort);

    // For WPrefs, which can start us again
    _ = c.setenv("WMAKER_BIN_NAME", argv[0], 1);

    const again = gpa.allocSentinel(?[*:0]const u8, argv.len, null) catch common.oom();
    for (again, argv) |*copy, argument| copy.* = argument;
    // Instead of the option from monitor.watch()
    again[again.len - 1] = "--for-real=";
    restart_arguments = again;

    const path = span(argv[0]);
    program_name = if (std.mem.findScalarLast(u8, path, '/')) |slash| path[slash + 1 ..] else path;

    readOptions(argv);
    if (!c.wPreferences.flags.noupdates) createConfiguration();
    chooseLocale();

    if (c.wOpenDisplay(display_name) == 0) {
        common.fatal(@src(), tr("could not open display \"%s\""), .{c.wDisplayName(display_name)});
        c.exit(1);
    }
    // Only one screen if the name says which one
    several_screens = !hasScreen(display_name.?);
    display_name = c.wDisplayName(display_name);
    _ = c.setenv("DISPLAY", display_name, 1);

    c.wReadModifiers();
    startup.manageScreens(!several_screens);
    if (c.w_global.screen_count == 1) several_screens = false;

    c.wRunInitScript();
    c.EventLoop();
    unreachable;
}

/// For people who have never used Window Maker.
fn createConfiguration() void {
    const path = c.wdefaultspathfordomain("WindowMaker");
    defer c.wfree(path);
    if (std.c.access(path, std.c.R_OK) == 0) return;

    common.warning(@src(), tr("could not find user Window Maker directory (%s)."), .{path});
    if (c.system("wmaker.inst --batch") != 0)
        common.warning(@src(), tr("There was an error while creating Window Maker directory, please " ++
            "make sure you have installed Window Maker correctly and run wmaker.inst"), .{})
    else
        common.warning(@src(), tr("%s directory created with default configuration."), .{path});
}

fn chooseLocale() void {
    if (c.w_global.locale != null) {
        _ = c.setenv("LANG", c.w_global.locale, 1);
        // These would count more
        _ = c.unsetenv("LC_ALL");
        _ = c.unsetenv("LC_MESSAGES");
    } else {
        // The same order as for the messages
        for ([_][*:0]const u8{ "LC_ALL", "LC_MESSAGES", "LANG" }) |name| {
            c.w_global.locale = std.c.getenv(name);
            if (c.w_global.locale != null and c.w_global.locale[0] != 0) break;
        }
    }
    _ = std.c.setlocale(.ALL, "");
    if (@hasDecl(c, "I18N")) c.wUseLocaleForInput();

    // For the files of the menu
    if (c.w_global.locale == null) return;
    const locale = span(@as([*:0]const u8, c.w_global.locale));
    if (locale.len == 0 or eql(u8, locale, "C") or eql(u8, locale, "POSIX")) {
        c.w_global.locale = null;
        return;
    }
    const name = std.mem.sliceTo(locale, '.');
    c.w_global.locale = (gpa.dupeSentinel(u8, name, 0) catch common.oom()).ptr;
}

fn hasScreen(display: [*:0]const u8) bool {
    // An IPv6 address has colons, too
    const colon = c.strrchr(display, ':') orelse return false;
    var number: c_int = undefined;
    var screen: c_int = undefined;
    return c.sscanf(colon, ":%i.%i", &number, &screen) == 2;
}

// The end

export fn Exit(status: c_int) noreturn {
    c.wCloseDisplay();
    c.RShutdown();
    c.exit(status);
}

/// Gives the windows back before the end.
export fn wAbort(dump_core: c.Bool) noreturn {
    var number: c_int = 0;
    while (number < c.w_global.screen_count) : (number += 1) {
        if (c.wScreenWithNumber(number)) |screen| c.RestoreDesktop(screen);
    }
    _ = c.printf(tr("%s aborted.\n"), program_name);
    if (dump_core != 0) c.abort();
    c.exit(1);
}

extern "c" fn execvp(file: [*:0]const u8, arguments: [*:null]const ?[*:0]const u8) c_int;

/// Becomes another window manager, or starts Window Maker again if there is no command.
/// Returns if that fails.
export fn Restart(manager: ?[*:0]u8, exit_on_failure: c.Bool) void {
    const words = Words.of(manager orelse "");
    defer words.free();
    c.wCloseDisplay();
    if (words.list.len > 0) {
        const program = words.list[0].?;
        _ = execvp(program, words.list);
        common.err(@src(), tr("could not exec %s"), .{program});
    } else {
        // Not known to the process that watches over us
        const arguments = restart_arguments orelse return;
        _ = execvp(arguments[0].?, arguments);
        common.fatal(@src(), tr("failed to restart Window Maker."), .{});
    }
    if (exit_on_failure != 0) c.exit(7);
}

/// A command, without the quotes.
const Words = struct {
    list: [:null]?[*:0]const u8,
    split: ?[*][*:0]u8,

    fn of(command: [*:0]const u8) Words {
        var split: ?[*][*:0]u8 = null;
        var count: c_int = 0;
        c.wtokensplit(@constCast(command), @ptrCast(&split), &count);
        const list = gpa.allocSentinel(?[*:0]const u8, cast(usize, count), null) catch common.oom();
        if (split) |all| for (list, all) |*copy, word| {
            copy.* = word;
        };
        return .{ .list = list, .split = split };
    }

    fn free(words: Words) void {
        c.wtokenfree(@ptrCast(words.split), cast(c_int, words.list.len));
        gpa.free(words.list);
    }
};

// Programs

var warned_about_display = false;

/// For a process that will become another program: its windows should be on this screen.
export fn SetupEnvironment(screen: *c.WScreen) void {
    if (!several_screens) return;
    const name = span(c.wDisplayName(display_name));
    var display: []const u8 = name;
    // An IPv6 address has colons and may have points
    if (std.mem.findScalarLast(u8, name, ':')) |colon| {
        if (std.mem.findScalarPos(u8, name, colon, '.')) |point| display = name[0..point];
    } else {
        if (!warned_about_display)
            common.warning(@src(), tr("the display name has an unexpected syntax: \"%s\""), .{name.ptr});
        warned_about_display = true;
    }
    const value = std.fmt.allocPrintSentinel(gpa, "{s}.{d}", .{ display, screen.screen }, 0) catch common.oom();
    defer gpa.free(value);
    _ = c.setenv("DISPLAY", value, 1);
}

const Started = struct {
    screen: *c.WScreen,
    /// Belongs to us, for wfree().
    command: [*:0]u8,

    /// Tells the user if it could not be started.
    fn watch(pid: c.pid_t, screen: *c.WScreen, command: [*:0]u8) void {
        const started = gpa.create(Started) catch common.oom();
        started.* = .{ .screen = screen, .command = command };
        c.wAddDeathHandler(pid, ended, started);
    }

    fn ended(_: c.pid_t, status: c_uint, data: ?*anyopaque) callconv(.c) void {
        const started: *Started = @ptrCast(@alignCast(data));
        defer {
            c.wfree(started.command);
            gpa.destroy(started);
        }
        if (status != cannot_execute) return;
        const text = c.wstrconcat(tr("Could not execute command: "), started.command);
        defer c.wfree(text);
        _ = c.wMessageDialog(started.screen, tr("Error"), text, tr("OK"), null, null);
    }
};

/// The shell has the same one.
const cannot_execute = 127;

export fn ExecuteShellCommand(screen: *c.WScreen, command: [*:0]const u8) void {
    const arguments = [_:null]?[*:0]const u8{ "/bin/sh", "-c", command };
    const pid = fork() orelse return;
    if (pid == 0) {
        become(screen, &arguments);
        common.err(@src(), "could not execute %s -c %s", .{ arguments[0].?, command });
        std.c._exit(cannot_execute);
    }
    Started.watch(pid, screen, c.wstrdup(command));
}

/// Returns null after a message if that was not possible.
fn fork() ?c.pid_t {
    const pid = std.c.fork();
    if (pid >= 0) return pid;
    common.err(@src(), "cannot fork a new process", .{});
    return null;
}

/// Only returns if that fails. The process should end then, but without the cleanup of the
/// window manager.
fn become(screen: *c.WScreen, arguments: [:null]const ?[*:0]const u8) void {
    SetupEnvironment(screen);
    _ = std.c.setsid();
    if (arguments.len > 0) _ = execvp(arguments[0].?, arguments);
}

/// Starts the program of the window once more. Returns False if that was not possible.
export fn RelaunchWindow(window_or_null: ?*c.WWindow) c.Bool {
    const window = window_or_null orelse return noWindow();
    if (window.client_win == c.None) return noWindow();

    const command: [*:0]u8 = c.GetCommandForWindow(window.client_win) orelse {
        common.err(@src(), if (@hasDecl(c, "USE_XRES"))
            "cannot relaunch the application because no associated process found"
        else
            "cannot relaunch the application because no WM_COMMAND property is set", .{});
        return c.False;
    };
    const words = Words.of(command);
    defer words.free();
    const pid = fork() orelse {
        c.wfree(command);
        return c.False;
    };
    if (pid == 0) {
        become(window.screen_ptr, words.list);
        std.c._exit(cannot_execute);
    }
    Started.watch(pid, window.screen_ptr, command);
    return c.True;
}

fn noWindow() c.Bool {
    common.err(@src(), "no window to relaunch", .{});
    return c.False;
}
