/* keytree.h - Trie (prefix tree) for key-chain bindings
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

#ifndef WMKEYTREE_H
#define WMKEYTREE_H

#include <X11/Xlib.h>

/*
 * Each key in a binding sequence occupies one node in the trie.
 * Internal nodes (first_child != NULL) represent a prefix that has been
 * typed so far, leaf nodes carry the action payload.
 */

typedef enum {
	WKN_WKBD,   /* action: wKeyBindings command (WKBD_* index) */
	WKN_MENU    /* action: root-menu entry callback */
} WKeyActionType;

/*
 * A single action attached to a trie leaf node. Multiple actions may share
 * the same key sequence and are chained through the 'next' pointer, allowing
 * one key press to trigger several commands simultaneously.
 */
typedef struct WKeyAction {
	WKeyActionType type;
	union {
		int wkbd_idx;   /* WKN_WKBD: WKBD_* enum value */
		struct {
			void *menu;   /* WKN_MENU: cast to WMenu */
			void *entry;  /* WKN_MENU: cast to WMenuEntry */
		} menu;
	} u;
	struct WKeyAction *next;  /* next action for this key sequence, or NULL */
} WKeyAction;

typedef struct WKeyNode {
	unsigned int  modifier;
	KeyCode keycode;

	WKeyAction *actions;   /* non-NULL only for leaf nodes (first_child == NULL) */

	struct WKeyNode *parent;
	struct WKeyNode *first_child;   /* first key of next step in chain */
	struct WKeyNode *next_sibling;  /* alternative binding at same depth */
} WKeyNode;

/* Global trie root */
extern WKeyNode *wKeyTreeRoot;

#endif /* WMKEYTREE_H */
