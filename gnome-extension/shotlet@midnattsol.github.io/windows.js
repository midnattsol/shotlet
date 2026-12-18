// Shotlet's floating windows, for extension.js.
//
// Mutter has no layer-shell protocol, and a Wayland client cannot place its
// own window or keep it above others. This does that for Shotlet's
// floating windows only: toplevels whose app id is
// "io.github.midnattsol.Shotlet" and whose title is a role tag.
//
//   shotlet:quick[:right|:left]
//                       the after-capture thumbnail stack: in that bottom
//                       corner (left without one) of the monitor under the
//                       pointer, above other windows, on every workspace,
//                       and the keyboard focus goes back to the window that
//                       had it when it appeared
//   shotlet:pin[:X:Y]  a pinned screenshot: above other windows, on every
//                       workspace (it may take the focus when clicked);
//                       with X:Y it first shows there (where the capture was)
//   shotlet:rec:X:Y     a recording's control, where Shotlet wants it
//   shotlet:scroll:X:Y  a scrolling capture's control, likewise
//
// The editor and the recording picker (fullscreen, titled "Shotlet") show
// a frozen frame of the desktop and fade their own dim in and out: they
// map and go away without mutter's zoom effects, which would scale that
// frame over the live desktop (two desktops overlapping for a few frames).
// (They also go away on a clear frame, which keeps the close clean without
// this extension; the open needs it.)
//
// Tagged windows are left out of Alt+Tab (both switchers build their lists
// from Meta.Display.get_tab_list, filtered here), and they and the editor
// out of the dash and docks (Shell.AppSystem.get_running): a Wayland client
// cannot set skip-taskbar itself. No polling: everything hangs off window
// signals, and destroy() undoes it.

import GLib from 'gi://GLib';
import Meta from 'gi://Meta';
import Shell from 'gi://Shell';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {InjectionManager} from 'resource:///org/gnome/shell/extensions/extension.js';
import {APP_ID, monotonicMs, roleOf} from './util.js';

// gap between the thumbnail window and the work area's edges (its own
// transparent margin adds to it)
const EDGE = 8;
// a focus change this soon after the thumbnail appears is mutter's
// focus-on-map, not the person clicking it
const FOCUS_ON_MAP_MS = 1000;
// roles whose windows stay where their title says
const PLACED_ROLES = new Set(['rec', 'scroll']);
// the editor's and the recording picker's title
const FULLSCREEN_TITLE = 'Shotlet';

// A window of Shotlet's that nobody goes back to: a tagged one, the editor
// or a picker.
function passing(win) {
    return win.get_wm_class() === APP_ID && (roleOf(win) || win.get_title() === FULLSCREEN_TITLE);
}

// Reject a repeated shortcut before freezing or encoding the desktop.
// A thumbnail, a pin or the settings window must not block a capture.
export function editorVisible() {
    return global.get_window_actors().some(actor => {
        const win = actor.meta_window;
        return win?.get_wm_class() === APP_ID && win.get_title() === FULLSCREEN_TITLE &&
            win.showing_on_its_workspace() && win.located_on_workspace(global.workspace_manager.get_active_workspace());
    });
}

export class ShotletWindows {
    constructor() {
        // window -> {ids: [signal ids], role, monitor, handed_back, born}
        this._windows = new Map();
        this._idleId = 0;
        this._createdId = global.display.connect('window-created',
            (_display, win) => this._watch(win));
        // going fullscreen is a size-change effect, and it takes the
        // skip meant for the map effect: skip the next one again
        this._quietActors = new Set();
        this._sizeChangeId = global.window_manager.connect('size-change', (_wm, actor) => {
            if (this._quietActors.has(actor))
                Main.wm.skipNextEffect(actor);
        });
        for (const actor of global.get_window_actors())
            this._watch(actor.meta_window);

        this._injections = new InjectionManager();
        this._injections.overrideMethod(Meta.Display.prototype, 'get_tab_list',
            original => function (...args) {
                return original.call(this, ...args).filter(w => !roleOf(w));
            });
        // Shotlet counts as running while it has a window of its own to go
        // back to (Settings, Recent captures)
        this._injections.overrideMethod(Shell.AppSystem.prototype, 'get_running',
            original => function () {
                return original.call(this).filter(app => {
                    const wins = app.get_id() === `${APP_ID}.desktop` ? app.get_windows() : [];
                    return wins.length === 0 || !wins.every(passing);
                });
            });
    }

    destroy() {
        if (this._idleId)
            GLib.source_remove(this._idleId);
        this._idleId = 0;
        this._injections.clear();
        this._injections = null;
        global.display.disconnect(this._createdId);
        this._createdId = 0;
        global.window_manager.disconnect(this._sizeChangeId);
        this._sizeChangeId = 0;
        this._quietActors.clear();
        for (const [win, st] of this._windows) {
            for (const id of st.ids)
                win.disconnect(id);
            if (st.role) {
                win.unmake_above();
                win.unstick();
            }
        }
        this._windows.clear();
        this._windows = null;
    }

    // Whether a window of this role shows on its workspace.
    showing(role) {
        return [...this._windows].some(([w, st]) => st.role === role && w.showing_on_its_workspace());
    }

    // The tagged windows of `role`.
    windows(role) {
        return [...this._windows].filter(([, st]) => st.role === role).map(([w]) => w);
    }

    _watch(win) {
        // a new Wayland window has no app id yet: decide once it has one
        const cls = win?.get_wm_class();
        if (!win || this._windows.has(win) || (cls && cls !== APP_ID))
            return;
        const st = {
            ids: [],
            role: null,
            monitor: global.display.get_current_monitor(),
            handed_back: false,
            born: monotonicMs(),
        };
        this._windows.set(win, st);
        // the title can arrive after the window: wait for the tag
        st.ids.push(win.connect('notify::title', () => this._apply(win)));
        st.ids.push(win.connect('notify::wm-class', () => {
            if (win.get_wm_class() === APP_ID)
                this._apply(win);
            else
                this._forget(win);
        }));
        st.ids.push(win.connect('size-changed', () => this._place(win)));
        // mutter places a window when it maps: move it after that
        st.ids.push(win.connect('shown', () => {
            this._place(win);
            st.shown = true;
        }));
        st.ids.push(win.connect('focus', () => this._onFocus(win)));
        st.ids.push(win.connect('unmanaged', () => this._forget(win)));
        this._apply(win);
    }

    _forget(win) {
        const st = this._windows?.get(win);
        if (!st)
            return;
        for (const id of st.ids)
            win.disconnect(id);
        this._windows.delete(win);
    }

    _apply(win) {
        const st = this._windows.get(win);
        const role = roleOf(win);
        if (st && !role && win.get_wm_class() === APP_ID && win.get_title() === FULLSCREEN_TITLE)
            this._quiet(win, st);
        if (!st || !role || st.role)
            return;
        st.role = role;
        // no zoom-in effect: thumbnails and pins fade in by themselves
        const actor = win.get_compositor_private();
        if (actor && (role === 'quick' || role === 'pin'))
            Main.wm.skipNextEffect(actor);
        win.make_above();
        win.stick();
        this._place(win);
    }

    // No map, minimize or destroy effect for a fullscreen editor or picker
    // (it closes clear and minimized: mutter backs it with black, which the
    // minimize effect would fade over the desktop).
    _quiet(win, st) {
        const actor = win.get_compositor_private();
        if (st.quiet || !actor)
            return;
        st.quiet = true;
        this._quietActors.add(actor);
        Main.wm.skipNextEffect(actor);
        st.ids.push(win.connect('notify::minimized', () => Main.wm.skipNextEffect(actor)));
        st.ids.push(win.connect('unmanaging', () => Main.wm.skipNextEffect(actor)));
        st.ids.push(win.connect('unmanaged', () => this._quietActors.delete(actor)));
    }

    _place(win) {
        const st = this._windows.get(win);
        if (!st || !(st.role === 'quick' || PLACED_ROLES.has(st.role) || this._placedPin(win, st)))
            return;
        const r = win.get_frame_rect();
        if (r.width === 0 || r.height === 0)
            return;
        const area = win.get_work_area_for_monitor(Math.min(st.monitor, global.display.get_n_monitors() - 1));
        // "shotlet:ROLE:X:Y", where Shotlet wants it; "shotlet:quick:CORNER"
        const parts = win.get_title().split(':');
        const [x, y] = st.role !== 'quick' ? parts.slice(2, 4).map(Number)
            : [parts[2] === 'right' ? area.x + area.width - r.width - EDGE : area.x + EDGE,
                area.y + area.height - r.height - EDGE];
        if (Number.isInteger(x) && Number.isInteger(y) && (r.x !== x || r.y !== y))
            win.move_frame(true, x, y);
    }

    // A pin with a place in its title goes there until it shows; after
    // that it is the person's to move.
    _placedPin(win, st) {
        return st.role === 'pin' && !st.shown && win.get_title().split(':').length === 4;
    }

    _onFocus(win) {
        const st = this._windows.get(win);
        if (!st || (st.role !== 'quick' && st.role !== 'rec'))
            return;
        const now = monotonicMs();
        if (st.handed_back || now - st.born > FOCUS_ON_MAP_MS)
            return;
        st.handed_back = true;
        // focus-on-map: hand the keyboard back, without raising anything,
        // to the most recently used window that is not Shotlet's (the
        // editor that just closed is Shotlet's too)
        const ws = global.workspace_manager.get_active_workspace();
        const prev = global.display.get_tab_list(Meta.TabList.NORMAL_ALL, ws)
            .find(w => w !== win && w.get_wm_class() !== APP_ID);
        if (!prev)
            return;
        if (this._idleId)
            GLib.source_remove(this._idleId);
        this._idleId = GLib.idle_add(GLib.PRIORITY_DEFAULT, () => {
            this._idleId = 0;
            if (this._windows?.has(win))
                prev.focus(global.get_current_time());
            return GLib.SOURCE_REMOVE;
        });
    }
}
