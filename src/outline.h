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

#ifndef WMOUTLINE_H_
#define WMOUTLINE_H_

#include "screen.h"

/* See x11/outline.zig. Drawing the same again removes it. */

void wInitOutline(WScreen *scr);

void wToggleRectangle(const WScreen *scr, int x, int y, int width, int height);
void wToggleLine(const WScreen *scr, int x1, int y1, int x2, int y2);
void wTogglePolygon(const WScreen *scr, const WMPoint corners[4]);

/* How large a window is. The size is in the units of the program. */
void wToggleMeasures(const WScreen *scr, int left, int right, int frame_top, int frame_bottom,
		     int top, int bottom, Bool prefer_right, int columns, int rows);

#endif
