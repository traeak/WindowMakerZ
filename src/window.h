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

#ifndef WMWINDOW_H_
#define WMWINDOW_H_

#include <stdbool.h>
#include <stdint.h>

#include <wraster.h>

#include "wconfig.h"
#include "GNUstep.h"
#include "texture.h"
#include "menu.h"
#include "application.h"

/* not defined in my X11 headers */
#ifndef UrgencyHint
#define UrgencyHint (1L << 8)
#endif


#define BORDER_TOP	1
#define BORDER_BOTTOM	2
#define BORDER_LEFT	4
#define BORDER_RIGHT	8
#define BORDER_ALL	(1|2|4|8)


#define CLIENT_EVENTS (StructureNotifyMask | PropertyChangeMask\
    | EnterWindowMask | LeaveWindowMask | ColormapChangeMask \
    | FocusChangeMask | VisibilityChangeMask)

typedef enum {
    WFM_PASSIVE, WFM_NO_INPUT, WFM_LOCALLY_ACTIVE, WFM_GLOBALLY_ACTIVE
} FocusMode;


/*
 * window attribute flags.
 *
 * Note: attributes that should apply to the application as a
 * whole should only access the flags from app->main_window_desc->window_flags
 * This is to make sure that the application doesn't have many different
 * values for the same option. For example, imagine xfoo, which has
 * foo.bar as leader and it a child window named foo.baz. If you set
 * StartHidden YES for foo.bar and NO for foo.baz we must *always* guarantee
 * that the value that will be used will be that of the leader foo.bar.
 * The attributes inspector must always save application wide options
 * in the name of the leader window, not the child.
 *
 */
/*
 * All flags must have their default values = 0
 *
 * New flag scheme:
 *
 * user_flags, defined_flags
 * client_flags
 *
 * if defined window_flag then window_flag else client_flag
 *
 */

#define WFLAGP(wwin, FLAG)	((wwin)->defined_user_flags.FLAG \
    ? (wwin)->user_flags.FLAG \
    : (wwin)->client_flags.FLAG)

#define WSETUFLAG(wwin, FLAG, VAL)	(wwin)->user_flags.FLAG = (VAL),\
    (wwin)->defined_user_flags.FLAG = 1

typedef struct {
    /* OpenStep */
    bool no_titlebar;	       /* draw titlebar? */
    bool no_resizable;
    bool no_closable;
    bool no_miniaturizable;
    bool no_border;	       /* 1 pixel border around window */
#ifdef XKB_BUTTON_HINT
    bool no_language_button;
#endif
    bool no_movable;

    /* decorations */
    bool no_resizebar;       /* draw the bottom handle? */
    bool no_close_button;    /* draw a close button? */
    bool no_miniaturize_button; /* draw an iconify button? */

    bool broken_close;       /* is the close button broken? */

    /* ours */
    bool kill_close;	       /* can't send WM_DELETE_WINDOW */

    bool no_shadeable;
    bool omnipresent;
    bool skip_window_list;
    bool skip_switchpanel;
    bool floating;	       /* put in WMFloatingLevel */
    bool sunken;	       /* put in WMSunkenLevel */
    bool no_bind_keys;       /* intercept wm kbd binds
                                        * while window is focused */
    bool no_bind_mouse;      /* intercept mouse events
                                        * on client area while window
                                        * is focused */
    bool no_hide_others;     /* hide window when doing hideothers */
    bool no_appicon;	       /* make app icon */

    bool shared_appicon;

    bool dont_move_off;

    bool no_focusable;
    bool focus_across_wksp;   /* let wmaker switch workspace to follow
					 * a focus request */

    bool always_user_icon;   /* ignore client IconPixmap or
                                        * IconWindow */

    bool start_miniaturized;
    bool start_hidden;
    bool start_maximized;
    bool dont_save_session;  /* do not save app's state in session */

    bool full_maximize;
    /*
     * emulate_app_icon must be automatically disabled for apps that can
     * generate their own appicons and for apps that have no_appicon=1
     */
    bool emulate_appicon;
    /* Ignore any changes to the decoration elements (titlebar, etc) */
    bool ignore_decoration_changes;

} WWindowAttributes;



/*
 * Window manager protocols that both the client as we understand.
 */
typedef struct {
    bool TAKE_FOCUS;
    bool DELETE_WINDOW;
    bool SAVE_YOURSELF;
    /* WindowMaker specific */
    bool MINIATURIZE_WINDOW;
} WProtocols;


/*
 * Structure used for storing fake window group information
 */
typedef struct WFakeGroupLeader {
    char *identifier;
    Window leader;
    Window origLeader;
    int retainCount;
} WFakeGroupLeader;


/*
 * Stores client window information. Each client window has its
 * structure created when it's being first mapped.
 */
typedef struct WWindow {
	struct WWindow *prev;			/* window focus list */
	struct WWindow *next;

	WScreen *screen_ptr; 			/* pointer to the screen structure */
	WWindowAttributes user_flags;		/* window attribute flags set by user */
	WWindowAttributes defined_user_flags;	/* mask for user_flags */
	WWindowAttributes client_flags;		/* window attribute flags set by app
						 * initialized with global defaults */

	struct InspectorPanel *inspector;	/* pointer to attribute editor panel */

	struct WFrameWindow *frame;		/* the frame window */
	int frame_x, frame_y;			/* position of the frame in root*/

	struct {
		int x, y;
		unsigned int width, height;	/* original geometry of the window */
	} old_geometry;				/* (before things like maximize) */

	struct {
		int x, y;
		unsigned int width, height;	/* original geometry of the window */
	} bfs_geometry;				/* (before fullscreen) */

	int maximus_x;				/* size after Maximusizing */
	int maximus_y;

	/* client window info */
	short old_border_width;			/* original border width of client_win*/
	Window client_win;			/* the window we're managing */
	WObjDescriptor client_descriptor;	/* dummy descriptor for client */
	struct {
		int x, y;			/* position of *client* relative
						 * to root */
		unsigned int width, height;	/* size of the client window */
	} client;

	XSizeHints *normal_hints;		/* WM_NORMAL_HINTS */
	XWMHints *wm_hints;			/* WM_HINTS (optional) */
	char *wm_instance;			/* instance of WM_CLASS */
	char *wm_class;				/* class of WM_CLASS */
	GNUstepWMAttributes *wm_gnustep_attr;	/* GNUstep window attributes */

	int state;				/* state as in ICCCM */

	Window transient_for;			/* WM_TRANSIENT_FOR */

	WFakeGroupLeader *fake_group;		/* Fake group leader for grouping into
						 * a single appicon */
	Window group_id;			/* the leader window of the group */
	Window client_leader;			/* WM_CLIENT_LEADER if not
						 * internal_window */

	Window main_window;			/* main window for the application */
	Window orig_main_window;		/* original main window of application.
						 * used for the shared appicon thing */

	int cmap_window_no;
	Window *cmap_windows;

	/* move/resize state for _NET_WM_MOVERESIZE support */
	struct {
		int active;			/* 1 if move/resize is in progress */
		int resize_edge;		/* which edge for resize (0-7) */
	} moveresize;

	/* protocols */
	WProtocols protocols;			/* accepted WM_PROTOCOLS */

	FocusMode focus_mode;			/* type of keyboard input focus */

	long event_mask;			/* the event mask thats selected */

	/* state flags */
	struct {
		bool mapped;
		bool focused;
		bool miniaturized;
		bool hidden;
		bool shaded;
		uint16_t maximized;
		uint16_t old_maximized;
		bool fullscreen;
		long fullscreen_monitors[4];
		bool omnipresent;
		bool semi_focused;
		/* window type flags */
		bool urgent;		/* if wm_hints says this is urgent */
#ifdef USE_XSHAPE
		bool shaped;
#endif

		/* info flags */
		bool is_gnustep;	/* 1 if the window belongs to a GNUstep
						 * app */
		bool is_dockapp;	/* 1 if the window belongs to a DockApp */

		bool icon_moved;	/* icon for this window was moved
						 * by the user */
		bool selected;	/* multiple window selection */
		bool skip_next_animation;
		bool internal_window;
		bool changing_workspace;

		bool inspector_open;	/* attrib inspector is already open */

		bool destroyed;	/* window was already destroyed */
		bool menu_open_for_me;/* window commands menu */
		bool obscured;	/* window is obscured */

		bool net_skip_pager;
		bool net_handle_icon;
		bool net_show_desktop;
		bool net_has_title;	/* use netwm version of WM_NAME */
	} flags;				/* state of the window */

	struct WIcon *icon;			/* Window icon when miminized
						 * else is NULL! */
	int icon_x, icon_y;			/* position of the icon */
	int icon_w, icon_h;
	RImage *net_icon_image;			/* Window Image */
	Atom type;
	char *mark_key_label;		/* Vim-like Window Marking */
} WWindow;

#define HAS_TITLEBAR(w)		(!(WFLAGP((w), no_titlebar) || (w)->flags.fullscreen))
#define HAS_RESIZEBAR(w)	(!(WFLAGP((w), no_resizebar) || (w)->flags.fullscreen))
#define HAS_BORDER(w)		(!(WFLAGP((w), no_border) || (w)->flags.fullscreen))
#define IS_MOVABLE(w)		(!(WFLAGP((w), no_movable) || (w)->flags.fullscreen))
#define IS_RESIZABLE(w)		(!(WFLAGP((w), no_resizable) || (w)->flags.fullscreen))
#define IS_OMNIPRESENT(w)	((w)->flags.omnipresent | WFLAGP(w, omnipresent))
#define WINDOW_LEVEL(w)		((w)->frame->core->stacking->window_level)

/*
 * Changes to this must update wWindowSaveState/getSavedState
 */
typedef struct WSavedState {
    int workspace;
    int miniaturized;
    int maximized;
    int shaded;
    int hidden;
    int x;			       /* original geometry of the */
    int y;			       /* window if it's maximized */
    unsigned int w;
    unsigned int h;
    unsigned window_shortcuts; /* mask like 1<<shortcut_number */
	char *mark_key;	/* serialised mark key label */
} WSavedState;

typedef struct WWindowState {
    char *instance;
    char *class;
    char *command;
    pid_t pid;
    WSavedState *state;
    struct WWindowState *next;
} WWindowState;

typedef void* WMagicNumber;

void wWindowDestroy(WWindow *wwin);
WWindow *wWindowCreate(void);

#ifdef USE_XSHAPE
void wWindowSetShape(WWindow *wwin);
void wWindowClearShape(WWindow *wwin);
#endif

WWindow *wManageWindow(WScreen *scr, Window window);

void wUnmanageWindow(WWindow *wwin, Bool restore, Bool destroyed);

void wWindowSingleFocus(WWindow *wwin);
/* Whether it is still among the windows of the screen. What handles other events may lose it */
Bool wWindowIsThere(const WScreen *scr, const WWindow *wwin);

void wWindowFocusPrev(WWindow *wwin, Bool inSameWorkspace);
void wWindowFocusNext(WWindow *wwin, Bool inSameWorkspace);
void wWindowFocus(WWindow *wwin, WWindow *owin);
void wWindowUnfocus(WWindow *wwin);

void wWindowUpdateName(WWindow *wwin, const char *newTitle);
void wWindowConstrainSize(WWindow *wwin, unsigned int *nwidth, unsigned int *nheight);
void wWindowCropSize(WWindow *wwin, unsigned int maxw, unsigned int maxh,
                     unsigned int *nwidth, unsigned int *nheight);
void wWindowConfigure(WWindow *wwin, int req_x, int req_y,
                      int req_width, int req_height);

void wWindowMove(WWindow *wwin, int req_x, int req_y);
void wWindowSnapToHead(WWindow *wwin);

void wWindowSynthConfigureNotify(WWindow *wwin);

WWindow *wWindowFor(Window window);


void wWindowConfigureBorders(WWindow *wwin);

void wWindowUpdateButtonImages(WWindow *wwin);

void wWindowSaveState(WWindow *wwin);

void wWindowChangeWorkspace(WWindow *wwin, int workspace);
void wWindowChangeWorkspaceRelative(WWindow *wwin, int amount);

void wWindowSetKeyGrabs(WWindow *wwin);

void wWindowResetMouseGrabs(WWindow *wwin);

WWindow *wManageInternalWindow(WScreen *scr, Window window, Window owner,
                               const char *title, int x, int y,
                               int width, int height);

void wWindowSetupInitialAttributes(WWindow *wwin, int *level, int *workspace);

void wWindowUpdateGNUstepAttr(WWindow *wwin, GNUstepWMAttributes *attr);

void wWindowMap(WWindow *wwin);

void wWindowUnmap(WWindow *wwin);

void wWindowDeleteSavedStatesForPID(pid_t pid);

WMagicNumber wWindowAddSavedState(const char *instance, const char *class, const char *command,
                                  pid_t pid, WSavedState *state);

WMagicNumber wWindowGetSavedState(Window win);

void wWindowDeleteSavedState(WMagicNumber id);

Bool wWindowIsFullyCovered(WWindow *wwin);
Bool wWindowObscuresWindow(WWindow *wwin, WWindow *obscured);

void wWindowSetOmnipresent(WWindow *wwin, Bool flag);

/* Vim-like window marking management */
void wWindowSetMark(WWindow *wwin, const char *label);
void wWindowUnsetMark(WWindow *wwin);

#ifdef XKB_BUTTON_HINT
#endif

#endif
