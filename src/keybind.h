/*
 *  Window Maker window manager
 *
 *  Copyright (c) 1997-2003 Alfredo K. Kojima
 *  Copyright (c) 2014-2026 Window Maker Team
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

#ifndef WMKEYBIND_H
#define WMKEYBIND_H

typedef struct WShortKey {
    unsigned int modifier;   /* leader (or only) key modifier - always valid */
    KeyCode keycode;    /* leader (or only) key code - always valid */

	/* Key-chain support */
    int chain_length;
    unsigned int *chain_modifiers;   /* heap-allocated, NULL for single keys */
    KeyCode *chain_keycodes;    /* heap-allocated, NULL for single keys */
} WShortKey;

#endif /* WMKEYBIND_H */
