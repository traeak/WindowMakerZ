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


#ifndef WMPROPERTIES_H_
#define WMPROPERTIES_H_

#include "GNUstep.h"

/* See x11/properties.zig. Free the results with wfree(), and lists of strings
 * with wFreeStrings(). A property that has the wrong type counts as missing. */

long *wGetNumbers(Window window, Atom name, Atom type, int min, int *count);
long *wTakeNumbers(Window window, Atom name, Atom type, int min, int *count);
char *wGetText(Window window, Atom name, Atom type, int *length);
char *wTakeText(Window window, Atom name, Atom type, int *length);
Bool wGetStrings(Window window, Atom name, char ***list, int *count);
void wFreeStrings(char **list);
Bool wHasProperty(Window window, Atom name);

/* The numbers are long, Atom or Window */
void wSetNumbers(Window window, Atom name, Atom type, const void *numbers, int count);
void wSetNumber(Window window, Atom name, Atom type, long number);
void wSetText(Window window, Atom name, Atom type, const void *text, int length);
void wDeleteProperty(Window window, Atom name);

/* All that we want to know about a new window, at once */
void wAskForProperties(Window window);
void wForgetProperties(void);

Atom wAtom(const char *name);
/* For messages; the names of the last two calls stay */
const char *wAtomName(Atom atom);
void wAtoms(const char *const *names, int count, Atom *atoms);

char *wGetName(Window window);
char *wGetIconName(Window window);
Bool wGetCommand(Window window, char ***list, int *count);
void wSetCommand(Window window, char **list, int count);
XWMHints *wGetHints(Window window);
void wSetHints(Window window, XWMHints *hints);
void wSetClass(Window window, char *instance, char *class);
Bool wGetTransientFor(Window window, Window *owner);
void wSetIconSizes(Window root, int smallest, int largest);

int PropGetWindowState(Window window);

int PropGetNormalHints(Window window, XSizeHints *size_hints, int *pre_iccm);
void PropGetProtocols(Window window, WProtocols *prots);
int PropGetWMClass(Window window, char **wm_class, char **wm_instance);
int PropGetGNUstepWMAttr(Window window, GNUstepWMAttributes **attr);

void PropSetWMakerProtocols(Window root);
void PropCleanUp(Window root);
void PropSetIconTileHint(WScreen *scr, RImage *image);

Window PropGetClientLeader(Window window);

#endif
