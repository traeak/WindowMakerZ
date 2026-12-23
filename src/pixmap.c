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

#include <wraster.h>

#include <stdlib.h>
#include <string.h>
#include "WindowMaker.h"
#include "pixmap.h"

/*
 *----------------------------------------------------------------------
 * wPixmapCreateFromXPMData--
 * 	Creates a WPixmap structure and initializes it with the supplied
 * XPM structure data.
 *
 * Returns:
 * 	A WPixmap structure or NULL on failure.
 *
 * Notes:
 * 	There is only a picture, no Pixmap
 *----------------------------------------------------------------------
 */
WPixmap *wPixmapCreateFromXPMData(WScreen * scr, char **data)
{
	RImage *image;
	WPixmap *pix;

	image = RGetImageFromXPMData(scr->rcontext, data);
	if (!image)
		return NULL;

	pix = wmalloc(sizeof(WPixmap));

	pix->picture = image;
	pix->width = image->width;
	pix->height = image->height;

	return pix;
}

/* The bits become the alpha channel of a picture, there is no Pixmap. */
WPixmap *wPixmapCreateFromXBMData(const unsigned char *data, int width, int height)
{
	WPixmap *pix;
	RImage *image;
	int x, y;

	image = RCreateImage(width, height, True);
	if (!image)
		return NULL;

	for (y = 0; y < height; y++) {
		const unsigned char *row = data + y * ((width + 7) / 8);

		for (x = 0; x < width; x++) {
			unsigned char *pixel = image->data + (y * width + x) * 4;

			memset(pixel, 0, 3);
			pixel[3] = (row[x / 8] >> (x % 8)) & 1 ? 255 : 0;
		}
	}

	pix = wmalloc(sizeof(WPixmap));
	pix->picture = image;
	pix->width = width;
	pix->height = height;
	return pix;
}

WPixmap *wPixmapCreate(Pixmap image, Pixmap mask)
{
	WPixmap *pix;
	Window foo;
	int bar;
	unsigned int width, height, depth, baz;

	pix = wmalloc(sizeof(WPixmap));
	pix->image = image;
	pix->mask = mask;
	if (!XGetGeometry(dpy, image, &foo, &bar, &bar, &width, &height, &baz, &depth)) {
		wwarning("XGetGeometry() failed during wPixmapCreate()");
		wfree(pix);
		return NULL;
	}
	pix->width = width;
	pix->height = height;
	pix->depth = depth;
	return pix;
}

/* A picture of what a client provides. Its pixmaps remain its own. */
WPixmap *wPixmapCreateFromClient(WScreen *scr, Pixmap image, Pixmap mask)
{
	WPixmap *pix = wPixmapCreate(image, mask);

	if (!pix)
		return NULL;

	pix->client_owned = 1;
	pix->client_owned_mask = 1;
	/* a bitmap only says where there is something */
	if (mask == None && pix->depth == 1)
		mask = image;
	pix->picture = RCreateImageFromDrawable(scr->rcontext, image, mask);
	if (!pix->picture) {
		wPixmapDestroy(pix);
		return NULL;
	}
	return pix;
}

/*
 *----------------------------------------------------------------------
 * wPixmapDestroy--
 * 	Destroys a WPixmap structure and the pixmap/mask it holds.
 *
 * Returns:
 * 	None
 *----------------------------------------------------------------------
 */
void wPixmapDestroy(WPixmap * pix)
{
	if (!pix->shared) {
		if (pix->mask && !pix->client_owned_mask) {
			XFreePixmap(dpy, pix->mask);
		}

		if (pix->image && !pix->client_owned) {
			XFreePixmap(dpy, pix->image);
		}

		if (pix->picture)
			RReleaseImage(pix->picture);
	}
	wfree(pix);
}
