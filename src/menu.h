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

#ifndef WMMENU_H_
#define WMMENU_H_

#include <stdbool.h>
#include <stdint.h>

#include "wcore.h"

#define MI_NONE		0
#define MI_DIAMOND	1
#define MI_CHECK	2
#define MI_MINIWINDOW	3
#define MI_HIDDEN	4
#define MI_SHADED	5
#define MI_SNAP_V	6
#define MI_SNAP_H	7
#define MI_SNAP_RH	8
#define MI_SNAP_LH	9
#define MI_SNAP_TH	10
#define MI_SNAP_BH	11
#define MI_SNAP_TL	12
#define MI_SNAP_TR	13
#define MI_SNAP_BL	14
#define MI_SNAP_BR	15
#define MI_SNAP_TILED	16
#define MI_CENTRAL	17

typedef struct WMenuEntry {
	int order;
	char *text;			       /* entry text */
	char *rtext;		       /* text to show in the right part */
	struct WPixmap *icon;		/* optional icon displayed before the text */
	void (*callback)(struct WMenu *menu, struct WMenuEntry *entry);
	void (*free_cdata)(void *data);    /* proc to be used to free clientdata */
	void *clientdata;		       /* data to pass to callback */
	int cascade;		       /* cascade menu index */
#ifdef USER_MENU
	WMPropList *instances;	       /* allowed instances */
#endif /* USER_MENU */
	struct {
		bool enabled;	       /* entry is selectable */
		bool indicator;      /* left indicator */
		bool indicator_on;
		uint8_t indicator_type;
		bool editable;
	} flags;
} WMenuEntry;


typedef struct WMenu {
	struct WMenu *parent;
	struct WMenu *brother;

	long long timestamp;		       /* for the root menu. Last time
						* menu was reloaded */

	/* decorations */
	struct WFrameWindow *frame;
	WCoreWindow *menu;		       /* the window menu */
	struct WMenuSurface *surface;	       /* see menupaint.zig */
	int frame_x, frame_y;	       /* position of the frame in root*/

	WMenuEntry **entries;	       /* array of entries. This is shared
					* by the menu and its "brother" */
	short alloced_entries;	       /* number of entries allocated in
					* entry array */
	struct WMenu **cascades;	       /* array of cascades */
	short cascade_no;

	short entry_no;		       /* number of entries */
	short selected_entry;

	short entry_height;		       /* height of each entry */

	WMHandlerID timer;		       /* timer for the autoscroll */

	void *jump_back;                   /* jump back data */

	/* to be called when some entry is edited */
	void (*on_edit)(struct WMenu *menu, struct WMenuEntry *entry);
	/* to be called when destroyed */
	void (*on_destroy)(struct WMenu *menu);

	struct {
		bool titled;
		bool realized;       /* whether the window was configured */
		bool app_menu;       /* this is a application or root menu */
		bool mapped;	       /* if menu is already mapped on screen*/
		bool buttoned;       /* if the close button is visible
						* (menu was torn off) */
		bool open_to_left;   /* direction to open submenus */
		bool lowered;

		bool brother;	       /* if this is a copy of the menu*/
		bool editing;
		bool jump_back_pending;

		bool inside_handler;
		bool shaded;
	} flags;
} WMenu;


void wMenuPaint(WMenu *menu);
void wMenuPaintEntry(WMenu *menu, int index, int selected);
void wMenuReleaseSurface(WMenu *menu);
void wMenuDestroy(WMenu *menu, int recurse);
void wMenuRealize(WMenu *menu);
WMenuEntry *wMenuInsertCascade(WMenu *menu, int index, const char *text,
			       WMenu *cascade);
WMenuEntry *wMenuInsertCallback(WMenu *menu, int index, const char *text,
				void (*callback)(WMenu *menu, WMenuEntry *entry),
				void *clientdata);

void wMenuEntrySetCascade(WMenu *menu, WMenuEntry *entry, WMenu *cascade);

#define wMenuAddCallback(menu, text, callback, data)		\
	wMenuInsertCallback(menu, -1, text, callback, data)

void wMenuRemoveItem(WMenu *menu, int index);

WMenu *wMenuCreate(WScreen *screen, const char *title, int main_menu);
WMenu *wMenuCreateForApp(WScreen *screen, const char *title, int main_menu);
void wMenuMap(WMenu *menu);
void wMenuMapAt(WMenu *menu, int x, int y, int keyboard);
#define wMenuMapCopyAt(menu, x, y) wMenuMapAt((menu)->brother, (x), (y), False)
void wMenuUnmap(WMenu *menu);
void wMenuSetEnabled(WMenu *menu, int index, int enable);
void wMenuMove(WMenu *menu, int x, int y, int submenus);
void wMenuEntryRemoveCascade(WMenu *menu, WMenuEntry *entry);
void wMenuScroll(WMenu *menu);
WMenu *wMenuUnderPointer(WScreen *screen);
void wMenuSaveState(WScreen *scr);
void wMenuRestoreState(WScreen *scr);


#endif
