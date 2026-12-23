/* display.h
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

#ifndef WMDISPLAY_H_
#define WMDISPLAY_H_

#include "WindowMaker.h"
#include "screen.h"

/* See x11/display.zig */

/* The name can be NULL, for the one of the environment */
const char *wDisplayName(const char *name);
Bool wOpenDisplay(const char *name);
/* Also if it isn't open */
void wCloseDisplay(void);
/* The one that is open */
const char *wOpenDisplayName(void);

void wUseLocaleForInput(void);
void wFindExtensions(void);

int wScreenCount(void);
int wDefaultScreen(void);
void wGetScreenSize(int number, int *width, int *height, int *depth);
Window wGetRootWindow(int number);

/* What WINGs needs for a screen; NULL if that fails */
WMScreen *wCreateToolkitScreen(const WScreen *scr);

#endif
