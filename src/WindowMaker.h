/*
 *  Window Maker window manager
 *
 *  Copyright (c) 1997-2003 Alfredo K. Kojima
 *  Copyright (c) 2014-2023 Window Maker Team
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

#ifndef WINDOWMAKER_H_
#define WINDOWMAKER_H_

#include <stdbool.h>
#include <stdint.h>

#include "wconfig.h"
#include <assert.h>
#include <limits.h>
#include <X11/Xlib.h>
#include <wraster.h>
#include "keytree.h"
#include "eventqueue.h"

typedef unsigned long WMPixel;

/* See plist.zig */
typedef struct W_PropList WMPropList;

/* See timers.zig. 0 if there is none */
typedef uintptr_t WTimer;

typedef struct {
	unsigned int width;
	unsigned int height;
} WMSize;

typedef struct {
	int x;
	int y;
} WMPoint;

typedef struct {
	WMPoint pos;
	WMSize size;
} WMRect;

/* class codes */
typedef enum {
	WCLASS_UNKNOWN = 0,
	WCLASS_WINDOW = 1,          /* managed client windows */
	WCLASS_MENU = 2,            /* root menus */
	WCLASS_APPICON = 3,
	WCLASS_DUMMYWINDOW = 4,     /* window that holds window group leader */
	WCLASS_MINIWINDOW = 5,
	WCLASS_DOCK_ICON = 6,
	WCLASS_PAGER = 7,
	WCLASS_TEXT_INPUT = 8,
	WCLASS_FRAME = 9
} WClassType;

/*
 * WObjDescriptor will be used by the event dispatcher to
 * send events to a particular object through the methods in the
 * method table. If all objects of the same class share the
 * same methods, the class method table should be used, otherwise
 * a new method table must be created for each object.
 * It is also assigned to find the parent structure of a given
 * window (like the WWindow or WMenu for a button)
 */

typedef struct WObjDescriptor {
	void *self;                        /* the object that will be called */
	/* event handlers */
	void (*handle_expose)(struct WObjDescriptor *sender, WEvent *event);
	void (*handle_mousedown)(struct WObjDescriptor *sender, WEvent *event);
	void (*handle_enternotify)(struct WObjDescriptor *sender, WEvent *event);
	void (*handle_leavenotify)(struct WObjDescriptor *sender, WEvent *event);

	WClassType parent_type;            /* type code of the parent */
	void *parent;                      /* parent object (WWindow or WMenu) */
} WObjDescriptor;

/* Count of the pictures for title bars, see pictures.zig */
#define PRED_BPIXMAPS		4

/* Flags for the Window Maker state when restarting/crash situations */
#define WFLAGS_NONE       (0)
#define WFLAGS_CRASHED    (1<<0)

typedef struct {
	int x1, y1;
	int x2, y2;
} WArea;

typedef struct WCoord {
	int x, y;
} WCoord;

#endif
