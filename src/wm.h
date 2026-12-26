/* The headers of the window manager, as the Zig code sees them. */
#include "config.h"
#include "wconfig.h"
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <dirent.h>
#include <sys/stat.h>
#ifdef HAVE_MALLINFO2
#include <malloc.h>
#endif
#include <X11/Xatom.h>
#include <X11/Xlib-xcb.h>
#include <X11/keysym.h>
#include <X11/XKBlib.h>
#include <X11/cursorfont.h>
#include <X11/extensions/Xrender.h>
#ifdef USE_RANDR
#include <X11/extensions/Xrandr.h>
#endif
#ifdef USE_XINERAMA
#include <X11/extensions/Xinerama.h>
#endif
#ifdef USE_XSHAPE
#include <X11/extensions/shape.h>
#endif
#ifdef USE_XRES
#include <xcb/res.h>
#endif
#include <fontconfig/fontconfig.h>
#include <wraster.h>
#include "WindowMaker.h"
#include "screen.h"
#include "def_pixmaps.h"
#include "window.h"
#include "framewin.h"
#include "icon.h"
#include "appicon.h"
#include "balloon.h"
#include "application.h"
#include "appmenu.h"
#include "usermenu.h"
#include "dock.h"
#include "dockedapp.h"
#include "menu.h"
#include "misc.h"
#include "motif.h"
#include "osdep.h"
#include "pixmap.h"
#include "session.h"
#include "workspace.h"
#include "wsmap.h"
#include "xinerama.h"
#include "actions.h"
#include "defaults.h"
#include "dialog.h"
#include "event.h"
#include "keybind.h"
#include "keytree.h"
#include "main.h"
#include "shutdown.h"
#include "stacking.h"
#include "superfluous.h"
#include "switchpanel.h"
#include "cycling.h"
#include "eventqueue.h"
#include "keyboard.h"
#include "placement.h"
#include "client.h"
#include "switchmenu.h"
#include "geomview.h"
#include "winmenu.h"
#include "rootmenu.h"
#include "winspector.h"
#include "wmspec.h"
#include "objects.h"
#include "input.h"
#include "dragdrop.h"
#include "randr.h"
#include "properties.h"
#include "colors.h"
#include "colormap.h"
#include "cursors.h"
#include "present.h"
#include "outline.h"
#include "display.h"

/* Only for x11/. See x11/display.zig */
extern Display *dpy;
