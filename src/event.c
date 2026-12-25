/* event.c - what happens after an event; x11/dispatch.zig calls these
 *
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

#include "wconfig.h"

#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <string.h>

#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/Xatom.h>
#ifdef USE_DOCK_XDND
#include "dragdrop.h"
#endif

#include "WindowMaker.h"
#include "input.h"
#include "objects.h"
#include "window.h"
#include "actions.h"
#include "client.h"
#include "main.h"
#include "cycling.h"
#include "keybind.h"
#include "application.h"
#include "stacking.h"
#include "defaults.h"
#include "dialog.h"
#include "workspace.h"
#include "dock.h"
#include "framewin.h"
#include "properties.h"
#include "balloon.h"
#include "xinerama.h"
#include "wmspec.h"
#include "rootmenu.h"
#include "colormap.h"
#include "screen.h"
#include "misc.h"
#include "event.h"
#include "winmenu.h"
#include "switchmenu.h"
#include "wsmap.h"

#define MOD_MASK wPreferences.modifier_mask

Bool IsDoubleClick(WScreen * scr, WEvent * event)
{
	if ((scr->last_click_time > 0) &&
	    (event->time - scr->last_click_time <= wPreferences.dblclick_time)
	    && (event->button == scr->last_click_button)
	    && (event->window == scr->last_click_window)) {

		scr->flags.next_click_is_not_double = 1;
		scr->last_click_time = 0;
		scr->last_click_window = event->window;

		return True;
	}
	return False;
}

static int matchWindow(const void *item, const void *cdata)
{
	return (((WFakeGroupLeader *) item)->origLeader == (Window) cdata);
}

void wMapRequested(Window parent, Window window)
{
	WWindow *wwin;
	WScreen *scr = NULL;

	wwin = wWindowFor(window);
	if (wwin != NULL) {
		if (wwin->flags.shaded) {
			wUnshadeWindow(wwin);
		}
		/* deiconify window */
		if (wwin->flags.miniaturized) {
			wDeiconifyWindow(wwin);
		} else if (wwin->flags.hidden) {
			Window leader = wwin->main_window;
			WApplication *wapp = wApplicationOf(leader);
			/* go to the last workspace that the user worked on the app */
			if (wapp) {
				wWorkspaceChange(wwin->screen_ptr, wapp->last_workspace);
				/* it may have quit meanwhile */
				wUnhideApplication(wApplicationOf(leader), False, False);
			} else {
				wUnhideWindow(wwin);
			}
		}
		return;
	}

	scr = wScreenForRootWindow(parent);

	wwin = wManageWindow(scr, window);

	/*
	 * This is to let the Dock know that the application it launched
	 * has already been mapped (eg: it has finished launching).
	 * It is not necessary for normally docked apps, but is needed for
	 * apps that were forcedly docked (like with dockit).
	 */
	if (scr->last_dock) {
		if (wwin && wwin->main_window != None && wwin->main_window != window)
			wDockTrackWindowLaunch(scr->last_dock, wwin->main_window);
		else
			wDockTrackWindowLaunch(scr->last_dock, window);
	}

	if (wwin) {
		wClientSetState(wwin, NormalState, None);
		if (wwin->flags.maximized) {
			wMaximizeWindow(wwin, wwin->flags.maximized,
					wGetHeadForWindow(wwin));
		}
		if (wwin->flags.shaded) {
			wwin->flags.shaded = 0;
			wwin->flags.skip_next_animation = 1;
			wShadeWindow(wwin);
		}
		if (wwin->flags.miniaturized) {
			wwin->flags.miniaturized = 0;
			wwin->flags.skip_next_animation = 1;
			wIconifyWindow(wwin);
		}
		if (wwin->flags.fullscreen) {
			wwin->flags.fullscreen = 0;
			wFullscreenWindow(wwin);
		}
		if (wwin->flags.hidden) {
			WApplication *wapp = wApplicationOf(wwin->main_window);

			wwin->flags.hidden = 0;
			wwin->flags.skip_next_animation = 1;
			if (wapp) {
				wHideApplication(wapp);
			}
		}
	}
}

void wWindowDestroyed(Window parent, Window window)
{
	WWindow *wwin;
	WApplication *app;
	WScreen *scr = wScreenForRootWindow(parent);
	int widx;

	wwin = wWindowFor(window);
	if (wwin) {
		wUnmanageWindow(wwin, False, True);
	}

	if (scr != NULL) {
		while ((widx = WMFindInArray(scr->fakeGroupLeaders, matchWindow, (void *)window)) != WANotFound) {
			WFakeGroupLeader *fPtr;

			fPtr = WMGetFromArray(scr->fakeGroupLeaders, widx);
			if (fPtr->retainCount > 0) {
				fPtr->retainCount--;
				if (fPtr->retainCount == 0 && fPtr->leader != None) {
					wDestroyFakeLeader(fPtr->leader);
					fPtr->leader = None;
					wSendRequests();
				}
			}
			fPtr->origLeader = None;
		}
	}

	app = wApplicationOf(window);
	if (app) {
		if (window == app->main_window) {
			app->refcount = 0;
			wwin = app->main_window_desc->screen_ptr->focused_window;
			while (wwin) {
				if (wwin->main_window == window) {
					wwin->main_window = None;
				}
				wwin = wwin->prev;
			}
		}
		wApplicationDestroy(app);
	}
}

static void executeWheelAction(WScreen *scr, WEvent *event, int action)
{
	WWindow *wwin;
	Bool next_direction;

	if (event->button == Button5 || event->button == Button6)
		next_direction = False;
	else
		next_direction = True;

	switch (action) {
	case WA_SWITCH_WORKSPACES:
		if (next_direction)
			wWorkspaceRelativeChange(scr, 1);
		else
			wWorkspaceRelativeChange(scr, -1);
		break;

	case WA_SWITCH_WINDOWS:
		wwin = scr->focused_window;
		if (next_direction)
			wWindowFocusNext(wwin, True);
		else
			wWindowFocusPrev(wwin, True);
		break;
	}
}

static void executeButtonAction(WScreen *scr, WEvent *event, int action)
{
	WWindow *wwin;

	switch (action) {
	case WA_SELECT_WINDOWS:
		wUnselectWindows(scr);
		wSelectWindows(scr, event);
		if (wPreferences.close_rootmenu_left_right_click){
			if (scr->root_menu) {
				wMenuDestroy(scr->root_menu, True);
				scr->root_menu = NULL;
				/* A new one, with its shortcuts */
				wRootMenuReparse(scr);
				wKeyTreeRebuild(scr);
			}
		}
		break;
	case WA_OPEN_APPMENU:
		OpenRootMenu(scr, event->x_root, event->y_root, False);
		/* ugly hack */
		if (scr->root_menu) {
			if (scr->root_menu->brother->flags.mapped)
				event->window = scr->root_menu->brother->frame->core->window;
			else
				event->window = scr->root_menu->frame->core->window;
		}
		break;
	case WA_OPEN_WINLISTMENU:
		OpenSwitchMenu(scr, event->x_root, event->y_root, False);
		if (scr->switch_menu) {
			if (scr->switch_menu->brother->flags.mapped)
				event->window = scr->switch_menu->brother->frame->core->window;
			else
				event->window = scr->switch_menu->frame->core->window;
		}
		break;
	case WA_MOVE_PREVWORKSPACE:
		wWorkspaceRelativeChange(scr, -1);
		break;
	case WA_MOVE_NEXTWORKSPACE:
		wWorkspaceRelativeChange(scr, 1);
		break;
	case WA_MOVE_PREVWINDOW:
		wwin = scr->focused_window;
		wWindowFocusPrev(wwin, True);
		break;
	case WA_MOVE_NEXTWINDOW:
		wwin = scr->focused_window;
		wWindowFocusNext(wwin, True);
		break;
	}
}

/* bindable */
void wButtonPressed(WEvent *event)
{
	WObjDescriptor *desc;
	WScreen *scr;

	scr = wScreenForRootWindow(event->root);
	if (!scr)
		return;

#ifdef BALLOON_TEXT
	wBalloonHide(scr);
#endif

	if (!wPreferences.disable_root_mouse && event->window == scr->root_win) {
		if (event->button == Button1 && wPreferences.mouse_button1 != WA_NONE) {
			executeButtonAction(scr, event, wPreferences.mouse_button1);
		} else if (event->button == Button2 && wPreferences.mouse_button2 != WA_NONE) {
			executeButtonAction(scr, event, wPreferences.mouse_button2);
		} else if (event->button == Button3 && wPreferences.mouse_button3 != WA_NONE) {
			executeButtonAction(scr, event, wPreferences.mouse_button3);
		} else if (event->button == Button8 && wPreferences.mouse_button8 != WA_NONE) {
			executeButtonAction(scr, event, wPreferences.mouse_button8);
		}else if (event->button == Button9 && wPreferences.mouse_button9 != WA_NONE) {
			executeButtonAction(scr, event, wPreferences.mouse_button9);
		} else if (event->button == Button4 && wPreferences.mouse_wheel_scroll != WA_NONE) {
			executeWheelAction(scr, event, wPreferences.mouse_wheel_scroll);
		} else if (event->button == Button5 && wPreferences.mouse_wheel_scroll != WA_NONE) {
			executeWheelAction(scr, event, wPreferences.mouse_wheel_scroll);
		} else if (event->button == Button6 && wPreferences.mouse_wheel_tilt != WA_NONE) {
			executeWheelAction(scr, event, wPreferences.mouse_wheel_tilt);
		} else if (event->button == Button7 && wPreferences.mouse_wheel_tilt != WA_NONE) {
			executeWheelAction(scr, event, wPreferences.mouse_wheel_tilt);
		}
	}

	desc = NULL;
	if (!(desc = wObjectOf(event->subwindow))) {
		if (!(desc = wObjectOf(event->window))) {
			return;
		}
	}

	if (desc->parent_type == WCLASS_WINDOW) {
		wWaitForServer();

		if (event->state & ( MOD_MASK | ControlMask )) {
			wReleasePointer();
		} else {
			/*      if (wPreferences.focus_mode == WKF_CLICK) { */
			if (wPreferences.ignore_focus_click) {
				wReleasePointer();
			}
			wPassClickOn();
			/*      } */
		}
		wWaitForServer();
	} else if (desc->parent_type == WCLASS_APPICON
		   || desc->parent_type == WCLASS_MINIWINDOW || desc->parent_type == WCLASS_DOCK_ICON) {
		if (event->state & MOD_MASK) {
			wWaitForServer();
			wReleasePointer();
			wWaitForServer();
		}
	}

	if (desc->handle_mousedown != NULL) {
		(*desc->handle_mousedown) (desc, event);
	}

	/* save double-click information */
	if (scr->flags.next_click_is_not_double) {
		scr->flags.next_click_is_not_double = 0;
	} else {
		scr->last_click_time = event->time;
		scr->last_click_button = event->button;
		scr->last_click_window = event->window;
	}
}

void wWindowMapped(Window window)
{
	WWindow *wwin;

	wwin = wWindowFor(window);
	if (wwin && wwin->client_win == window) {
		if (wwin->flags.miniaturized) {
			wDeiconifyWindow(wwin);
		} else {
			wGrabServer();
			wWindowMap(wwin);
			wClientSetState(wwin, NormalState, None);
			wUngrabServer();
		}
	}
}

void wWindowUnmapped(Window parent, Window window, Bool sent)
{
	WWindow *wwin;
	Bool withdraw = False;

	/* only process windows with StructureNotify selected
	 * (ignore SubstructureNotify) */
	wwin = wWindowFor(window);
	if (!wwin)
		return;

	/* whether the event is a Withdrawal request */
	if (parent == wwin->screen_ptr->root_win && sent)
		withdraw = True;

	if (wwin->client_win != parent && !withdraw)
		return;

	if (!wwin->flags.mapped && !withdraw
	    && wwin->frame->workspace == wwin->screen_ptr->current_workspace
	    && !wwin->flags.miniaturized && !wwin->flags.hidden)
		return;

	wGrabServer();
	wCoreUnmap(wwin->frame->core);
	wwin->flags.mapped = 0;
	switch (wFateOf(wwin->client_win)) {
	case WFATE_DESTROYED:
		break;
	case WFATE_TAKEN:
		/* Somebody else has reparented it, so it must not go back to the
		 * root window */
		wUnmanageWindow(wwin, False, False);
		break;
	case WFATE_WITHDRAWN:
		wClientSetState(wwin, WithdrawnState, None);
		wUnmanageWindow(wwin, True, False);
		break;
	}
	wUngrabServer();
}

void wPropertyChanged(Window window, Atom property)
{
	WWindow *wwin;
	WApplication *wapp;
	int i;

	for (i = 0; i < w_global.screen_count; i++) {
		WScreen *scr = wScreenWithNumber(i);

		if (scr->root_win == window) {
			wNETWMRootPropertyChanged(scr, property);
			return;
		}
	}

	wwin = wWindowFor(window);
	if (wwin) {
		if (!wWindowExists(wwin->client_win))
			return;
		wClientCheckProperty(wwin, property);
	}
	wapp = wApplicationOf(window);
	if (wapp) {
		wClientCheckProperty(wapp->main_window_desc, property);
	}
}

void wMessageReceived(WEvent *event)
{
	WWindow *wwin;
	WObjDescriptor *desc;

	/* handle transition from Normal to Iconic state */
	if (event->message_type == w_global.atom.wm.change_state
	    && event->format == 32 && event->data.l[0] == IconicState) {

		wwin = wWindowFor(event->window);
		if (!wwin)
			return;
		if (!wwin->flags.miniaturized)
			wIconifyWindow(wwin);
	} else if (event->message_type == w_global.atom.wm.colormap_notify && event->format == 32) {
		WScreen *scr = wScreenForRootWindow(event->window);

		if (!scr)
			return;

		if (event->data.l[1] == 1) {	/* starting */
			wColormapAllowClientInstallation(scr, True);
		} else {	/* stopping */
			wColormapAllowClientInstallation(scr, False);
		}
	} else if (event->message_type == w_global.atom.wmaker.command) {

		char *command;
		size_t len;

		len = sizeof(event->data.b);
		command = wmalloc(len + 1);
		strncpy(command, event->data.b, len);

		if (strncmp(command, "Reconfigure", sizeof("Reconfigure")) == 0) {
			wwarning(_("Got Reconfigure command"));
			wDefaultsCheckDomains(NULL);
		} else {
			wwarning(_("Got unknown command %s"), command);
		}

		wfree(command);

	} else if (event->message_type == w_global.atom.wmaker.wm_function) {
		WApplication *wapp;
		int done = 0;
		wapp = wApplicationOf(event->window);
		if (wapp) {
			switch (event->data.l[0]) {
			case WMFHideOtherApplications:
				wHideOtherApplications(wapp->main_window_desc);
				done = 1;
				break;

			case WMFHideApplication:
				wHideApplication(wapp);
				done = 1;
				break;
			}
		}
		if (!done) {
			wwin = wWindowFor(event->window);
			if (wwin) {
				switch (event->data.l[0]) {
				case WMFHideOtherApplications:
					wHideOtherApplications(wwin);
					break;

				case WMFHideApplication:
					wHideApplication(wApplicationOf(wwin->main_window));
					break;
				}
			}
		}
	} else if (event->message_type == w_global.atom.gnustep.wm_attr) {
		wwin = wWindowFor(event->window);
		if (!wwin)
			return;
		switch (event->data.l[0]) {
		case GSWindowLevelAttr:
			{
				int level = (int)event->data.l[1];

				if (WINDOW_LEVEL(wwin) != level) {
					ChangeStackingLevel(wwin->frame->core, level);
				}
			}
			break;
		}
	} else if (event->message_type == w_global.atom.gnustep.titlebar_state) {
		wwin = wWindowFor(event->window);
		if (!wwin)
			return;
		switch (event->data.l[0]) {
		case WMTitleBarNormal:
			wFrameWindowChangeState(wwin->frame, WS_UNFOCUSED);
			break;
		case WMTitleBarMain:
			wFrameWindowChangeState(wwin->frame, WS_PFOCUSED);
			break;
		case WMTitleBarKey:
			wFrameWindowChangeState(wwin->frame, WS_FOCUSED);
			break;
		}
	} else if (event->message_type == w_global.atom.wm.ignore_focus_events) {
		WScreen *scr = wScreenForRootWindow(event->window);
		if (!scr)
			return;
		scr->flags.ignore_focus_events = event->data.l[0] ? 1 : 0;
	} else if (wNETWMProcessClientMessage(event)) {
		/* do nothing */
#ifdef USE_DOCK_XDND
	} else if (wHandleDragMessage(event)) {
		/* do nothing */
#endif	/* USE_DOCK_XDND */
	} else {
		/*
		 * Non-standard thing, but needed by OffiX DND.
		 * For when the icon frame gets a ClientMessage
		 * that should have gone to the icon_window.
		 */
		if ((desc = wObjectOf(event->window))) {
			struct WIcon *icon = NULL;

			if (desc->parent_type == WCLASS_MINIWINDOW) {
				icon = (WIcon *) desc->parent;
			} else if (desc->parent_type == WCLASS_DOCK_ICON || desc->parent_type == WCLASS_APPICON) {
				icon = ((WAppIcon *) desc->parent)->icon;
			}
			if (icon && (wwin = icon->owner)) {
				if (wwin->client_win != event->window) {
					wPassMessageOn(event, wwin->client_win);
				}
			}
		}
	}
}

static void raiseWindow(WScreen * scr)
{
	WWindow *wwin;

	scr->autoRaiseTimer = NULL;

	wwin = wWindowFor(scr->autoRaiseWindow);
	if (!wwin)
		return;

	if (!wwin->flags.destroyed && wwin->flags.focused) {
		wRaiseFrame(wwin->frame->core);
		/* this is needed or a race condition will occur */
		wWaitForServer();
	}
}

void wPointerEntered(WEvent *event)
{
	WWindow *wwin;
	WObjDescriptor *desc = NULL;
	WScreen *scr = wScreenForRootWindow(event->root);

	if (!scr)
		return;

	if ((desc = wObjectOf(event->window))) {
		if (desc->handle_enternotify)
			(*desc->handle_enternotify) (desc, event);
	}

	/* enter to window */
	wwin = wWindowFor(event->window);
	if (!wwin) {
		if (wPreferences.colormap_mode == WCM_POINTER) {
			wColormapInstallForWindow(scr, NULL);
		}
		if (scr->autoRaiseTimer && event->root == event->window) {
			WMDeleteTimerHandler(scr->autoRaiseTimer);
			scr->autoRaiseTimer = NULL;
		}
	} else {
		/* set auto raise timer even if in focus-follows-mouse mode
		 * and the event is for the frame window, even if the window
		 * has focus already.  useful if you move the pointer from a focused
		 * window to the root window and back pretty fast
		 *
		 * set focus if in focus-follows-mouse mode and the event
		 * is for the frame window and window doesn't have focus yet */
		if (wPreferences.focus_mode == WKF_SLOPPY
		    && wwin->frame->core->window == event->window && !scr->flags.doing_alt_tab) {

			if (!wwin->flags.focused && !WFLAGP(wwin, no_focusable))
				wSetFocusTo(scr, wwin);

			if (scr->autoRaiseTimer)
				WMDeleteTimerHandler(scr->autoRaiseTimer);
			scr->autoRaiseTimer = NULL;

			if (wPreferences.raise_delay && !WFLAGP(wwin, no_focusable)) {
				scr->autoRaiseWindow = wwin->frame->core->window;
				scr->autoRaiseTimer
				    = WMAddTimerHandler(wPreferences.raise_delay, (WMCallback *) raiseWindow, scr);
			}
		}
		/* Install colormap for window, if the colormap installation mode
		 * is colormap_follows_mouse */
		if (wPreferences.colormap_mode == WCM_POINTER) {
			if (wwin->client_win == event->window)
				wColormapInstallForWindow(scr, wwin);
			else
				wColormapInstallForWindow(scr, NULL);
		}
	}

	if (event->window == event->root
	    && event->detail == NotifyNormal
	    && event->detail != NotifyInferior && wPreferences.focus_mode != WKF_CLICK) {

		wSetFocusTo(scr, scr->focused_window);
	}
#ifdef BALLOON_TEXT
	wBalloonEnteredObject(scr, desc);
#endif
}

/* The keys may have other codes now */
void wKeyboardChanged(void)
{
	int i;

	for (i = 0; i < w_global.screen_count; i++)
		wReadKeybindings(wScreenWithNumber(i), w_global.domain.wmaker->dictionary);
}

#ifdef KEEP_XKB_LOCK_STATUS
void wLanguageChanged(void)
{
	WWindow *wwin;
	WScreen *scr;
	int i, language;

	for (i = 0; i < w_global.screen_count; i++) {
		scr = wScreenWithNumber(i);
		wwin = scr->focused_window;
		if (wwin && wwin->flags.focused) {
			language = wLanguage();
			if (wwin->frame->languagemode != language) {
				wwin->frame->last_languagemode = wwin->frame->languagemode;
				wwin->frame->languagemode = language;
				wLanguageLabel(wwin->frame->languagemode, wwin->frame->language_label);
			}
#ifdef XKB_BUTTON_HINT
			if (wwin->frame->language_button) {
				wFrameWindowPaint(wwin->frame);
			}
#endif
		}
	}
}
#endif				/*KEEP_XKB_LOCK_STATUS */

void wFocusReceived(Window window)
{
	WWindow *wwin;

	wwin = wWindowFor(window);
	if (wwin && !wwin->flags.focused) {
		if (wwin->flags.mapped)
			wSetFocusTo(wwin->screen_ptr, wwin);
		else
			wSetFocusTo(wwin->screen_ptr, NULL);
	} else if (!wwin) {
		WScreen *scr = wScreenForWindow(window);
		if (scr)
			wSetFocusTo(scr, NULL);
	}
}

static WWindow *windowUnderPointer(WScreen * scr)
{
	Window win;

	if (wQueryPointer(scr, &win, NULL, NULL, NULL))
		return wWindowFor(win);
	return NULL;
}

static int CheckFullScreenWindowFocused(WScreen * scr)
{
	if (scr->focused_window && scr->focused_window->flags.fullscreen)
		return 1;
	else
		return 0;
}

/* ------------------------------------------------------------------ *
 * Key-chain timeout support                                          *
 *                                                                    *
 * wPreferences.keychain_timeout_delay in milliseconds after a chain  *
 * leader is pressed, the chain is automatically cancelled so the     *
 * user is not stuck in a half-entered sequence. Set to 0 to disable. *
 * ------------------------------------------------------------------ */

/* The value of wKeyboardGrabs when the chain grabbed it */
static unsigned int chain_grab;

static void grabKeyboardForChain(WScreen *scr)
{
	wGrabKeyboard(scr->root_win, False);
	chain_grab = wKeyboardGrabs;
}

/* An action of the chain may have grabbed the keyboard for itself, like a menu */
static void ungrabKeyboardOfChain(void)
{
	if (wKeyboardGrabs == chain_grab)
		wUngrabKeyboard();
}

/* Cancels the chain on inactivity */
static void chainTimeoutCallback(void *data)
{
	(void)data;

	ungrabKeyboardOfChain();
	w_global.shortcut.curpos = NULL;
	w_global.shortcut.chain_timeout_handler = NULL;
}

/* Start (or restart) the chain inactivity timer */
static void wStartChainTimer(void)
{
	if (wPreferences.keychain_timeout_delay > 0) {
		if (w_global.shortcut.chain_timeout_handler)
			WMDeleteTimerHandler(w_global.shortcut.chain_timeout_handler);
		w_global.shortcut.chain_timeout_handler =
			WMAddTimerHandler(wPreferences.keychain_timeout_delay, chainTimeoutCallback, NULL);
	}
}

/* Cancel the chain inactivity timer, if armed */
static void wCancelChainTimer(void)
{
	if (w_global.shortcut.chain_timeout_handler) {
		WMDeleteTimerHandler(w_global.shortcut.chain_timeout_handler);
		w_global.shortcut.chain_timeout_handler = NULL;
	}
}

/* The keys that were pressed so far count no more. Does nothing outside of a sequence */
void wCancelKeyChain(void)
{
	if (w_global.shortcut.curpos == NULL)
		return;
	wCancelChainTimer();
	ungrabKeyboardOfChain();
	w_global.shortcut.curpos = NULL;
}

#define ISMAPPED(w) ((w) && !(w)->flags.miniaturized && ((w)->flags.mapped || (w)->flags.shaded))
#define ISFOCUSED(w) ((w) && (w)->flags.focused)

static void startMarkCapture(WScreen *scr, WMarkCaptureMode mode)
{
	/* the next key is for the mark */
	wCancelKeyChain();
	scr->flags.mark_capture_mode = mode;
	wGrabKeyboard(scr->root_win, False);
}

/*
 * Warp pointer to the center of the next monitor, cycling.
 *
 * Monitors are the Xinerama/RandR heads of every managed screen,
 * visited in (screen, head) order starting from the head the pointer
 * is on. With one head per screen this reduces to hopping from X11
 * screen to X11 screen as before.
 */
static void warpPointerToNextMonitor(WScreen *scr)
{
	WMRect rect;
	WScreen *target;
	int total, current, next;
	int i, h;

	total = 0;
	for (i = 0; i < w_global.screen_count; i++)
		total += wXineramaHeads(wScreenWithNumber(i));

	if (total <= 1)
		return;

	/* flat index of the monitor the pointer is currently on */
	current = 0;
	for (i = 0; i < w_global.screen_count; i++) {
		if (wScreenWithNumber(i) == scr) {
			h = wGetHeadForPointerLocation(scr);
			if (h < 0 || h >= wXineramaHeads(scr))
				h = 0;
			current += h;
			break;
		}
		current += wXineramaHeads(wScreenWithNumber(i));
	}

	next = (current + 1) % total;

	/* map the flat index back to a (screen, head) pair */
	target = NULL;
	for (i = 0; i < w_global.screen_count; i++) {
		target = wScreenWithNumber(i);
		h = wXineramaHeads(target);
		if (next < h)
			break;
		next -= h;
		target = NULL;
	}
	if (!target)
		return;

	rect = wGetRectForHead(target, next);
	wWarpPointer(target, rect.pos.x + (int)rect.size.width / 2,
		     rect.pos.y + (int)rect.size.height / 2);
	wSendRequests();
}

static void dispatchWKBDCommand(int command, WScreen *scr, WWindow *wwin, WEvent *event)
{
	short widx;
	int i;

	switch (command) {

	case WKBD_ROOTMENU:
		/*OpenRootMenu(scr, event->x_root, event->y_root, True); */
		if (!CheckFullScreenWindowFocused(scr)) {
			WMRect rect = wGetRectForHead(scr, wGetHeadForPointerLocation(scr));
			OpenRootMenu(scr, rect.pos.x + rect.size.width / 2, rect.pos.y + rect.size.height / 2,
				     True);
		}
		break;
	case WKBD_WINDOWLIST:
		if (!CheckFullScreenWindowFocused(scr)) {
			WMRect rect = wGetRectForHead(scr, wGetHeadForPointerLocation(scr));
			OpenSwitchMenu(scr, rect.pos.x + rect.size.width / 2, rect.pos.y + rect.size.height / 2,
				       True);
		}
		break;

	case WKBD_WINDOWMENU:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin))
			OpenWindowMenu(wwin, wwin->frame_x, wwin->frame_y + wwin->frame->top_width, True);
		break;
	case WKBD_MINIMIZEALL:
		CloseWindowMenu(scr);
		wHideAll(scr);
		break;
	case WKBD_MINIATURIZE:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin)
		    && !WFLAGP(wwin, no_miniaturizable)) {
			CloseWindowMenu(scr);

			if (wwin->protocols.MINIATURIZE_WINDOW)
				wClientSendProtocol(wwin, w_global.atom.gnustep.wm_miniaturize_window, event->time);
			else {
				wIconifyWindow(wwin);
			}
		}
		break;
	case WKBD_HIDE:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin)) {
			WApplication *wapp = wApplicationOf(wwin->main_window);
			CloseWindowMenu(scr);

			if (wapp && !WFLAGP(wapp->main_window_desc, no_appicon)) {
				wHideApplication(wapp);
			}
		}
		break;
	case WKBD_HIDE_OTHERS:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin)) {
			CloseWindowMenu(scr);

			wHideOtherApplications(wwin);
		}
		break;
	case WKBD_MAXIMIZE:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin) && IS_RESIZABLE(wwin)) {
			CloseWindowMenu(scr);

			handleMaximize(wwin, MAX_VERTICAL | MAX_HORIZONTAL | MAX_KEYBOARD);
		}
		break;
	case WKBD_VMAXIMIZE:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin) && IS_RESIZABLE(wwin)) {
			CloseWindowMenu(scr);

			handleMaximize(wwin, MAX_VERTICAL | MAX_KEYBOARD);
		}
		break;
	case WKBD_HMAXIMIZE:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin) && IS_RESIZABLE(wwin)) {
			CloseWindowMenu(scr);

			handleMaximize(wwin, MAX_HORIZONTAL | MAX_KEYBOARD);
			movePointerToWindowCenter(wwin);
		}
		break;
	case WKBD_CENTRAL:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin) && IS_RESIZABLE(wwin)) {
			CloseWindowMenu(scr);

			handleMaximize(wwin, MAX_CENTRAL | MAX_KEYBOARD);
			movePointerToWindowCenter(wwin);
		}
		break;
	case WKBD_LHMAXIMIZE:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin) && IS_RESIZABLE(wwin)) {
			CloseWindowMenu(scr);

			handleMaximize(wwin, MAX_VERTICAL | MAX_LEFTHALF | MAX_KEYBOARD);
			movePointerToWindowCenter(wwin);
		}
		break;
	case WKBD_RHMAXIMIZE:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin) && IS_RESIZABLE(wwin)) {
			CloseWindowMenu(scr);

			handleMaximize(wwin, MAX_VERTICAL | MAX_RIGHTHALF | MAX_KEYBOARD);
			movePointerToWindowCenter(wwin);
		}
		break;
	case WKBD_THMAXIMIZE:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin) && IS_RESIZABLE(wwin)) {
			CloseWindowMenu(scr);

			handleMaximize(wwin, MAX_HORIZONTAL | MAX_TOPHALF | MAX_KEYBOARD);
			movePointerToWindowCenter(wwin);
		}
		break;
	case WKBD_BHMAXIMIZE:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin) && IS_RESIZABLE(wwin)) {
			CloseWindowMenu(scr);

			handleMaximize(wwin, MAX_HORIZONTAL | MAX_BOTTOMHALF | MAX_KEYBOARD);
			movePointerToWindowCenter(wwin);
		}
		break;
	case WKBD_LTCMAXIMIZE:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin) && IS_RESIZABLE(wwin)) {
			CloseWindowMenu(scr);

			handleMaximize(wwin, MAX_LEFTHALF | MAX_TOPHALF | MAX_KEYBOARD);
			movePointerToWindowCenter(wwin);
		}
		break;
	case WKBD_RTCMAXIMIZE:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin) && IS_RESIZABLE(wwin)) {
			CloseWindowMenu(scr);

			handleMaximize(wwin, MAX_RIGHTHALF | MAX_TOPHALF | MAX_KEYBOARD);
			movePointerToWindowCenter(wwin);
		}
		break;
	case WKBD_LBCMAXIMIZE:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin) && IS_RESIZABLE(wwin)) {
			CloseWindowMenu(scr);

			handleMaximize(wwin, MAX_LEFTHALF | MAX_BOTTOMHALF | MAX_KEYBOARD);
			movePointerToWindowCenter(wwin);
		}
		 break;
	case WKBD_RBCMAXIMIZE:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin) && IS_RESIZABLE(wwin)) {
			CloseWindowMenu(scr);

			handleMaximize(wwin, MAX_RIGHTHALF | MAX_BOTTOMHALF | MAX_KEYBOARD);
			movePointerToWindowCenter(wwin);
		}
		break;
	case WKBD_MAXIMUS:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin) && IS_RESIZABLE(wwin)) {
			CloseWindowMenu(scr);

			handleMaximize(wwin, MAX_MAXIMUS | MAX_KEYBOARD);
		}
		break;
	case WKBD_KEEP_ON_TOP:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin)) {
			CloseWindowMenu(scr);

			if (wwin->frame->core->stacking->window_level != WMFloatingLevel)
				ChangeStackingLevel(wwin->frame->core, WMFloatingLevel);
			else
				ChangeStackingLevel(wwin->frame->core, WMNormalLevel);
		}
		break;

	case WKBD_KEEP_AT_BOTTOM:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin)) {
			CloseWindowMenu(scr);

			if (wwin->frame->core->stacking->window_level != WMSunkenLevel)
				ChangeStackingLevel(wwin->frame->core, WMSunkenLevel);
			else
				ChangeStackingLevel(wwin->frame->core, WMNormalLevel);
		}
		break;
	case WKBD_OMNIPRESENT:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin)) {
			CloseWindowMenu(scr);

			wWindowSetOmnipresent(wwin, !wwin->flags.omnipresent);
		}
		break;
	case WKBD_RAISE:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin)) {
			CloseWindowMenu(scr);

			wRaiseFrame(wwin->frame->core);
		}
		break;
	case WKBD_LOWER:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin)) {
			CloseWindowMenu(scr);

			wLowerFrame(wwin->frame->core);
		}
		break;
	case WKBD_RAISELOWER:
		/* raise or lower the window under the pointer, not the
		 * focused one
		 */
		wwin = windowUnderPointer(scr);
		if (wwin)
			wRaiseLowerFrame(wwin->frame->core);
		break;
	case WKBD_SHADE:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin) && !WFLAGP(wwin, no_shadeable)) {
			if (wwin->flags.shaded)
				wUnshadeWindow(wwin);
			else
				wShadeWindow(wwin);
		}
		break;
	case WKBD_MOVERESIZE:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin) && (IS_RESIZABLE(wwin) || IS_MOVABLE(wwin))) {
			CloseWindowMenu(scr);

			wKeyboardMoveResizeWindow(wwin);
		}
		break;
	case WKBD_CLOSE:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin) && !WFLAGP(wwin, no_closable)) {
			CloseWindowMenu(scr);
			if (wwin->protocols.DELETE_WINDOW)
				wClientSendProtocol(wwin, w_global.atom.wm.delete_window, event->time);
		}
		break;
	case WKBD_SELECT:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin)) {
			wSelectWindow(wwin, !wwin->flags.selected);
		}
		break;

	case WKBD_WORKSPACEMAP:
		if (wPreferences.enable_workspace_pager)
			StartWorkspaceMap(scr);
		break;

	case WKBD_FOCUSNEXT:
		StartWindozeCycle(wwin, event, True, False);
		break;

	case WKBD_FOCUSPREV:
		StartWindozeCycle(wwin, event, False, False);
		break;

	case WKBD_FOCUSLEFT:
		wSetFocusToDirection(scr, DIRECTION_LEFT);
		break;

	case WKBD_FOCUSRIGHT:
		wSetFocusToDirection(scr, DIRECTION_RIGHT);
		break;

	case WKBD_FOCUSUP:
		wSetFocusToDirection(scr, DIRECTION_UP);
		break;

	case WKBD_FOCUSDOWN:
		wSetFocusToDirection(scr, DIRECTION_DOWN);
		break;

	case WKBD_GROUPNEXT:
		StartWindozeCycle(wwin, event, True, True);
		break;

	case WKBD_GROUPPREV:
		StartWindozeCycle(wwin, event, False, True);
		break;

	case WKBD_WORKSPACE1 ... WKBD_WORKSPACE10:
		widx = command - WKBD_WORKSPACE1;
		i = (scr->current_workspace / 10) * 10 + widx;
		if (wPreferences.ws_advance || i < scr->workspace_count)
			wWorkspaceChange(scr, i);
		break;

	case WKBD_NEXTWORKSPACE:
		wWorkspaceRelativeChange(scr, 1);
		break;
	case WKBD_PREVWORKSPACE:
		wWorkspaceRelativeChange(scr, -1);
		break;
	case WKBD_LASTWORKSPACE:
		wWorkspaceChange(scr, scr->last_workspace);
		break;

	case WKBD_MOVE_WORKSPACE1 ... WKBD_MOVE_WORKSPACE10:
		widx = command - WKBD_MOVE_WORKSPACE1;
		i = (scr->current_workspace / 10) * 10 + widx;
		if (wwin && (wPreferences.ws_advance || i < scr->workspace_count)) {
			wWorkspaceMake(scr, i - scr->workspace_count + 1);
			wWindowChangeWorkspace(wwin, i);
		}
		break;

	case WKBD_MOVE_NEXTWORKSPACE:
		if (wwin)
			wWindowChangeWorkspaceRelative(wwin, 1);
		break;
	case WKBD_MOVE_PREVWORKSPACE:
		if (wwin)
			wWindowChangeWorkspaceRelative(wwin, -1);
		break;
	case WKBD_MOVE_LASTWORKSPACE:
		if (wwin)
			wWindowChangeWorkspace(wwin, scr->last_workspace);
		break;

	case WKBD_MOVE_NEXTWSLAYER:
	case WKBD_MOVE_PREVWSLAYER:
		{
			if (wwin) {
				int row, column;

				row = scr->current_workspace / 10;
				column = scr->current_workspace % 10;

				if (command == WKBD_MOVE_NEXTWSLAYER) {
					if ((row + 1) * 10 < scr->workspace_count)
						wWindowChangeWorkspace(wwin, column + (row + 1) * 10);
				} else {
					if (row > 0)
						wWindowChangeWorkspace(wwin, column + (row - 1) * 10);
				}
			}
		}
		break;

	case WKBD_WINDOW1:
	case WKBD_WINDOW2:
	case WKBD_WINDOW3:
	case WKBD_WINDOW4:
	case WKBD_WINDOW5:
	case WKBD_WINDOW6:
	case WKBD_WINDOW7:
	case WKBD_WINDOW8:
	case WKBD_WINDOW9:
	case WKBD_WINDOW10:

		widx = command - WKBD_WINDOW1;

		if (scr->shortcutWindows[widx]) {
			WMArray *list = scr->shortcutWindows[widx];
			int cw;
			int count = WMGetArrayItemCount(list);
			WMArrayIterator iter;
			WWindow *wwin;

			/* windows that go away meanwhile are taken out of the array of the screen */
			list = WMDuplicateArray(list);

			wUnselectWindows(scr);
			cw = scr->current_workspace;

			WM_ETARETI_ARRAY(list, wwin, iter) {
				if (!wWindowIsThere(scr, wwin))
					continue;

				if (count > 1)
					wWindowChangeWorkspace(wwin, cw);

				if (wMakeWindowVisible(wwin) && count > 1)
					wSelectWindow(wwin, True);
			}
			WMFreeArray(list);

			/* rotate the order of windows, to create a cycling effect */
			list = scr->shortcutWindows[widx];
			if (list) {
				wwin = WMGetFromArray(list, 0);
				WMDeleteFromArray(list, 0);
				WMAddToArray(list, wwin);
			}

		} else if (wwin && ISMAPPED(wwin) && ISFOCUSED(wwin)) {
			if (scr->shortcutWindows[widx]) {
				WMFreeArray(scr->shortcutWindows[widx]);
				scr->shortcutWindows[widx] = NULL;
			}

			if (wwin->flags.selected && scr->selected_windows) {
				scr->shortcutWindows[widx] = WMDuplicateArray(scr->selected_windows);
				/*WMRemoveFromArray(scr->shortcutWindows[index], wwin);
				   WMInsertInArray(scr->shortcutWindows[index], 0, wwin); */
			} else {
				scr->shortcutWindows[widx] = WMCreateArray(4);
				WMAddToArray(scr->shortcutWindows[widx], wwin);
			}

			wSelectWindow(wwin, !wwin->flags.selected);
			wSendRequests();
			wusleep(3000);
			wSelectWindow(wwin, !wwin->flags.selected);
			wSendRequests();

		} else if (scr->selected_windows && WMGetArrayItemCount(scr->selected_windows)) {

			if (wwin && wwin->flags.selected && scr->selected_windows) {
				if (scr->shortcutWindows[widx]) {
					WMFreeArray(scr->shortcutWindows[widx]);
				}
				scr->shortcutWindows[widx] = WMDuplicateArray(scr->selected_windows);
			}
		}

		break;

	case WKBD_MOVE_12_TO_6_HEAD:
	case WKBD_MOVE_6_TO_12_HEAD:
		if (wwin)
			moveBetweenHeads(wwin, command - WKBD_MOVE_12_TO_6_HEAD);

		break;

	case WKBD_RELAUNCH:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin))
			(void) RelaunchWindow(wwin);

		break;

	case WKBD_SWITCH_SCREEN:
		warpPointerToNextMonitor(scr);
		break;

	case WKBD_RUN:
	{
		ExecuteInputCommand(scr, _("exec %A(Run, Type command:)"));
		break;
	}

	case WKBD_EXIT:
	{
		/* quick mode is not allowed to prevent inadvertently call */
		ExecuteExitCommand(scr, 0);
		break;
	}

	case WKBD_PRINTS:
	{
		ScreenCapture(scr, PRINT_SCREEN);
		break;
	}

	case WKBD_PRINTW:
	{
		ScreenCapture(scr, PRINT_WINDOW);
		break;
	}

	case WKBD_PRINTP:
	{
		ScreenCapture(scr, PRINT_PARTIAL);
		break;
	}

	case WKBD_NEXTWSLAYER:
	case WKBD_PREVWSLAYER:
		{
			int row, column;

			row = scr->current_workspace / 10;
			column = scr->current_workspace % 10;

			if (command == WKBD_NEXTWSLAYER) {
				if ((row + 1) * 10 < scr->workspace_count
				    && (wPreferences.ws_advance || column + (row + 1) * 10 < scr->workspace_count))
					wWorkspaceChange(scr, column + (row + 1) * 10);
			} else {
				if (row > 0)
					wWorkspaceChange(scr, column + (row - 1) * 10);
			}
		}
		break;
	case WKBD_CLIPRAISELOWER:
		if (!wPreferences.flags.noclip)
			wDockRaiseLower(scr->workspaces[scr->current_workspace]->clip);
		break;
	case WKBD_DOCKRAISELOWER:
		if (!wPreferences.flags.nodock)
			wDockRaiseLower(scr->dock);
		break;
#ifdef KEEP_XKB_LOCK_STATUS
	case WKBD_TOGGLE:
		if (wPreferences.modelock) {
			/*toggle */
			wwin = scr->focused_window;

			if (wwin && wwin->flags.mapped
			    && wwin->frame->workspace == wwin->screen_ptr->current_workspace
			    && !wwin->flags.miniaturized && !wwin->flags.hidden) {
				int language = wLanguage();

				wwin->frame->languagemode = wwin->frame->last_languagemode;
				wwin->frame->last_languagemode = language;
				wUseLanguage(wwin->frame->languagemode);
				/* Update the language label text */
				wLanguageLabel(wwin->frame->languagemode, wwin->frame->language_label);
			}
		}
		break;
#endif	/* KEEP_XKB_LOCK_STATUS */

	case WKBD_MARK_SET:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin))
			startMarkCapture(scr, MARK_CAPTURE_SET);
		break;

	case WKBD_MARK_UNSET:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin) && wwin->mark_key_label != NULL)
			wWindowUnsetMark(wwin);
		break;

	case WKBD_MARK_BRING:
		startMarkCapture(scr, MARK_CAPTURE_BRING);
		break;

	case WKBD_MARK_JUMP:
		startMarkCapture(scr, MARK_CAPTURE_JUMP);
		break;

	case WKBD_MARK_SWAP:
		if (ISMAPPED(wwin) && ISFOCUSED(wwin))
			startMarkCapture(scr, MARK_CAPTURE_SWAP);
		break;
	}
}

void wKeyPressed(WEvent *event)
{
	WScreen *scr = wScreenForRootWindow(event->root);
	WWindow *wwin;
	WKeyNode  *siblings;
	WKeyNode  *match;
	WKeyAction *act;
	int modifiers;
	WKeyNode  *sticky = NULL;
	unsigned int tree_version;

	/* The pointer is on a screen that is not ours, but the key is for us */
	if (!scr)
		scr = wScreenForWindow(event->window);
	if (!scr)
		return;
	wwin = scr->focused_window;

	/* ignore CapsLock */
	modifiers = event->state & w_global.shortcut.modifiers_mask;

	/* ----------------------------------------------------------- *
	* Window mark capture mode                                     *
	*                                                              *
	* We grabbed the keyboard so all keypresses come here until    *
	* we release the grab.                                         *
	* ------------------------------------------------------------ */
	if (scr->flags.mark_capture_mode != MARK_CAPTURE_IDLE) {
		int capture_mode = scr->flags.mark_capture_mode;
		KeySym cap_ksym;
		char label[MAX_SHORTCUT_LENGTH];

		/* Skip modifier-only keypresses */
		cap_ksym = wKeysymOfEvent(event);
		if (cap_ksym == NoSymbol || IsModifierKey(cap_ksym))
			return;

		/* Real key received: exit capture mode and release grab */
		scr->flags.mark_capture_mode = MARK_CAPTURE_IDLE;
		wUngrabKeyboard();

		if (!GetCanonicalShortcutLabel(modifiers, cap_ksym, label, sizeof(label)))
			wstrlcpy(label, "?", sizeof(label));

		if (capture_mode == MARK_CAPTURE_SET) {
			WWindow *target = scr->focused_window;
			Bool conflict = False;
			int i;

			/* Conflict check against static wmaker bindings */
			for (i = 0; i < WKBD_LAST; i++) {
				if (wKeyBindings[i].keycode == event->keycode && wKeyBindings[i].modifier == modifiers) {
					wwarning("window mark: '%s' is already a wmaker binding, mark not assigned", label);
					conflict = True;
					break;
				}
			}

			/* Conflict check against existing marks on other windows */
			if (!conflict) {
				WWindow *tw = scr->focused_window;
				while (tw) {
					if (tw != target && tw->mark_key_label != NULL && strcmp(tw->mark_key_label, label) == 0) {
						wwarning("window mark: label '%s' is already used by another window, mark not assigned", label);
						conflict = True;
						break;
					}
					tw = tw->prev;
				}
			}

			if (!conflict && target != NULL)
				wWindowSetMark(target, label);

		} else {
			/* Find marked window by label */
			WWindow *tw = scr->focused_window;

			while (tw) {
				if (tw->mark_key_label != NULL && strcmp(tw->mark_key_label, label) == 0)
					break;
				tw = tw->prev;
			}
			if (tw == NULL) {
				wwarning("window mark: no window labelled '%s'", label);
			} else if (capture_mode == MARK_CAPTURE_BRING) {
				if (tw->frame->workspace != scr->current_workspace)
					wWindowChangeWorkspace(tw, scr->current_workspace);
				wMakeWindowVisible(tw);
			} else if (capture_mode == MARK_CAPTURE_JUMP) {
				wMakeWindowVisible(tw);
			} else {
				/* MARK_CAPTURE_SWAP: swap position, size and workspace between focused and tw */
				WWindow *focused = scr->focused_window;
				int fx, fy, fw, fh, tx, ty, tw_w, tw_h;
				int f_ws, t_ws;

				if (focused == NULL || focused == tw)
					return;

				/* Snapshot both geometries */
				fx   = focused->frame_x;
				fy   = focused->frame_y;
				fw   = focused->client.width;
				fh   = focused->client.height;
				f_ws = focused->frame->workspace;

				tx   = tw->frame_x;
				ty   = tw->frame_y;
				tw_w = tw->client.width;
				tw_h = tw->client.height;
				t_ws = tw->frame->workspace;

				/* Swap workspaces first so configure lands in the right one */
				if (f_ws != t_ws) {
					wWindowChangeWorkspace(focused, t_ws);
					wWindowChangeWorkspace(tw, f_ws);
				}

				/* Swap positions and sizes */
				wWindowConfigure(focused, tx, ty, tw_w, tw_h);
				wWindowConfigure(tw, fx, fy, fw, fh);

				/* Follow origin window: switch view to the workspace it landed in,
				* then restore focus to it */
				if (f_ws != t_ws) {
					wWorkspaceChange(scr, t_ws);
					if (!wWindowIsThere(scr, focused))
						return;
				}
				wSetFocusTo(scr, focused);
			}
		}
		return;
	}

	/* ------------------------------------------------------------------ *
	 * Trie-based key-chain matching                                      *
	 *                                                                    *
	 * wKeyTreeRoot is a prefix trie covering ALL key bindings            *
	 * (wKeyBindings and root-menu shortcuts combined).                   *
	 * curpos tracks the last matched internal node.                      *
	 * NULL means we are at the root (idle).                              *
	 * ------------------------------------------------------------------ */

	if (w_global.shortcut.curpos != NULL) {
		/*  Inside a chain: look for the next key among children */
		if (event->keycode == wKeyBindings[WKBD_KEYCHAIN_CANCEL].keycode &&
			modifiers == wKeyBindings[WKBD_KEYCHAIN_CANCEL].modifier) {
			wCancelChainTimer();
			wUngrabKeyboard();
			w_global.shortcut.curpos = NULL;
			return;
		}

		siblings = w_global.shortcut.curpos->first_child;
		match = wKeyTreeFind(siblings, modifiers, event->keycode);

		if (match != NULL && match->first_child != NULL) {
			/* Internal node: advance and keep waiting */
			w_global.shortcut.curpos = match;
			wStartChainTimer();
			return;
		}

		if (match == NULL) {
			/* Unrecognized key inside chain: exit chain mode */
			wCancelChainTimer();
			wUngrabKeyboard();
			w_global.shortcut.curpos = NULL;
			return;
		}

		/*
		 * Sticky-chain mode: when a KeychainCancelKey is configured,
		 * stay at the parent level after executing a leaf instead of always
		 * returning to root.
		 */
		if (wKeyBindings[WKBD_KEYCHAIN_CANCEL].keycode != 0) {
			WKeyNode *parent = match->parent;
			WKeyNode *child;
			int nchildren = 0;

			for (child = parent->first_child; child != NULL; child = child->next_sibling)
				nchildren++;

			if (nchildren > 1) {
				/* Multi-branch parent: stay in chain mode at this level */
				w_global.shortcut.curpos = sticky = parent;
				wStartChainTimer();
			} else {
				/* Single-branch parent: nothing left to wait for, exit chain */
				wCancelChainTimer();
				wUngrabKeyboard();
				w_global.shortcut.curpos = NULL;
			}
		} else {
			/* No cancel key configured: always exit chain after a leaf */
			wCancelChainTimer();
			wUngrabKeyboard();
			w_global.shortcut.curpos = NULL;
		}
	} else {
		/* Idle: look for a root-level match */
		match = wKeyTreeFind(wKeyTreeRoot, modifiers, event->keycode);

		if (match == NULL) {
			/* Not a known shortcut: try to redispatch it */
			static int dontLoop = 0;

			if (dontLoop > 10) {
				wwarning("problem with key event processing code");
				return;
			}
			dontLoop++;
			if (wwin && wwin->flags.internal_window)
				wDialogHandleKey(wwin, event);
			dontLoop--;

			return;
		}

		if (match->first_child != NULL) {
			/* Internal node: enter chain mode */
			w_global.shortcut.curpos = match;
			grabKeyboardForChain(scr);
			wStartChainTimer();

			return;
		}
	}

	/* Execute all leaf actions for this key sequence */
	tree_version = w_global.shortcut.tree_version;
	for (act = match->actions; act != NULL; act = act->next) {
		if (act->type == WKN_MENU) {
			WMenu *menu  = (WMenu *) act->u.menu.menu;
			WMenuEntry *entry = (WMenuEntry *) act->u.menu.entry;

			(*entry->callback)(menu, entry);
		} else {
			dispatchWKBDCommand(act->u.wkbd_idx, scr, wwin, event);
		}

		/* The root menu was read again, and our list of actions is gone */
		if (tree_version != w_global.shortcut.tree_version)
			break;

		/* The window may be gone too */
		if (wwin && !wWindowIsThere(scr, wwin))
			wwin = NULL;
	}

	/* An action that used the keyboard does not have it anymore. We still wait for the next key */
	if (sticky && w_global.shortcut.curpos == sticky && tree_version == w_global.shortcut.tree_version
	    && wKeyboardGrabs != chain_grab)
		grabKeyboardForChain(scr);
	return;
}

#define CORNER_NONE 0
#define CORNER_TOPLEFT 1
#define CORNER_TOPRIGHT 2
#define CORNER_BOTTOMLEFT 3
#define CORNER_BOTTOMRIGHT 4

static inline int get_corner(WMRect rect, WMPoint p)
{
	const int edge = wPreferences.hot_corner_edge;
	const int left_edge = rect.pos.x + edge;
	const int right_edge = rect.pos.x + (int)rect.size.width - edge;
	const int top_edge = rect.pos.y + edge;
	const int bottom_edge = rect.pos.y + (int)rect.size.height - edge;

	int in_left = (p.x <= left_edge);
	int in_right = (p.x >= right_edge);
	int in_top = (p.y <= top_edge);
	int in_bottom = (p.y >= bottom_edge);

	if (!(in_left || in_right) || !(in_top || in_bottom))
		return CORNER_NONE;

	if (in_left && in_top)
		return CORNER_TOPLEFT;
	if (in_right && in_top)
		return CORNER_TOPRIGHT;
	if (in_left && in_bottom)
		return CORNER_BOTTOMLEFT;
	if (in_right && in_bottom)
		return CORNER_BOTTOMRIGHT;

	return CORNER_NONE;
}

static void hotCornerDelay(void *data)
{
	WScreen *scr = (WScreen *) data;
	if (scr->flags.in_hot_corner && wPreferences.hot_corner_actions[scr->flags.in_hot_corner - 1])
		ExecuteShellCommand(scr, wPreferences.hot_corner_actions[scr->flags.in_hot_corner - 1]);
	WMDeleteTimerHandler(scr->hot_corner_timer);
	scr->hot_corner_timer = NULL;
}

void wPointerMoved(WEvent *event)
{
	if (wPreferences.scrollable_menus || wPreferences.hot_corners) {
		WScreen *scr = wScreenForRootWindow(event->root);
		WMPoint p = wmkpoint(event->x_root, event->y_root);
		WMRect rect;

		if (!scr)
			return;
		rect = wGetRectForHead(scr, wGetHeadForPoint(scr, p));

		if (wPreferences.hot_corners) {
			if (!scr->flags.in_hot_corner) {
				scr->flags.in_hot_corner = get_corner(rect, p);
				if (scr->flags.in_hot_corner && !scr->hot_corner_timer)
					scr->hot_corner_timer = WMAddTimerHandler(wPreferences.hot_corner_delay, hotCornerDelay, scr);
			} else {
				int out_hot_corner = 0;

				switch (scr->flags.in_hot_corner) {
					case CORNER_TOPLEFT:
						if ((p.x > (rect.pos.x + wPreferences.hot_corner_edge)) ||
						    (p.y > (rect.pos.y + wPreferences.hot_corner_edge)))
							out_hot_corner = 1;
						break;
					case CORNER_TOPRIGHT:
						if ((p.x < (rect.pos.x + (int)rect.size.width - wPreferences.hot_corner_edge)) ||
						    (p.y > (rect.pos.y + wPreferences.hot_corner_edge)))
							out_hot_corner = 1;
						break;
					case CORNER_BOTTOMLEFT:
						if ((p.x > (rect.pos.x + wPreferences.hot_corner_edge)) ||
						    (p.y < (rect.pos.y + (int)rect.size.height - wPreferences.hot_corner_edge)))
							out_hot_corner = 1;
						break;
					case CORNER_BOTTOMRIGHT:
						if ((p.x < (rect.pos.x + (int)rect.size.width - wPreferences.hot_corner_edge)) ||
						    (p.y < (rect.pos.y + (int)rect.size.height - wPreferences.hot_corner_edge)))
							out_hot_corner = 1;
						break;

				}
				if (out_hot_corner) {
					scr->flags.in_hot_corner = CORNER_NONE;
					if (scr->hot_corner_timer) {
						WMDeleteTimerHandler(scr->hot_corner_timer);
						scr->hot_corner_timer = NULL;
					}
				}

			}
		}

		if (wPreferences.scrollable_menus) {
			if (scr->flags.jump_back_pending ||
			    p.x <= (rect.pos.x + 1) ||
			    p.x >= (rect.pos.x + (int)rect.size.width - 2) ||
			    p.y <= (rect.pos.y + 1) || p.y >= (rect.pos.y + (int)rect.size.height - 2)) {
				WMenu *menu;

				menu = wMenuUnderPointer(scr);
				if (menu != NULL)
					wMenuScroll(menu);
			}
		}
	}
}

#undef CORNER_NONE
#undef CORNER_TOPLEFT
#undef CORNER_TOPRIGHT
#undef CORNER_BOTTOMLEFT
#undef CORNER_BOTTOMRIGHT
