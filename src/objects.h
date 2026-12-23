/* objects.h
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

#ifndef WMOBJECTS_H
#define WMOBJECTS_H

#include "WindowMaker.h"

struct WApplication;
struct _WCoreWindow;

/* See x11/objects.zig. wApplicationOf() is declared in application.h. */

WObjDescriptor *wObjectOf(Window window);
void wObjectAdd(Window window, WObjDescriptor *object);
void wObjectRemove(Window window);

void wApplicationAdd(Window window, struct WApplication *application);
void wApplicationRemove(Window window);

struct _WCoreWindow *wStackedOf(Window window);
void wStackedAdd(struct _WCoreWindow *core);
Bool wStackedRemove(const struct _WCoreWindow *core);

#endif  /* WMOBJECTS_H */
