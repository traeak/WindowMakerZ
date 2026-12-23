/* keyboard.h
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

#ifndef WMKEYBOARD_H
#define WMKEYBOARD_H

#include "eventqueue.h"

/* See x11/keyboard.zig */

KeySym wKeysymNamed(const char *name);
const char *wKeysymName(KeySym symbol);
KeyCode wKeycodeOf(KeySym symbol);
/* Without modifiers */
KeySym wKeysymOf(KeyCode key);
KeySym wKeysymOfEvent(WEvent *event);
/* With them */
KeySym wKeysymTyped(WEvent *event);
int wTextOfKey(WEvent *event, char *buffer, int size);

void wReadModifiers(void);
/* -1 if there is none */
int wModifierNamed(const char *name);
const char *wModifierLabel(int mask);

int wLanguage(void);
void wUseLanguage(int group);
/* -1 if it is not known */
int wNextLanguage(int group);
void wLanguageLabel(int group, char *label);

#endif
