/* The C libraries and the settings of the build, as the Zig code sees them. */
#include "config.h"
#include "wconfig.h"
#include <assert.h>
#include <ctype.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <dirent.h>
#include <sys/stat.h>
#include <sys/types.h>
#ifdef HAVE_MALLINFO2
#include <malloc.h>
#endif
#include <X11/Xlib.h>
#include <X11/Xproto.h>
#include <X11/Xatom.h>
#include <X11/Xlib-xcb.h>
#include <X11/keysym.h>
#include <X11/XKBlib.h>
#include <X11/cursorfont.h>
#include <X11/extensions/Xrender.h>
#include <X11/extensions/sync.h>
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
