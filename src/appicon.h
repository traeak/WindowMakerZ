/* appicon.h- application icon
 *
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


#ifndef WMAPPICON_H_
#define WMAPPICON_H_

#include <stdbool.h>

#include <wraster.h>

#include "window.h"
#include "icon.h"
#include "application.h"

typedef struct WAppIcon {
	short xindex;
	short yindex;
	struct WAppIcon *next;
	struct WAppIcon *prev;
	WIcon *icon;
	int x_pos, y_pos;		/* absolute screen coordinate */
	char *command;			/* command used to launch app */
#ifdef USE_DOCK_XDND
	char *dnd_command;		/* command to use when something is */
					/* dropped on us */
#endif
	char *paste_command;		/* command to run when
					 * something is pasted */
	char *wm_class;
	char *wm_instance;
	int references;		/* see retain() in common.zig */
	WTimer launch_timer;	/* until it looks normal again */
	pid_t pid;			 /* for apps launched from the dock */
	Window main_window;
	struct WDock *dock;		 /* In which dock is docked. */
	struct _AppSettingsPanel *panel; /* Settings Panel */
	bool docked;
	bool omnipresent;	 /* If omnipresent when
					  * docked in clip */
	bool attracted;	 /* If it was attracted by the clip */
	bool launching;
	bool running;		 /* application is already running */
	bool relaunching;	 /* launching 2nd instance */
	bool forced_dock;
	bool auto_launch;	 /* launch app on startup */
	bool remote_start;
	bool updated;
	bool editing;		 /* editing docked icon */
	bool drop_launch;	 /* launching from drop action */
	bool paste_launch;	 /* launching from paste action */
	bool destroyed;	 /* appicon was destroyed */
	bool buggy_app;	 /* do not make dock rely on hints
					  * set by app */
	bool lock;		 /* do not allow to be destroyed */
} WAppIcon;

WAppIcon *wAppIconCreateForDock(WScreen *scr, const char *command, const char *wm_instance,
				const char *wm_class, int tile);
Bool wHandleAppIconMove(WAppIcon *aicon, WEvent *event);

void wAppIconDestroy(WAppIcon *aicon);
void wAppIconMove(WAppIcon *aicon, int x, int y);
void create_appicon_for_application(WApplication *wapp, WWindow *wwin);
void removeAppIconFor(WApplication * wapp);
void save_appicon(WAppIcon *aicon);
void paint_app_icon(WApplication *wapp);
void unpaint_app_icon(WApplication *wapp);
void wApplicationExtractDirPackIcon(const char *path, const char *wm_instance,
				    const char *wm_class);
WAppIcon *wAppIconFor(Window window);

void appIconMouseDown(WObjDescriptor * desc, WEvent * event);

#endif
