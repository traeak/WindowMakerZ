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

#ifndef WMCLIENT_H_
#define WMCLIENT_H_

void wClientSetState(WWindow *wwin, int state, Window icon_win);

/* What a program asks for. The mask says which of them, with the numbers of X. */
typedef struct WConfigureRequest {
	Window window;
	unsigned long value_mask;
	int x, y;
	int width, height;
	int border_width;
	Window above;
	int detail;
} WConfigureRequest;

void wClientConfigure(WWindow *wwin, const WConfigureRequest *xcre);
void wClientGetGravityOffsets(WWindow *wwin, int *ofs_x, int *ofs_y);
void wClientCheckProperty(WWindow *wwin, Atom property);


void wClientGetNormalHints(WWindow *wwin, const WWindowInfo *info,
                           Bool geometry, int *x, int *y, unsigned *width,
                           unsigned *height);
void GetColormapWindows(WWindow *wwin);

/* See x11/client.zig */

struct WIcon;

void wClientTakeOver(WWindow *wwin);
void wClientKeepAlive(const WWindow *wwin);
void wClientLetGo(const WWindow *wwin, Bool leads);
void wClientListen(const WWindow *wwin);
void wClientMap(const WWindow *wwin);
void wClientUnmap(const WWindow *wwin);
void wClientMapQuietly(const WWindow *wwin);
void wClientUnmapQuietly(const WWindow *wwin);
void wClientEnterFrame(const WWindow *wwin);
void wClientEnterFrameQuietly(const WWindow *wwin);
void wClientRestore(const WWindow *wwin);
void wClientMove(const WWindow *wwin, int x, int y);
void wClientResize(const WWindow *wwin, int width, int height);
void wClientLower(const WWindow *wwin);
void wClientOrigin(const WWindow *wwin, int *x, int *y);
void wClientKill(const WWindow *wwin);
void wClientSendProtocol(const WWindow *wwin, Atom protocol, Time time);
Bool wClientIsShaped(Window client);
#ifdef USE_XRES
/* -1 if the server does not know it */
pid_t wClientPid(Window client);
#endif

void wMapWindowAgain(Window window);
void wSendMenuMessage(Window window, int what, int tag);
void wConfigureUnmanaged(const WConfigureRequest *request);
Bool wWindowExists(Window window);
Bool wListenToLeader(Window window);
Window wCreateFakeLeader(const WScreen *scr);
void wDestroyFakeLeader(Window leader);

Bool wIconTakeWindow(const struct WIcon *icon);
void wIconReturnWindow(const struct WIcon *icon, int x, int y);
Bool wIconWindowWantsClicks(const struct WIcon *icon);

#endif
