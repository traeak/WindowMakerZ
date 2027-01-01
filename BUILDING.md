# Building Window Maker

You need Zig 0.17.1, pkg-config, gettext (`msgfmt`), and the development
files of X11 (with X11-xcb), xcb (with xcb-res), Xext, Xft, Xrandr, Xinerama, Xrender, fontconfig,
freetype, pango, libarchive, libpng and libjpeg. The build supports Linux with glibc.

    zig build -Doptimize=safe --prefix ~/.local

This builds everything and installs it below the prefix. The prefix is
compiled into the programs; use `DESTDIR` to install to a staging directory.
The system wide configuration is read from `<prefix>/etc/WindowMaker`.

The configuration of the user is in `$XDG_CONFIG_HOME/windowmaker`. If it does
not exist, any of the programs copies the one from `~/GNUstep`. To try a build
without that, set `XDG_CONFIG_HOME` and `XDG_STATE_HOME` to other directories.

Without `-Doptimize` you get a debug build, and without `--prefix` it goes to
`zig-out`.

## Trying it next to an installed version

`script/try` starts this version in an X session of its own. It needs `startx`
and leaves the installed Window Maker and `~/GNUstep` as they are:

    zig build -Doptimize=safe --prefix /var/tmp/wmaker-zig/system
    cp -r script/try/* /var/tmp/wmaker-zig

Then log out, log in on a text console and run `/var/tmp/wmaker-zig/start`. Another
directory works as well. The first start copies the settings of the old version
to `~/.config/windowmaker` and makes Caps Lock another Control key, which can be
turned off in the "Expert" panel of WPrefs.

## Options

`zig build --help` lists them all.

| Option | Default | |
| --- | --- | --- |
| `-Djxl`, `-Dwebp` | on | image formats, besides PNG, JPEG, XPM and PNM |
| `-Dnls` | on | translations |
| `-Dmodelock` | off | a keyboard layout for each window, see `KbdModeLock` in the configuration |
| `-Dwmreplace` | off | `wmaker --replace` takes over from another window manager, and others can take over |
| `-Dusermenu` | off | menus of your own for programs, from `UserMenus` in the configuration |
| `-Dsanitize-c` | off | stop at undefined behaviour in the C code |

Other features, such as animations, are defined in `build/config-linux.h.in`.

## Where things are

`src/x11` is the only place that should talk to the X server. It creates windows,
takes the pointer and the keyboard, reads and writes properties, and tells the rest
what happened: `events.zig` has the queue, `dispatch.zig` calls those who
want to know, such as `windows.zig` and `clicks.zig`. Outside of it an event is an `Event`,
also from `events.zig`. The connection itself is in `display.zig`: code outside of `src/x11`
must not use it, apart from `fonts.zig`, which reads the settings for fonts. Types and
numbers of X, such as `Window` and `ButtonPress`, are used everywhere.

The Zig files see `wm.h` as `c`: the headers of the C libraries, and the settings of the
build (`wconfig.h`). Everything else is imported from the Zig file that has it, such as
`Screen` from `screen.zig` and `Window` from `window.zig`. `preferences.zig` has what the
user has chosen, `global.zig` the state of the window manager, and `keybindings.zig` the
commands for keys.

`wrlib` has the images and their files. Only its `x11.zig` talks to the server;
screens have to be TrueColor.

`render` draws into images in memory and `ui` has the widgets of the dialogs;
both know nothing about X. `src/x11/present.zig` puts the images on a window.

`WINGs` has what is left of the old widget library: translations of messages that
the programs share, and the pictures of the file and colour panels of WPrefs.
`wmlib` is a library with a C header, `WMaker.h`, for programs that want to have a menu of Window Maker.
`lib/base` has what all programs share, such as messages, texts, timers, property lists,
text menus and the paths of files.

## Tests

    zig build test     # unit tests
    zig build smoke    # runs the window manager in Xvfb

The smoke test needs Xvfb, from `$XVFB` or else from `$PATH`. It does not touch
your own configuration. Run it with `-Dsanitize-c` as well.

## Translations

The catalogues are in `po` and in the `po` directories of `WINGs`,
`WPrefs.app`, `util` and `wrlib`. A new language has to be added to the list
at the end of `build.zig`.

To update a catalogue to the current sources, here German in `po`:

    xgettext -L C --add-comments --keyword=_ --keyword=N_ --keyword=tr -o /tmp/WindowMaker.pot src/*.c src/*.zig
    msgmerge --update po/de.po /tmp/WindowMaker.pot

For `WINGs/po` and `WPrefs.app/po`, include the messages in the Zig files, too:

    xgettext -L C --add-comments --keyword=_ --keyword=N_ --keyword=tr -o /tmp/WINGs.pot lib/base/*.zig
    xgettext -L C --add-comments --keyword --keyword=wingsText --keyword=forWings --join-existing -o /tmp/WINGs.pot WPrefs.app/*.zig lib/fontnames.zig
    xgettext -L C --add-comments --keyword=_ --keyword=N_ --keyword=tr -o /tmp/WPrefs.pot WPrefs.app/*.c WPrefs.app/*.zig
