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

#ifndef WMPRESENT_H_
#define WMPRESENT_H_

#include "screen.h"
#include "wcore.h"

/* See x11/present.zig. The images belong to the caller, and are NULL on failure. */

void wShowImage(const WScreen *scr, Window window, RImage *image);

RImage *wGrabArea(const WScreen *scr, Window window, int x, int y, int width, int height);
RImage *wGrabAll(const WScreen *scr, Drawable drawable, Pixmap mask);
Bool wIsBitmap(Drawable drawable);

/* Windows that nobody manages */
Window wCreatePopup(const WScreen *scr, int border_width, RColor background);
void wShowPopup(Window window, int x, int y, int width, int height);
void wMoveWindow(Window window, int x, int y);
void wHidePopup(Window window);
void wDestroyPopup(Window window);

void wRepaintScreen(const WScreen *scr);

/* See x11/explosion.zig */
void wExplode(const WCoreWindow *core, int x, int y);

#endif
