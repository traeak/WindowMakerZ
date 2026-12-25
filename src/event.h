/*
 *  Window Maker window manager
 *
 *  Copyright (c) 1997-2003 Alfredo K. Kojima
 *  Copyright (c) 2013 Window Maker Team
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

#ifndef WMEVENT_H
#define WMEVENT_H

#include "config.h"

#ifdef HAVE_STDNORETURN
#include <stdnoreturn.h>
#endif

typedef void (WDeathHandler)(pid_t pid, unsigned int status, void *cdata);

#include "eventqueue.h"

/* What it knows about a window that is not shown anymore */
typedef enum {
	WFATE_WITHDRAWN,
	WFATE_DESTROYED,
	WFATE_TAKEN
} w_fate;
w_fate wFateOf(Window window);

Bool IsDoubleClick(WScreen *scr, WEvent *event);

void wCancelKeyChain(void);

/* ---[ loop.zig ]--- */
noreturn void EventLoop(void);
void wLoopHandleSignals(void);
void wAddDeathHandler(pid_t pid, WDeathHandler *callback, void *cdata);
void wRunInitScript(void);
void wRunExitScript(void);

#endif /* WMEVENT_H */
