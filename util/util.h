/* The headers of the utilities, as the Zig code sees them. */
#include "config.h"
#include "wconfig.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/Xatom.h>
#ifdef USE_XINERAMA
#include <X11/extensions/Xinerama.h>
#endif
#include <WINGs/WINGs.h>
#include <wraster.h>
