/*
 *  Window Maker window manager
 *
 *  Copyright (c) 1997-2003 Alfredo K. Kojima
 *
 *  This program is free software; you can redistribute it and/or modify
 *  it under the terms of the GNU General Public License as published by
 *  the Free Software Foundation; either version 2 of the License, or
 *  (at your option) any later version.
 *
 *  This program is distributed in the hope that it will be useful,
 *  but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  GNU General Public License for more details.
 *
 *  You should have received a copy of the GNU General Public License along
 *  with this program; if not, see <https://www.gnu.org/licenses/>.
 */

#ifndef WMCORE_H_
#define WMCORE_H_

#include "screen.h"

/* See x11/window.zig */

typedef struct WStacking {
	struct _WCoreWindow *above;
	struct _WCoreWindow *under;
	short window_level;
	struct _WCoreWindow *child_of;	/* owner for transient window */
} WStacking;

/* A window of a program, before we manage it */
typedef struct WWindowInfo {
	int x, y;
	int width, height;
	int border_width;
	Bool unmanaged;			/* nobody should manage it */
	Bool mapped;

	/* Only for x11/ */
	Visual *visual;
	int depth;
	Colormap colormap;
} WWindowInfo;

typedef struct _WCoreWindow {
	Window window;
	int width;			/* size of the window */
	int height;
	WScreen *screen_ptr;		/* ptr to screen of the window */

	/* Only for x11/. Frames are like the window of the client. */
	Visual *visual;
	int depth;
	Colormap colormap;

	WObjDescriptor descriptor;
	WStacking *stacking;		/* window stacking information */
} WCoreWindow;

#endif
