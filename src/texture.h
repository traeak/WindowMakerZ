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

#ifndef WMTEXTURE_H_
#define WMTEXTURE_H_

#include "screen.h"
#include "wcore.h"

/* texture relief */
#define WREL_SUNKEN	1

/* texture types */

#define WTEX_FUNCTION	((1<<14)|WREL_BORDER_MASK)

typedef struct {
    short type;			       /* type of texture */
    char subtype;		       /* subtype of the texture */
    RColor color;		       /* default background color */
} WTexAny;

typedef struct WTexSolid {
    short type;
    char subtype;
    RColor normal;

    RColor light;
    RColor dim;
    RColor dark;
} WTexSolid;

typedef struct WTexGradient {
    short type;
    char subtype;
    RColor normal;

    RColor color1;
    RColor color2;
} WTexGradient;

typedef struct WTexMGradient {
    short type;
    char subtype;
    RColor normal;

    RColor **colors;
} WTexMGradient;

typedef struct WTexIGradient {
    short type;
    char dummy;
    RColor normal;

    RColor colors1[2];
    RColor colors2[2];
    int thickness1;
    int thickness2;
} WTexIGradient;

typedef struct WTexPixmap {
    short type;
    char subtype;
    RColor normal;

    struct RImage *pixmap;
} WTexPixmap;

typedef struct WTexTGradient {
    short type;
    char subtype;
    RColor normal;

    RColor color1;
    RColor color2;
    struct RImage *pixmap;
    int opacity;
} WTexTGradient;

typedef struct WTexFunction {
    short type;
    char subtype;
    RColor normal;

    void *handle;
    RImage *(*render) (int, char**, int, int, int);
    int argc;
    char **argv;
} WTexFunction;

typedef union WTexture {
    WTexAny any;
    WTexSolid solid;
    WTexGradient gradient;
    WTexIGradient igradient;
    WTexMGradient mgradient;
    WTexPixmap pixmap;
    WTexTGradient tgradient;
    WTexFunction function;
} WTexture;

#endif
