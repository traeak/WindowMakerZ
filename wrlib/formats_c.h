/* What the files for the image formats need from C */
#include <stdio.h>
#include <stdlib.h>
#include <setjmp.h>
#include <png.h>
#include <jpeglib.h>
#ifdef USE_JXL
#include <jxl/decode.h>
#endif
#ifdef USE_WEBP
#include <webp/decode.h>
#endif
