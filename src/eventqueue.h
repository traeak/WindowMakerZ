/* eventqueue.h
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

#ifndef WMEVENTQUEUE_H
#define WMEVENTQUEUE_H

/* See x11/events.zig */

/* These wait. Timers and signals are served meanwhile. */
void wNextEvent(XEvent *event);
void wWaitForEvent(long mask, XEvent *event);
Bool wTakeEventWithin(int milliseconds, int type, Window window, XEvent *event);

/* These do not. The window can be None, for any. */
int wPendingEvents(void);
Bool wTakeEvent(int type, Window window, XEvent *event);
Bool wTakeEventOf(long mask, Window window, XEvent *event);

void wPutBackEvent(XEvent *event);
void wHandleEvent(XEvent *event);
void wHandlePendingEvents(void);
void wPassMessageOn(XEvent *event, Window window);

#endif
