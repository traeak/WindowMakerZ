/* The headers of WPrefs, as the Zig code sees them. */
/* For RESOURCE_PATH */
#define BUILDING_WPREFS
#include "config.h"
#include "wconfig.h"
#include <locale.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/Xatom.h>
#include <X11/cursorfont.h>
#include <X11/keysym.h>
#include <X11/extensions/shape.h>
#include <fontconfig/fontconfig.h>
#include <wraster.h>
#include <WINGs/WINGs.h>
#include <WINGs/WINGsP.h>
