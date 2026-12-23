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

WCoreWindow *wCoreCreateTopLevel(WScreen *screen, int x, int y, int width,
				 int height, int bwidth, const WWindowInfo *like);

WCoreWindow *wCoreCreate(WCoreWindow *parent, int x, int y,
			 int width, int height);

WCoreWindow *wCoreCreateShadow(WScreen *screen, int size);

void wCoreDestroy(WCoreWindow *core);
void wCoreConfigure(WCoreWindow *core, int req_x, int req_y,
		    int req_w, int req_h);

void wCoreMap(const WCoreWindow *core);
void wCoreMapRaised(const WCoreWindow *core);
void wCoreMapChildren(const WCoreWindow *core);
void wCoreUnmap(const WCoreWindow *core);

void wCoreMove(const WCoreWindow *core, int x, int y);
void wCoreResize(const WCoreWindow *core, unsigned width, unsigned height);
void wCoreMoveResize(const WCoreWindow *core, int x, int y, unsigned width, unsigned height);

void wCoreSetBorder(const WCoreWindow *core, RColor color);
void wCoreSetBorderWidth(const WCoreWindow *core, unsigned width);

void wCoreSetBackground(const WCoreWindow *core, RColor color);

void wCoreRaise(const WCoreWindow *core);
void wCoreLower(const WCoreWindow *core);
void wCorePlaceUnder(const WCoreWindow *core, const WCoreWindow *above);
void wCorePlaceUnderWindow(const WCoreWindow *core, Window above);
void wCoreStack(const WCoreWindow *core, unsigned mask, Window sibling, int mode);
void wCoreSaveUnder(const WCoreWindow *core, Bool save);
void wCoreFromScreen(const WCoreWindow *core, int x, int y, int *x_ret, int *y_ret);
void wCoreRestack(WCoreWindow *const *cores, int count);

/* For any window; False if it is gone. See x11/client.zig */
Bool wGetWindowInfo(Window window, WWindowInfo *info);
Bool wGetPlace(Window window, int *x, int *y, unsigned *width, unsigned *height);
/* The lowest one is the first. Free them with wfree(). */
Window *wChildrenOf(Window window, unsigned *count);
/* None if it is gone */
Window wRootOf(Window window);

#endif
