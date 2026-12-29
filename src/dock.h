/* dock.h- built-in Dock module for WindowMaker
 *
 *  Window Maker window manager
 *
 *  Copyright (c) 1997-2003 Alfredo K. Kojima
 *  Copyright (c) 1998-2003 Dan Pascu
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

#ifndef WMDOCK_H_
#define WMDOCK_H_

#include <stdbool.h>

#include "appicon.h"

typedef struct WDock {
    WScreen *screen_ptr;
    int x_pos, y_pos;		       /* position of the first icon */

    WAppIcon **icon_array;	       /* array of docked icons */
    int max_icons;

    int icon_count;

#define WM_DOCK        0
#define WM_CLIP        1
#define WM_DRAWER      2
    int type;

    WTimer auto_expand_magic;
    WTimer auto_collapse_magic;
    WTimer auto_raise_magic;
    WTimer auto_lower_magic;
    bool auto_collapse;      /* if clip auto-collapse itself */
    bool auto_raise_lower;   /* if clip should raise/lower when
                                        * entered/leaved */
    bool on_right_side;
    bool collapsed;
    bool mapped;
    bool lowered;
    bool attract_icons;      /* If clip should attract app-icons */

    bool lclip_button_pushed;
    bool rclip_button_pushed;

    struct WMenu *menu;
} WDock;

#define WO_FAILED          0
#define WO_NOT_APPLICABLE  1
#define WO_SUCCESS         2

#endif
