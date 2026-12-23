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

#ifndef WMCOLORS_H_
#define WMCOLORS_H_

/* See x11/colors.zig */

/* What our windows look like: the visual, depth and context of the screen */
Bool wInitColors(WScreen *scr);
void wDefaultVisual(int *id, int *class);

/* False if there is no such color */
Bool wParseColor(const char *name, RColor *color);
WMPixel wPixelOf(const WScreen *scr, RColor color);
/* The nearest one that the screen has */
RColor wShownColor(const WScreen *scr, RColor color);

#endif
