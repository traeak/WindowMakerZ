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

/*
 * What happened, for everybody outside of x11/. Fields that the kind of event does
 * not have are 0. The numbers for the types, the buttons and the modifiers are
 * those of X, which other systems can use as well.
 */
typedef struct WEvent {
	int type;
	Bool send_event;	/* by another program, or passed on by us */
	Window window;		/* the one that gets the event */
	Window root;
	Window subwindow;	/* the one in it that has the pointer */
	Time time;
	int x, y;		/* in the window */
	int x_root, y_root;	/* on the screen */
	unsigned int state;	/* modifiers and buttons before the event */
	unsigned int button;
	unsigned int keycode;
	int mode, detail;	/* why the pointer or the focus moved */
	int count;		/* how many of the same kind follow */
	Atom message_type;
	int format;
	union {
		char b[20];
		long l[5];
	} data;

	/* Only for x11/, for input methods and for selections. Other changes to
	 * an event do not get here. */
	XEvent x11;
} WEvent;

/* See x11/events.zig */

/* These wait. Timers and signals are served meanwhile. */
void wNextEvent(WEvent *event);
void wWaitForEvent(long mask, WEvent *event);
Bool wTakeEventWithin(int milliseconds, int type, Window window, WEvent *event);

/* Requests go to the server when something waits for events, or with these */
void wSendRequests(void);
void wWaitForServer(void);

/* These do not wait. The window can be None, for any. */
int wPendingEvents(void);
Bool wTakeEvent(int type, Window window, WEvent *event);
Bool wTakeEventOf(long mask, Window window, WEvent *event);

/* An expose event also with another count */
void wPutBackEvent(const WEvent *event);
void wHandleEvent(WEvent *event);
void wHandlePendingEvents(void);
void wPassMessageOn(const WEvent *event, Window window);

#endif
