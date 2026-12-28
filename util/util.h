/* The headers of the utilities, as the Zig code sees them. */
#include "config.h"
#include "wconfig.h"
#include <errno.h>
#include <fcntl.h>
#include <getopt.h>
#include <locale.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/Xatom.h>
#ifdef USE_XINERAMA
#include <X11/extensions/Xinerama.h>
#endif
#include <WINGs/WUtil.h>
#include <wraster.h>

/* MB_CUR_MAX is a function call in some systems, and a variable in others */
static inline size_t longestCharacter(void)
{
	return MB_CUR_MAX;
}
