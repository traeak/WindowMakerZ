/* input.h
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

#ifndef WMINPUT_H
#define WMINPUT_H

#include "WindowMaker.h"
#include "screen.h"
#include "window.h"

/* See x11/input.zig */

/* What a loop wants to know while something is dragged */
#define DRAG_EVENTS (ButtonMotionMask | ButtonReleaseMask | ButtonPressMask)

Bool wGrabPointer(Window window, Bool by_window, unsigned events, w_cursor cursor);
void wChangeGrabCursor(w_cursor cursor);
void wUngrabPointer(void);

void wGrabKeyboard(Window window, Bool by_window);
void wUngrabKeyboard(void);

void wInitFocus(WScreen *scr);
void wFocusClient(const WWindow *wwin);
void wFocusNothing(const WScreen *scr);
void wFocusPointer(void);

void wGrabServer(void);
void wUngrabServer(void);

Bool wQueryPointer(const WScreen *scr, Window *child, int *x, int *y, unsigned *state);
void wWarpPointer(const WScreen *scr, int x, int y);
void wWarpPointerBy(int x, int y);

#endif  /* WMINPUT_H */
