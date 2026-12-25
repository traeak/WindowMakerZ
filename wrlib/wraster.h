/*
 * Raster graphics library
 *
 * Copyright (c) 1997-2003 Alfredo K. Kojima
 *
 *  This library is free software; you can redistribute it and/or
 *  modify it under the terms of the GNU Library General Public
 *  License as published by the Free Software Foundation; either
 *  version 2 of the License, or (at your option) any later version.
 *
 *  This library is distributed in the hope that it will be useful,
 *  but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 *  Library General Public License for more details.
 *
 *  You should have received a copy of the GNU Library General Public
 *  License along with this library; if not, see
 *  <https://www.gnu.org/licenses/>.
 */

/*
 * Environment variables:
 *
 * WRASTER_GAMMA <rgamma>/<ggamma>/<bgamma>
 * gamma correction value. Must be  greater than 0
 * Only for PNG images, which use the average.
 *
 * Default:
 * WRASTER_GAMMA 1/1/1
 *
 *
 * If you want a specific value for a screen, append the screen number
 * preceded by a hash to the variable name as in
 * WRASTER_GAMMA#1
 * for screen number 1
 */

#ifndef RLRASTER_H_
#define RLRASTER_H_


/* version of the header for the library */
#define WRASTER_HEADER_VERSION	25


#include <X11/Xlib.h>
#include <X11/Xutil.h>


/*
 * Define some macro to provide attributes for the compiler
 *
 * These attributes help producing better code and/or detecting bugs, however not all compiler support them
 * as they are not standard.
 * Because we're a public API header, we can't count on autoconf to detect them for us, so we use that #if
 * mechanism and define an internal macro appropriately. Please note that the macro are not considered being
 * part of the public API.
 */
#if __GNUC__ >= 3
/* Apparently introduced in GCC 3.0.x */
/* Function returns newly allocated memory that does not alias any existing variable */
#define __wrlib_nonalias         __attribute__ ((malloc))
#else
#define __wrlib_nonalias
#endif

#if __GNUC__ > 3 || (__GNUC__ == 3 && __GNUC_MINOR__ >= 3)
/* Apparently introduced in GCC 3.3.x */
/* The argument at index #i must not be NULL */
#define __wrlib_nonnull(...)     __attribute__ ((nonnull(__VA_ARGS__)))
#else
#define __wrlib_nonnull(argidx)
#endif

#if __GNUC__ > 3 || (__GNUC__ == 3 && __GNUC_MINOR__ >= 4)
/* Apparently introduced in GCC 3.4.x */
/* The return value of this function *must* be checked/used */
#define __wrlib_useresult        __attribute__ ((warn_unused_result))
#else
#define __wrlib_useresult
#endif


#ifdef __cplusplus
extern "C" {
#endif /* __cplusplus */

/* RBestMatchRendering or RDitheredRendering */
#define RC_RenderMode 		(1<<0)

/* do gamma correction */
#define RC_GammaCorrection	(1<<2)

/* visual id to use */
#define RC_VisualID		(1<<3)

/* use default instead of best visual */
#define RC_DefaultVisual	(1<<5)



/* image display modes */
typedef enum {
	RDitheredRendering = 0,
	RBestMatchRendering = 1
} RRenderingMode;


typedef struct RContextAttributes {
    int flags;
    RRenderingMode render_mode;
    float rgamma;		       /* gamma correction for red, */
    float ggamma;		       /* green, */
    float bgamma;		       /* and blue */
    VisualID visualid;	       /* visual ID to use */
} RContextAttributes;


/*
 * describes a screen in terms of depth, visual, and if we should do
 * dithering. The visual is always TrueColor.
 */
typedef struct RContext {
    Display *dpy;
    int screen_number;
    Colormap cmap;

    RContextAttributes *attribs;

    GC copy_gc;

    Visual *visual;
    int depth;
    Window drawable;               /* window to pass for XCreatePixmap().*/
    /* generally = root */

    unsigned long black;
    unsigned long white;

    int red_offset;		       /* lowest bit in a pixel */
    int green_offset;
    int blue_offset;
} RContext;


typedef struct RColor {
    unsigned char red;
    unsigned char green;
    unsigned char blue;
    unsigned char alpha;
} RColor;


typedef struct RHSVColor {
    unsigned short hue;	       /* 0-359 */
    unsigned char saturation;      /* 0-255 */
    unsigned char value;	       /* 0-255 */
} RHSVColor;



/* image formats */
enum RImageFormat {
    RRGBFormat,
    RRGBAFormat
};


/*
 * internal 24bit+alpha image representation
 */
typedef struct RImage {
    unsigned char *data;       /* image data RGBA or RGB */
    int width, height;	   /* size of the image */
    enum RImageFormat format;
    int refCount;
} RImage;


/* a color with an alpha of 255 replaces what is there, whatever the operation */
typedef enum {
    RNormalOperation,	       /* same as combine */
    RAddOperation,
    RSubtractOperation
} RPixelOperation;


enum {
    RSunkenBevel	= -1,
    RNoBevel	= 0,
    RRaisedBevel	= 1
};
/* bw compat */
#define RBEV_SUNKEN	RSunkenBevel
/* 1 pixel wide */
#define RBEV_RAISED	RRaisedBevel
/* 1 pixel wide on top/left 2 on bottom/right */
#define RBEV_RAISED2	2
/* 2 pixel width */
#define RBEV_RAISED3	3

typedef enum {
    RHorizontalGradient = 2,
    RVerticalGradient = 3,
    RDiagonalGradient = 4
} RGradientStyle;
/* for backwards compatibility */
#define RGRD_HORIZONTAL  RHorizontalGradient
#define RGRD_VERTICAL 	RVerticalGradient
#define RGRD_DIAGONAL	RDiagonalGradient


/*
 * How an image can be flipped, for RFlipImage
 *
 * Values are actually bit-mask which can be OR'd
 */
#define RHorizontalFlip	0x0001
#define RVerticalFlip	0x0002


/* error codes */
#define RERR_NONE		0
#define RERR_OPEN	 	1      /* cant open file */
#define RERR_READ		2      /* error reading from file */
#define RERR_WRITE		3      /* error writing to file */
#define RERR_NOMEMORY		4      /* out of memory */
#define RERR_NOCOLOR		5      /* out of color cells */
#define RERR_BADIMAGEFILE	6      /* image file is corrupted or invalid */
#define RERR_BADFORMAT		7      /* image file format is unknown */
#define RERR_BADINDEX		8      /* no such image index in file */

#define RERR_BADVISUALID	16     /* invalid visual ID requested for context */
#define RERR_NOTRUECOLOR	17     /* the screen or visual is not TrueColor */

#define RERR_XERROR		127    /* internal X error */
#define RERR_INTERNAL		128    /* should not happen */


/*
 * Cleaning before application exit
 */
void RShutdown(void);

/*
 * Returns a NULL terminated array of strings containing the
 * supported formats, such as: XPM, PNG, JPEG, PPM
 * Do not free the returned data.
 */
char **RSupportedFileFormats(void)
	__wrlib_useresult;


char *RGetImageFileFormat(const char *file)
	__wrlib_useresult __wrlib_nonnull(1);

/*
 * Xlib contexts
 */
RContext *RCreateContext(Display *dpy, int screen_number,
                         const RContextAttributes *attribs)
	__wrlib_useresult __wrlib_nonalias __wrlib_nonnull(1);

void RDestroyContext(RContext *context);

Bool RGetClosestXColor(RContext *context, const RColor *color, XColor *retColor)
	__wrlib_nonnull(1, 2, 3);

/*
 * RImage creation
 */
RImage *RCreateImage(unsigned width, unsigned height, int alpha)
	__wrlib_useresult __wrlib_nonalias;

RImage *RCreateImageFromXImage(RContext *context, XImage *image, XImage *mask)
	__wrlib_useresult __wrlib_nonalias __wrlib_nonnull(1, 2);

RImage *RCreateImageFromDrawable(RContext *context, Drawable drawable,
                                 Pixmap mask)
	__wrlib_useresult __wrlib_nonalias __wrlib_nonnull(1);

RImage *RLoadImage(RContext *context, const char *file, int index)
	__wrlib_useresult __wrlib_nonalias __wrlib_nonnull(1, 2);

RImage* RRetainImage(RImage *image);

void RReleaseImage(RImage *image)
	__wrlib_nonnull(1);

RImage *RGetImageFromXPMData(RContext *context, char **xpmData)
	__wrlib_useresult __wrlib_nonalias __wrlib_nonnull(1, 2);

/*
 * RImage storing
 */
Bool RSaveImage(RImage *image, const char *filename, const char *format)
	__wrlib_nonnull(1, 2, 3);

Bool RSaveRawImage(RImage *image, const char *format, unsigned char **out_buf, size_t *out_size)
	__wrlib_nonnull(1, 2, 3, 4);

Bool RSaveTitledImage(RImage *image, const char *filename, const char *format, const char *title)
	__wrlib_nonnull(1, 2, 3);

/*
 * Area manipulation
 */
RImage *RCloneImage(RImage *image)
	__wrlib_useresult __wrlib_nonalias __wrlib_nonnull(1);

RImage *RGetSubImage(RImage *image, int x, int y, unsigned width,
                     unsigned height)
	__wrlib_useresult __wrlib_nonalias __wrlib_nonnull(1);

void RCombineImageWithColor(RImage *image, const RColor *color)
	__wrlib_nonnull(1, 2);

void RCombineArea(RImage *image, RImage *src, int sx, int sy, unsigned width,
                  unsigned height, int dx, int dy)
	__wrlib_nonnull(1, 2);

void RCopyArea(RImage *image, RImage *src, int sx, int sy, unsigned width,
               unsigned height, int dx, int dy)
	__wrlib_nonnull(1, 2);

void RCombineImagesWithOpaqueness(RImage *image, RImage *src, int opaqueness)
	__wrlib_nonnull(1, 2);

void RCombineAreaWithOpaqueness(RImage *image, RImage *src, int sx, int sy,
                                unsigned width, unsigned height, int dx, int dy,
                                int opaqueness)
	__wrlib_nonnull(1, 2);

RImage *RScaleImage(RImage *image, unsigned new_width, unsigned new_height)
	__wrlib_useresult __wrlib_nonalias;

RImage *RSmoothScaleImage(RImage *src, unsigned new_width,
                          unsigned new_height)
	__wrlib_useresult __wrlib_nonalias __wrlib_nonnull(1);

RImage *RRotateImage(RImage *image, float angle)
	__wrlib_useresult __wrlib_nonalias __wrlib_nonnull(1);

RImage *RFlipImage(RImage *image, int mode)
	__wrlib_useresult __wrlib_nonalias;

RImage *RMakeTiledImage(RImage *tile, unsigned width, unsigned height)
	__wrlib_useresult __wrlib_nonalias __wrlib_nonnull(1);

RImage* RMakeCenteredImage(RImage *image, unsigned width, unsigned height,
                           const RColor *color)
	__wrlib_useresult __wrlib_nonalias __wrlib_nonnull(1, 4);

/*
 * Drawing
 */
Bool RGetPixel(RImage *image, int x, int y, RColor *color)
	__wrlib_nonnull(1, 4);

void RDrawLine(RImage *image, int x0, int y0, int x1, int y1, const RColor *color)
	__wrlib_nonnull(1, 6);

void ROperateLine(RImage *image, RPixelOperation operation, int x0, int y0, int x1, int y1,
                 const RColor *color)
	__wrlib_nonnull(1, 7);

void ROperateRectangle(RImage *image, RPixelOperation operation, int x0, int y0, int x1, int y1, const RColor *color)
	__wrlib_nonnull(1, 7);

/*
 * Color convertion
 */
void RRGBtoHSV(const RColor *color, RHSVColor *hsv)
	__wrlib_nonnull(1, 2);

void RHSVtoRGB(const RHSVColor *hsv, RColor *rgb)
	__wrlib_nonnull(1, 2);

/*
 * Painting
 */
void RClearImage(RImage *image, const RColor *color)
	__wrlib_nonnull(1, 2);

void RLightImage(RImage *image, const RColor *color)
	__wrlib_nonnull(1, 2);

void RFillImage(RImage *image, const RColor *color)
	__wrlib_nonnull(1, 2);

void RBevelImage(RImage *image, int bevel_type)
	__wrlib_nonnull(1);

RImage *RRenderGradient(unsigned width, unsigned height, const RColor *from,
                        const RColor *to, RGradientStyle style)
	__wrlib_nonalias __wrlib_useresult __wrlib_nonnull(3, 4);


RImage *RRenderMultiGradient(unsigned width, unsigned height, RColor **colors,
                             RGradientStyle style)
	__wrlib_nonalias __wrlib_useresult __wrlib_nonnull(3);


RImage *RRenderInterwovenGradient(unsigned width, unsigned height,
                                  RColor colors1[2], int thickness1,
                                  RColor colors2[2], int thickness2)
	__wrlib_nonalias __wrlib_useresult;


/*
 * Convertion into X Pixmaps
 */
int RConvertImage(RContext *context, RImage *image, Pixmap *pixmap)
	__wrlib_nonnull(1, 2, 3);

int RConvertImageMask(RContext *context, RImage *image, Pixmap *pixmap,
                      Pixmap *mask, int threshold)
	__wrlib_nonnull(1, 2, 3, 4);


/*
 * misc. utilities
 */
/* do not free the returned string! */
const char *RMessageForError(int errorCode)
	__wrlib_useresult;

/****** Global Variables *******/

extern int RErrorCode;

#ifdef __cplusplus
}
#endif /* __cplusplus */

/*
 * The definitions below are done for internal use only
 * We undef them so users of the library may not misuse them
 */
#undef __wrlib_nonalias
#undef __wrlib_nonnull
#undef __wrlib_useresult

#endif
