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

#ifndef WMCURSORS_H_
#define WMCURSORS_H_

/* See x11/cursors.zig */

typedef unsigned long WCursor;

void wInitCursors(void);

/* False if there is no such cursor */
Bool wFindCursor(const char *name, WCursor *cursor);
Bool wReadCursor(const char *image_file, const char *mask_file, WCursor *cursor);

void wUseCursor(const WScreen *scr, w_cursor which, WCursor cursor);
void wShowCursor(Window window, w_cursor which);
WCursor wCursorOf(w_cursor which);

#endif
