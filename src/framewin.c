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

#include "wconfig.h"

#include <X11/Xlib.h>
#include <X11/Xutil.h>
#ifdef KEEP_XKB_LOCK_STATUS
#include <X11/XKBlib.h>
#endif				/* KEEP_XKB_LOCK_STATUS */

#include <stdlib.h>
#include <string.h>

#include <wraster.h>

#include "WindowMaker.h"
#include "GNUstep.h"
#include "texture.h"
#include "resources.h"
#include "screen.h"
#include "wcore.h"
#include "window.h"
#include "framewin.h"
#include "stacking.h"
#include "misc.h"
#include "event.h"


static void handleExpose(WObjDescriptor * desc, XEvent * event);

static void buttonMouseDown(WObjDescriptor * desc, XEvent * event);
static void titlebarMouseDown(WObjDescriptor * desc, XEvent * event);
static void resizebarMouseDown(WObjDescriptor * desc, XEvent * event);

static void checkTitleSize(WFrameWindow * fwin);

static void updateTitlebar(WFrameWindow * fwin);
static void repaint(WFrameWindow *fwin);

static void allocFrameBorderPixel(WFrameWindow *fwin, WMColor *color, unsigned long **pixel)
{
	XColor xcol;
	char *color_name = WMGetColorRGBDescription(color);
	Bool found = wGetColorForColormap(fwin->screen_ptr, fwin->colormap, color_name, &xcol);

	wfree(color_name);
	if (*pixel)
		wfree(*pixel);
	*pixel = NULL;

	if (!found)
		return;

	*pixel = wmalloc(sizeof(unsigned long));
	if (*pixel)
		**pixel = xcol.pixel |= 0xffUL << 24;
}

WFrameWindow *wFrameWindowCreate(WScreen * scr, int wlevel, int x, int y,
				 int width, int height, int *clearance,
				 int *title_min, int *title_max, int flags,
				 WTexture ** title_texture, WTexture ** resize_texture,
				 WMColor ** color, WMFont ** font,
				 int depth, Visual *visual, Colormap colormap)
{
	WFrameWindow *fwin;

	fwin = wmalloc(sizeof(WFrameWindow));

	fwin->screen_ptr = scr;

	fwin->flags.single_texture = (flags & WFF_SINGLE_STATE) ? 1 : 0;

	fwin->title_texture = title_texture;
	fwin->resizebar_texture = resize_texture;
	fwin->title_color = color;
	fwin->title_clearance = clearance;
	fwin->title_min_height = title_min;
	fwin->title_max_height = title_max;
	fwin->font = font;
#ifdef KEEP_XKB_LOCK_STATUS
	fwin->languagemode = XkbGroup1Index;
	fwin->last_languagemode = XkbGroup2Index;
	wWindowGetLanguageLabel(fwin->languagemode, fwin->language_label);
#endif

	fwin->depth = depth;
	fwin->visual = visual;
	fwin->colormap = colormap;

	fwin->core = wCoreCreateTopLevel(scr, x, y, width, height, (flags & WFF_BORDER)
					 ? scr->frame_border_width : 0, fwin->depth, fwin->visual, fwin->colormap, scr->frame_border_pixel);

	/* setup stacking information */
	fwin->core->stacking = wmalloc(sizeof(WStacking));
	fwin->core->stacking->above = NULL;
	fwin->core->stacking->under = NULL;
	fwin->core->stacking->child_of = NULL;
	fwin->core->stacking->window_level = wlevel;

	AddToStackList(fwin->core);

	wFrameWindowUpdateBorders(fwin, flags);

	return fwin;
}

void wFrameWindowUpdateBorders(WFrameWindow * fwin, int flags)
{
	int theight;
	int bsize;
	int width, height;
	WScreen *scr = fwin->screen_ptr;

	width = fwin->core->width;
	if (flags & WFF_IS_SHADED)
		height = -1;
	else
		height = fwin->core->height - fwin->top_width - fwin->bottom_width;

	if (flags & WFF_TITLEBAR) {
		theight = WMFontHeight(*fwin->font) + (*fwin->title_clearance + TITLEBAR_EXTEND_SPACE) * 2;

		if (theight > *fwin->title_max_height)
			theight = *fwin->title_max_height;

		if (theight < *fwin->title_min_height)
			theight = *fwin->title_min_height;
	} else {
		theight = 0;
		fwin->flags.titlebar = 0;
	}

	if (wPreferences.new_style == TS_NEW) {
		bsize = theight;
	} else if (wPreferences.new_style == TS_OLD) {
		bsize = theight - 7;
	} else {
		bsize = theight - 8;
	}

	if (fwin->titlebar) {
		/* if we had a titlebar and is requesting for one,
		 * check if the size has changed and resize it */
		if (flags & WFF_TITLEBAR) {
			fwin->top_width = theight;

			fwin->flags.need_texture_remake = 1;

			if (wPreferences.new_style == TS_NEW) {
				if (fwin->left_button)
					wCoreConfigure(fwin->left_button, 0, 0, bsize, bsize);
#ifdef XKB_BUTTON_HINT
				if (fwin->language_button) {
					if (fwin->flags.hide_left_button || !fwin->left_button
					    || fwin->flags.lbutton_dont_fit)
						wCoreConfigure(fwin->language_button, 0, 0, bsize, bsize);
					else
						wCoreConfigure(fwin->language_button, bsize, 0, bsize, bsize);
				}
#endif

				if (fwin->right_button)
					wCoreConfigure(fwin->right_button, width - bsize + 1, 0, bsize, bsize);

			} else {	/* !new_style */
				if (fwin->left_button)
					wCoreConfigure(fwin->left_button, 3, (theight - bsize) / 2, bsize, bsize);
#ifdef XKB_BUTTON_HINT
				if (fwin->language_button)
					wCoreConfigure(fwin->language_button, 6 + bsize, (theight - bsize) / 2,
						       bsize, bsize);
#endif

				if (fwin->right_button)
					wCoreConfigure(fwin->right_button, width - bsize - 3,
						       (theight - bsize) / 2, bsize, bsize);
			}
			updateTitlebar(fwin);
		} else {
			/* we had a titlebar, but now we don't need it anymore */
			if (fwin->left_button)
				wCoreDestroy(fwin->left_button);
			fwin->left_button = NULL;

#ifdef XKB_BUTTON_HINT
			if (fwin->language_button)
				wCoreDestroy(fwin->language_button);
			fwin->language_button = NULL;
#endif

			if (fwin->right_button)
				wCoreDestroy(fwin->right_button);
			fwin->right_button = NULL;

			wCoreDestroy(fwin->titlebar);
			fwin->titlebar = NULL;

			fwin->top_width = 0;
		}
	} else {
		/* if we didn't have a titlebar and are being requested for
		 * one, create it */
		if (flags & WFF_TITLEBAR) {
			fwin->top_width = theight;

			fwin->flags.titlebar = 1;
			fwin->titlebar = wCoreCreate(fwin->core, 0, 0, width + 1, theight);

			if (flags & WFF_LEFT_BUTTON) {
				fwin->flags.left_button = 1;
				if (wPreferences.new_style == TS_NEW) {
					fwin->left_button = wCoreCreate(fwin->core, 0, 0, bsize, bsize);

					if (width < theight * 4)
						fwin->flags.lbutton_dont_fit = 1;
					else
						XMapRaised(dpy, fwin->left_button->window);

				} else if (wPreferences.new_style == TS_OLD) {
					fwin->left_button =
					    wCoreCreate(fwin->titlebar, 3, (theight - bsize) / 2, bsize, bsize);


					if (width < theight * 3)
						fwin->flags.lbutton_dont_fit = 1;
					else
						XMapRaised(dpy, fwin->left_button->window);

				} else {
					fwin->left_button =
					    wCoreCreate(fwin->titlebar, 3, (theight-bsize)/2,
								    bsize, bsize);


					if (width < theight * 3)
						fwin->flags.lbutton_dont_fit = 1;
					else
						XMapRaised(dpy, fwin->left_button->window);

				}
			}
#ifdef XKB_BUTTON_HINT
			if (flags & WFF_LANGUAGE_BUTTON) {
				fwin->flags.language_button = 1;
				if (wPreferences.new_style == TS_NEW) {
					fwin->language_button = wCoreCreate(fwin->core, bsize, 0, bsize, bsize);

					if (width < theight * 4)
						fwin->flags.languagebutton_dont_fit = 1;
					else
						XMapRaised(dpy, fwin->language_button->window);
				} else {
					fwin->language_button =
					    wCoreCreate(fwin->titlebar, bsize + 6, (theight - bsize) / 2,
							bsize, bsize);


					if (width < theight * 3)
						fwin->flags.languagebutton_dont_fit = 1;
					else
						XMapRaised(dpy, fwin->language_button->window);
				}
			}
#endif

			if (flags & WFF_RIGHT_BUTTON) {
				fwin->flags.right_button = 1;
				if (wPreferences.new_style == TS_NEW) {
					fwin->right_button =
					    wCoreCreate(fwin->core, width - bsize + 1, 0, bsize, bsize);
				} else if (wPreferences.new_style == TS_OLD) {
					fwin->right_button =
					    wCoreCreate(fwin->titlebar, width - bsize - 3,
							(theight - bsize) / 2, bsize, bsize);
				} else {
					fwin->right_button =
					    wCoreCreate(fwin->titlebar, width-bsize-3,
							(theight-bsize)/2, bsize, bsize);
				}

				if (width < theight * 2)
					fwin->flags.rbutton_dont_fit = 1;
				else
					XMapRaised(dpy, fwin->right_button->window);
			}

			if (wPreferences.new_style == TS_NEW)
				updateTitlebar(fwin);

			XMapRaised(dpy, fwin->titlebar->window);

			fwin->flags.need_texture_remake = 1;
		}
	}
	checkTitleSize(fwin);

	if (flags & WFF_RESIZEBAR) {
		fwin->bottom_width = RESIZEBAR_HEIGHT;

		if (!fwin->resizebar) {
			fwin->flags.resizebar = 1;
			fwin->resizebar = wCoreCreate(fwin->core, 0,
						      height + fwin->top_width, width, RESIZEBAR_HEIGHT);
			fwin->resizebar_corner_width = RESIZEBAR_CORNER_WIDTH;
			if (width < RESIZEBAR_CORNER_WIDTH * 2 + RESIZEBAR_MIN_WIDTH) {
				fwin->resizebar_corner_width = (width - RESIZEBAR_MIN_WIDTH) / 2;
				if (fwin->resizebar_corner_width < 0)
					fwin->resizebar_corner_width = 0;
			}

			XMapWindow(dpy, fwin->resizebar->window);
			XLowerWindow(dpy, fwin->resizebar->window);

			fwin->flags.need_texture_remake = 1;
		} else {
			if (height + fwin->top_width + fwin->bottom_width != fwin->core->height)
				wCoreConfigure(fwin->resizebar, 0, height + fwin->top_width,
					       width, RESIZEBAR_HEIGHT);
		}
	} else {
		fwin->bottom_width = 0;

		if (fwin->resizebar) {
			fwin->bottom_width = 0;
			wCoreDestroy(fwin->resizebar);
			fwin->resizebar = NULL;
		}
	}

	if (height + fwin->top_width + fwin->bottom_width != fwin->core->height && !(flags & WFF_IS_SHADED))
		wFrameWindowResize(fwin, width, height + fwin->top_width + fwin->bottom_width);

	if (flags & WFF_BORDER)
		XSetWindowBorderWidth(dpy, fwin->core->window, scr->frame_border_width);
	else
		XSetWindowBorderWidth(dpy, fwin->core->window, 0);

	/* setup object descriptors */
	if (fwin->titlebar) {
		fwin->titlebar->descriptor.handle_expose = handleExpose;
		fwin->titlebar->descriptor.parent = fwin;
		fwin->titlebar->descriptor.parent_type = WCLASS_FRAME;
		fwin->titlebar->descriptor.handle_mousedown = titlebarMouseDown;
	}

	if (fwin->resizebar) {
		fwin->resizebar->descriptor.handle_expose = handleExpose;
		fwin->resizebar->descriptor.parent = fwin;
		fwin->resizebar->descriptor.parent_type = WCLASS_FRAME;
		fwin->resizebar->descriptor.handle_mousedown = resizebarMouseDown;
	}

	if (fwin->left_button) {
		fwin->left_button->descriptor.handle_expose = handleExpose;
		fwin->left_button->descriptor.parent = fwin;
		fwin->left_button->descriptor.parent_type = WCLASS_FRAME;
		fwin->left_button->descriptor.handle_mousedown = buttonMouseDown;
	}

#ifdef XKB_BUTTON_HINT
	if (fwin->language_button) {
		fwin->language_button->descriptor.handle_expose = handleExpose;
		fwin->language_button->descriptor.parent = fwin;
		fwin->language_button->descriptor.parent_type = WCLASS_FRAME;
		fwin->language_button->descriptor.handle_mousedown = buttonMouseDown;
	}
#endif

	if (fwin->right_button) {
		fwin->right_button->descriptor.parent = fwin;
		fwin->right_button->descriptor.parent_type = WCLASS_FRAME;
		fwin->right_button->descriptor.handle_expose = handleExpose;
		fwin->right_button->descriptor.handle_mousedown = buttonMouseDown;
	}

	checkTitleSize(fwin);

	allocFrameBorderPixel(fwin, scr->frame_border_color, &fwin->border_pixel);
	allocFrameBorderPixel(fwin, scr->frame_focused_border_color, &fwin->focused_border_pixel);
	allocFrameBorderPixel(fwin, scr->frame_selected_border_color, &fwin->selected_border_pixel);

	if (flags & WFF_SELECTED) {
		if (fwin->selected_border_pixel)
			XSetWindowBorder(dpy, fwin->core->window, *fwin->selected_border_pixel);
	}
	else {
		if (fwin->flags.state == WS_FOCUSED) {
			if (fwin->focused_border_pixel)
				XSetWindowBorder(dpy, fwin->core->window, *fwin->focused_border_pixel);
		} else {
			if (fwin->border_pixel)
				XSetWindowBorder(dpy, fwin->core->window, *fwin->border_pixel);
		}
	}

	repaint(fwin);
}

void wFrameWindowDestroy(WFrameWindow * fwin)
{
	if (fwin->left_button)
		wCoreDestroy(fwin->left_button);

#ifdef XKB_BUTTON_HINT
	if (fwin->language_button)
		wCoreDestroy(fwin->language_button);
#endif

	if (fwin->right_button)
		wCoreDestroy(fwin->right_button);

	if (fwin->resizebar)
		wCoreDestroy(fwin->resizebar);

	if (fwin->titlebar)
		wCoreDestroy(fwin->titlebar);

	RemoveFromStackList(fwin->core);

	wCoreDestroy(fwin->core);

	if (fwin->title)
		wfree(fwin->title);

	/* those of the client */
	if (fwin->lbutton_image && !fwin->lbutton_image->shared)
		wPixmapDestroy(fwin->lbutton_image);
	if (fwin->rbutton_image && !fwin->rbutton_image->shared)
		wPixmapDestroy(fwin->rbutton_image);

	if (fwin->border_pixel)
		wfree(fwin->border_pixel);
	if (fwin->focused_border_pixel)
		wfree(fwin->focused_border_pixel);
	if (fwin->selected_border_pixel)
		wfree(fwin->selected_border_pixel);

	wfree(fwin);
}

void wFrameWindowChangeState(WFrameWindow * fwin, int state)
{
	if (fwin->flags.state == state)
		return;

	fwin->flags.state = state;

	if (fwin->flags.state == WS_FOCUSED) {
		if (fwin->focused_border_pixel)
			XSetWindowBorder(dpy, fwin->core->window, *fwin->focused_border_pixel);
	} else {
		if (fwin->border_pixel)
			XSetWindowBorder(dpy, fwin->core->window, *fwin->border_pixel);
	}
	wFrameWindowPaint(fwin);
}

/* After a change of the size. A frame that was never on the screen is painted
 * when it gets there. */
static void repaint(WFrameWindow *fwin)
{
	if (fwin->flags.painted && fwin->flags.need_texture_remake)
		wFrameWindowPaint(fwin);
}

static void updateTitlebar(WFrameWindow * fwin)
{
	int x, w;
	int theight;

	theight = WMFontHeight(*fwin->font) + (*fwin->title_clearance + TITLEBAR_EXTEND_SPACE) * 2;

	if (theight > *fwin->title_max_height)
		theight = *fwin->title_max_height;

	if (theight < *fwin->title_min_height)
		theight = *fwin->title_min_height;

	x = 0;
	w = fwin->core->width + 1;

	if (wPreferences.new_style == TS_NEW) {
		if (fwin->flags.hide_left_button || !fwin->left_button || fwin->flags.lbutton_dont_fit) {
			x = 0;
#ifdef XKB_BUTTON_HINT
			if (fwin->language_button)
				wCoreConfigure(fwin->language_button, 0, 0,
					       fwin->language_button->width, fwin->language_button->width);
#endif
		} else {
#ifdef XKB_BUTTON_HINT
			if (fwin->language_button)
				wCoreConfigure(fwin->language_button, fwin->left_button->width, 0,
					       fwin->language_button->width, fwin->language_button->width);
#endif
			x = fwin->left_button->width;
			w -= fwin->left_button->width;
		}
#ifdef XKB_BUTTON_HINT
		if (fwin->flags.hide_language_button || !fwin->language_button
		    || fwin->flags.languagebutton_dont_fit) {
		} else {
			x += fwin->language_button->width;
			w -= fwin->language_button->width;
		}
#endif
	}
#ifdef XKB_BUTTON_HINT
	else {
		int bsize = theight - 7;
		if (wPreferences.new_style == TS_NEXT)
			bsize -= 1;
		if (fwin->flags.hide_left_button || !fwin->left_button || fwin->flags.lbutton_dont_fit) {
			if (fwin->language_button)
				wCoreConfigure(fwin->language_button, 3, (theight - bsize) / 2,
					       fwin->language_button->width, fwin->language_button->width);
		} else {
			if (fwin->language_button)
				wCoreConfigure(fwin->language_button,
					       6 + fwin->left_button->width, (theight - bsize) / 2,
					       fwin->language_button->width, fwin->language_button->width);
		}
	}
#endif

	if (wPreferences.new_style == TS_NEW) {
		if (!fwin->flags.hide_right_button && fwin->right_button && !fwin->flags.rbutton_dont_fit)
			w -= fwin->right_button->width;
	}

	if (wPreferences.new_style == TS_NEW || fwin->titlebar->width != w)
		fwin->flags.need_texture_remake = 1;

	wCoreConfigure(fwin->titlebar, x, 0, w, theight);
}

void wFrameWindowHideButton(WFrameWindow * fwin, int flags)
{
	if ((flags & WFF_RIGHT_BUTTON) && fwin->right_button) {
		XUnmapWindow(dpy, fwin->right_button->window);
		fwin->flags.hide_right_button = 1;
	}

	if ((flags & WFF_LEFT_BUTTON) && fwin->left_button) {
		XUnmapWindow(dpy, fwin->left_button->window);
		fwin->flags.hide_left_button = 1;
	}
#ifdef XKB_BUTTON_HINT
	if ((flags & WFF_LANGUAGE_BUTTON) && fwin->language_button) {
		XUnmapWindow(dpy, fwin->language_button->window);
		fwin->flags.hide_language_button = 1;
	}
#endif

	if (fwin->titlebar) {
		updateTitlebar(fwin);
		if (fwin->flags.painted)
			wFrameWindowPaint(fwin);
		checkTitleSize(fwin);
	}
}

void wFrameWindowShowButton(WFrameWindow * fwin, int flags)
{
	if ((flags & WFF_RIGHT_BUTTON) && fwin->right_button && fwin->flags.hide_right_button) {

		if (!fwin->flags.rbutton_dont_fit)
			XMapWindow(dpy, fwin->right_button->window);

		fwin->flags.hide_right_button = 0;
	}
#ifdef XKB_BUTTON_HINT
	if ((flags & WFF_LANGUAGE_BUTTON) && fwin->language_button && fwin->flags.hide_language_button) {

		if (!fwin->flags.languagebutton_dont_fit)
			XMapWindow(dpy, fwin->language_button->window);

		fwin->flags.hide_language_button = 0;
	}
#endif

	if ((flags & WFF_LEFT_BUTTON) && fwin->left_button && fwin->flags.hide_left_button) {

		if (!fwin->flags.lbutton_dont_fit)
			XMapWindow(dpy, fwin->left_button->window);

		fwin->flags.hide_left_button = 0;
	}

	if (fwin->titlebar) {
		updateTitlebar(fwin);
		if (fwin->flags.painted)
			wFrameWindowPaint(fwin);
		checkTitleSize(fwin);
	}
}

static void reconfigure(WFrameWindow * fwin, int x, int y, int width, int height, Bool dontMove)
{
	int k = (wPreferences.new_style == TS_NEW ? 4 : 3);
	int resizedHorizontally = 0;

	if (dontMove)
		XResizeWindow(dpy, fwin->core->window, width, height);
	else
		XMoveResizeWindow(dpy, fwin->core->window, x, y, width, height);

	if (fwin->core->width != width) {
		fwin->flags.need_texture_remake = 1;
		resizedHorizontally = 1;
	}

	fwin->core->width = width;
	fwin->core->height = height;

	if (fwin->titlebar && resizedHorizontally) {
		/* Check if the titlebar is wide enough to hold the buttons.
		 * Temporarily remove them if can't
		 */
		if (fwin->left_button) {
			if (width < fwin->top_width * k && !fwin->flags.lbutton_dont_fit) {
				if (!fwin->flags.hide_left_button)
					XUnmapWindow(dpy, fwin->left_button->window);

				fwin->flags.lbutton_dont_fit = 1;
			} else if (width >= fwin->top_width * k && fwin->flags.lbutton_dont_fit) {
				if (!fwin->flags.hide_left_button)
					XMapWindow(dpy, fwin->left_button->window);

				fwin->flags.lbutton_dont_fit = 0;
			}
		}
#ifdef XKB_BUTTON_HINT
		if (fwin->language_button) {
			if (width < fwin->top_width * k && !fwin->flags.languagebutton_dont_fit) {
				if (!fwin->flags.hide_language_button)
					XUnmapWindow(dpy, fwin->language_button->window);

				fwin->flags.languagebutton_dont_fit = 1;
			} else if (width >= fwin->top_width * k && fwin->flags.languagebutton_dont_fit) {
				if (!fwin->flags.hide_language_button)
					XMapWindow(dpy, fwin->language_button->window);

				fwin->flags.languagebutton_dont_fit = 0;
			}
		}
#endif

		if (fwin->right_button) {
			if (width < fwin->top_width * 2 && !fwin->flags.rbutton_dont_fit) {
				if (!fwin->flags.hide_right_button)
					XUnmapWindow(dpy, fwin->right_button->window);

				fwin->flags.rbutton_dont_fit = 1;
			} else if (width >= fwin->top_width * 2 && fwin->flags.rbutton_dont_fit) {
				if (!fwin->flags.hide_right_button)
					XMapWindow(dpy, fwin->right_button->window);

				fwin->flags.rbutton_dont_fit = 0;
			}
		}

		if (wPreferences.new_style == TS_NEW) {
			if (fwin->right_button)
				XMoveWindow(dpy, fwin->right_button->window,
					    width - fwin->right_button->width + 1, 0);
		} else {
			if (fwin->right_button)
				XMoveWindow(dpy, fwin->right_button->window,
					    width - fwin->right_button->width - 3,
					    (fwin->titlebar->height - fwin->right_button->height) / 2);
		}
		updateTitlebar(fwin);
		checkTitleSize(fwin);
	}

	if (fwin->resizebar) {
		wCoreConfigure(fwin->resizebar, 0,
			       fwin->core->height - fwin->resizebar->height,
			       fwin->core->width, fwin->resizebar->height);

		fwin->resizebar_corner_width = RESIZEBAR_CORNER_WIDTH;
		if (fwin->core->width < RESIZEBAR_CORNER_WIDTH * 2 + RESIZEBAR_MIN_WIDTH)
			fwin->resizebar_corner_width = fwin->core->width / 2;
	}

	repaint(fwin);
}

void wFrameWindowConfigure(WFrameWindow * fwin, int x, int y, int width, int height)
{
	reconfigure(fwin, x, y, width, height, False);
}

void wFrameWindowResize(WFrameWindow * fwin, int width, int height)
{
	reconfigure(fwin, 0, 0, width, height, True);
}

int wFrameWindowChangeTitle(WFrameWindow *fwin, const char *new_title)
{
	if (new_title == NULL)
		return 0;

	/* check if the title is the same as before */
	if (fwin->title) {
		if (strcmp(fwin->title, new_title) == 0)
			return 0;
	}

	if (fwin->title)
		wfree(fwin->title);

	fwin->title = wstrdup(new_title);

	if (fwin->titlebar)
		wFrameWindowPaint(fwin);

	checkTitleSize(fwin);

	return 1;
}

/*********************************************************************/

/* The server repaints what it already has. */
static void handleExpose(WObjDescriptor * desc, XEvent * event)
{
	WFrameWindow *fwin = (WFrameWindow *) desc->parent;

	/* Parameter not used, but tell the compiler that it is ok */
	(void) event;

	if (fwin->flags.need_texture_remake)
		wFrameWindowPaint(fwin);
}

static void checkTitleSize(WFrameWindow * fwin)
{
	int width;

	if (!fwin->title) {
		fwin->flags.incomplete_title = 0;
		return;
	}

	if (!fwin->titlebar) {
		fwin->flags.incomplete_title = 1;
		return;
	} else {
		width = fwin->titlebar->width - 6 - 6;
	}

	if (wPreferences.new_style != TS_NEW) {
		if (fwin->left_button && !fwin->flags.hide_left_button && !fwin->flags.lbutton_dont_fit)
			width -= fwin->left_button->width + 3;

#ifdef XKB_BUTTON_HINT
		if (fwin->language_button && !fwin->flags.hide_language_button
		    && !fwin->flags.languagebutton_dont_fit)
			width -= fwin->language_button->width + 3;
#endif

		if (fwin->right_button && !fwin->flags.hide_right_button && !fwin->flags.rbutton_dont_fit)
			width -= fwin->right_button->width + 3;
	}

	if (WMWidthOfString(*fwin->font, fwin->title, strlen(fwin->title)) > width)
		fwin->flags.incomplete_title = 1;
	else
		fwin->flags.incomplete_title = 0;
}

static void titlebarMouseDown(WObjDescriptor * desc, XEvent * event)
{
	WFrameWindow *fwin = desc->parent;
	WCoreWindow *titlebar = desc->self;

	if (IsDoubleClick(fwin->core->screen_ptr, event)) {
		if (fwin->on_dblclick_titlebar)
			(*fwin->on_dblclick_titlebar) (titlebar, fwin->child, event);
	} else {
		if (fwin->on_mousedown_titlebar)
			(*fwin->on_mousedown_titlebar) (titlebar, fwin->child, event);
	}
}

static void resizebarMouseDown(WObjDescriptor * desc, XEvent * event)
{
	WFrameWindow *fwin = desc->parent;
	WCoreWindow *resizebar = desc->self;

	if (fwin->on_mousedown_resizebar)
		(*fwin->on_mousedown_resizebar) (resizebar, fwin->child, event);
}

static void buttonMouseDown(WObjDescriptor * desc, XEvent * event)
{
	WFrameWindow *fwin = desc->parent;
	WCoreWindow *button = desc->self;
	XEvent ev;
	int done = 0, execute = 1;
	int clickButton = event->xbutton.button;

	if (IsDoubleClick(fwin->core->screen_ptr, event)) {
		if (button == fwin->right_button && fwin->on_dblclick_right)
			(*fwin->on_dblclick_right) (button, fwin->child, event);

		return;
	}

#ifdef XKB_BUTTON_HINT
	if (button == fwin->language_button && !wPreferences.modelock)
		return;
#endif

	wFrameWindowPaintButton(fwin, button, True);

	while (!done) {
		WMMaskEvent(dpy, LeaveWindowMask | EnterWindowMask | ButtonReleaseMask
			    | ButtonPressMask | ExposureMask, &ev);
		switch (ev.type) {
		case LeaveNotify:
			execute = 0;
			wFrameWindowPaintButton(fwin, button, False);
			break;

		case EnterNotify:
			execute = 1;
			wFrameWindowPaintButton(fwin, button, True);
			break;

		case ButtonPress:
			break;

		case ButtonRelease:
			if (ev.xbutton.button == clickButton)
				done = 1;
			break;

		default:
			WMHandleEvent(&ev);
		}
	}
	wFrameWindowPaintButton(fwin, button, False);

	if (execute) {
		if (button == fwin->left_button) {
			if (fwin->on_click_left)
				(*fwin->on_click_left) (button, fwin->child, &ev);
		} else if (button == fwin->right_button) {
			if (fwin->on_click_right)
				(*fwin->on_click_right) (button, fwin->child, &ev);
		}
#ifdef XKB_BUTTON_HINT
		else if (button == fwin->language_button) {
			if (fwin->on_click_language)
				(*fwin->on_click_language) (button, fwin->child, &ev);
		}
#endif

	}
}
