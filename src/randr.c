/* randr.c - RandR multi-monitor support
 *
 *  Window Maker window manager
 *
 *  Copyright (c) 2026 Window Maker Team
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

#include "wconfig.h"

#ifdef USE_RANDR

#include <string.h>

#include "randr.h"
#include "window.h"
#include "framewin.h"
#include "xinerama.h"
#include "wmspec.h"
#include "dock.h"
#include "workspace.h"
#include "actions.h"
#include "display.h"

#define RANDR_DEBOUNCE_DELAY  100   /* milliseconds */

/* Push RandR geometry into the Xinerama head layer */
static void wRandR_ApplyToXinerama(WScreen *scr)
{
    WMRect new_screens[MAX_MONITORS];
    int count, old_count;
    int primary;
    int i;

    count = wListMonitors(scr, new_screens, &primary);

    /* Fallback: if every output disappeared, use the full virtual screen so
     * we never end up with zero heads */
    if (count == 0) {
        new_screens[0].pos.x = 0;
        new_screens[0].pos.y = 0;
        new_screens[0].size.width = scr->scr_width;
        new_screens[0].size.height = scr->scr_height;
        count = 1;
    }

    old_count = wXineramaHeads(scr);

    /* Replace the screens array */
    if (scr->xine_info.screens)
        wfree(scr->xine_info.screens);

    scr->xine_info.screens = wmalloc(sizeof(WMRect) * (count + 1));
    memcpy(scr->xine_info.screens, new_screens, sizeof(WMRect) * count);
    scr->xine_info.count = count;
    scr->xine_info.primary_head = primary;

    /* Refresh cached screen dimensions (updated by XRRUpdateConfiguration) */
    wGetScreenSize(scr->screen, &scr->scr_width, &scr->scr_height, NULL);

    /* Reallocate per-head usable area arrays if the head count changed */
    if (old_count != count) {
        wfree(scr->usableArea);
        wfree(scr->totalUsableArea);
        scr->usableArea = wmalloc(sizeof(WArea) * count);
        scr->totalUsableArea = wmalloc(sizeof(WArea) * count);
    }

    /* Seed usable areas from new geometry */
    for (i = 0; i < count; i++) {
        WMRect *r = &scr->xine_info.screens[i];

        scr->usableArea[i].x1 = scr->totalUsableArea[i].x1 = r->pos.x;
        scr->usableArea[i].y1 = scr->totalUsableArea[i].y1 = r->pos.y;
        scr->usableArea[i].x2 = scr->totalUsableArea[i].x2 = r->pos.x + r->size.width;
        scr->usableArea[i].y2 = scr->totalUsableArea[i].y2 = r->pos.y + r->size.height;
    }
}

/* Bring any off-screen windows in */
static void wRandR_BringAllWindowsInside(WScreen *scr)
{
    WWindow *wwin;
    int i;

    for (wwin = scr->focused_window; wwin != NULL; wwin = wwin->prev) {
        int bw, wx, wy, ww, wh;
        int fully_inside = 0;

        if (!wwin->flags.mapped || wwin->flags.hidden)
            continue;

        bw = HAS_BORDER(wwin) ? scr->frame_border_width : 0;
        wx = wwin->frame_x - bw;
        wy = wwin->frame_y - bw;
        ww = (int)wwin->frame->core->width  + 2 * bw;
        wh = (int)wwin->frame->core->height + 2 * bw;

        /* Skip windows already fully contained within a surviving head */
        for (i = 0; i < wXineramaHeads(scr); i++) {
            WMRect r = wGetRectForHead(scr, i);
            if (wx >= r.pos.x && wy >= r.pos.y &&
                wx + ww <= r.pos.x + (int)r.size.width &&
                wy + wh <= r.pos.y + (int)r.size.height) {
                fully_inside = 1;
                break;
            }
        }

        if (!fully_inside)
            wWindowSnapToHead(wwin);
    }
}

/* Synchronize with the X server */
static void wRandR_Update(WScreen *scr)
{
    int i;

    if (!wUpdateMonitors(scr))
        return;

    /* Apply new geometry to the Xinerama head layer */
    i = scr->xine_info.primary_head;
    wRandR_ApplyToXinerama(scr);

    /* Move the dock if needed */
    if (scr->dock &&
        ((scr->xine_info.primary_head != i && wPreferences.keep_dock_on_primary_head) ||
         scr->dock->x_pos < 0 ||
         scr->dock->x_pos >= scr->scr_width))
        wDockSwap(scr->dock);

    /* Snap each workspace clip back onto a visible head if it ended up
     * outside the (now smaller or rearranged) virtual framebuffer */
    if (!wPreferences.flags.noclip) {
        int k;

        for (k = 0; k < scr->workspace_count; k++) {
            WDock *clip = scr->workspaces[k]->clip;

            if (clip)
                wClipSnapToHead(clip);
        }
    }

    /* Refresh usable areas and EWMH hints */
    wScreenUpdateUsableArea(scr);
    wNETWMUpdateWorkarea(scr);

    /* Bring any windows that ended up in dead space to an active head */
    wRandR_BringAllWindowsInside(scr);

    /* Rearrange miniaturized and appicons into the icon yard */
    wArrangeIcons(scr, True);
}

static void wRandRDebounceTimerFired(void *data)
{
    WScreen *scr = (WScreen *)data;

    scr->randr_debounce_timer = NULL;
    wRandR_Update(scr);
}

/* end of local stuff */

void wRandRInit(WScreen *scr)
{
    if (wWatchMonitors(scr))
        wRandR_ApplyToXinerama(scr);
}

void wRandRTeardown(WScreen *scr)
{
    if (!scr->randr_state)
        return;

    if (scr->randr_debounce_timer) {
        WMDeleteTimerHandler(scr->randr_debounce_timer);
        scr->randr_debounce_timer = NULL;
    }

    wForgetMonitors(scr);
}

void wMonitorsChanged(WScreen *scr)
{
    /* Debounce: cancel any pending timer, then restart it */
    if (scr->randr_debounce_timer) {
        WMDeleteTimerHandler(scr->randr_debounce_timer);
        scr->randr_debounce_timer = NULL;
    }
    scr->randr_debounce_timer =
        WMAddTimerHandler(RANDR_DEBOUNCE_DELAY, wRandRDebounceTimerFired, scr);
}

#endif /* USE_RANDR */
