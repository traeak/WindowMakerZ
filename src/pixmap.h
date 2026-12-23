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
#ifndef WMPIXMAP_H_
#define WMPIXMAP_H_

#include <stdbool.h>

#include "screen.h"

typedef struct WPixmap {
    Pixmap image;		       /* icon image */
    Pixmap mask;		       /* icon mask */
    struct RImage *picture;	       /* for what is drawn in memory */
    int width, height;		       /* size of pixmap */
    int depth;			       /* depth of pixmap */
    bool shared;	       /* if pixmaps should be kept
                                        * when structure is freed */
    bool client_owned;
    bool client_owned_mask;
} WPixmap;


WPixmap *wPixmapCreate(Pixmap image, Pixmap mask);

WPixmap *wPixmapCreateFromClient(WScreen *scr, Pixmap image, Pixmap mask);

WPixmap *wPixmapCreateFromXPMData(WScreen *scr, char **data);

WPixmap *wPixmapCreateFromXBMData(const unsigned char *data, int width, int height);
void wPixmapDestroy(WPixmap *pix);

#endif
