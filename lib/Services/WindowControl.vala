//
// Copyright (C) 2011-2012 Robert Dyer, Rico Tzschichholz
//
// This file is part of Plank.
//
// Plank is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// Plank is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

namespace Plank {
  public enum Struts {
    LEFT,
    RIGHT,
    TOP,
    BOTTOM,
    LEFT_START,
    LEFT_END,
    RIGHT_START,
    RIGHT_END,
    TOP_START,
    TOP_END,
    BOTTOM_START,
    BOTTOM_END,
    N_VALUES
  }

  public class WindowControl : GLib.Object {
    // when working on a group of windows, wait this amount between each action
    public const uint WINDOW_GROUP_DELAY = 10000U;
    // when changing a viewport, wait this time (for viewport change animations) before continuing
    public const uint VIEWPORT_CHANGE_DELAY = 200U;

    static uint delayed_focus_timer_id = 0U;
    static Xfw.Window? delayed_focus_window = null;

    WindowControl () {
    }

    public static void initialize () {
      WindowingAdapter.initialize ();
      unowned Xfw.Screen screen = WindowingAdapter.get_screen ();

      screen.window_manager_changed.connect_after (window_manager_changed);
      screen.window_closed.connect_after (handle_window_closed);

      message ("Windowing backend: %s", WindowingAdapter.get_windowing_name ());
    }

    static void window_manager_changed () {
      warning ("Windowing backend changed: %s", WindowingAdapter.get_windowing_name ());
    }

    static void handle_window_closed (Xfw.Window window) {
      if (delayed_focus_timer_id > 0U && delayed_focus_window == window) {
        GLib.Source.remove (delayed_focus_timer_id);
        delayed_focus_timer_id = 0U;
        delayed_focus_window = null;
      }
    }

    public static unowned Gdk.Pixbuf? get_app_icon (Xfw.Application app) {
      unowned Gdk.Pixbuf? pbuf = app.get_icon (48, 1);
      if (pbuf != null && !app.icon_is_fallback ())
        return pbuf;

      foreach (unowned Xfw.Window window in get_ordered_window_stack (app)) {
        if (window == null)
          continue;

        pbuf = window.get_icon (48, 1);
        if (pbuf != null && !window.icon_is_fallback ())
          return pbuf;
      }

      return null;
    }

    public static unowned Gdk.Pixbuf? get_window_icon (Xfw.Window window) {
      unowned Gdk.Pixbuf? pbuf = window.get_icon (48, 1);
      if (window.icon_is_fallback ())
        pbuf = null;

      return pbuf;
    }

    public static unowned Xfw.Workspace? get_window_workspace (Xfw.Window window) {
      return window.get_workspace ();
    }

    public static bool has_maximized_window (Xfw.Application app) {
      foreach (unowned Xfw.Window window in get_ordered_window_stack (app)) {
        if (window != null && window.is_maximized ())
          return true;
      }

      return false;
    }

    public static bool has_minimized_window (Xfw.Application app) {
      foreach (unowned Xfw.Window window in get_ordered_window_stack (app)) {
        if (window != null && window.is_minimized ())
          return true;
      }

      return false;
    }

    public static bool has_window_on_workspace (Xfw.Application app, Xfw.Workspace? workspace) {
      if (workspace == null)
        return has_window (app);

      foreach (unowned Xfw.Window window in get_ordered_window_stack (app)) {
        if (window == null || window.is_skip_tasklist ())
          continue;

        if (WindowingAdapter.is_window_visible_on_workspace (window, workspace))
          return true;
      }

      return false;
    }

    public static int window_on_workspace_count (Xfw.Application app, Xfw.Workspace? workspace) {
      if (workspace == null)
        return window_count (app);

      int count = 0;
      foreach (unowned Xfw.Window window in get_ordered_window_stack (app)) {
        if (window == null || window.is_skip_tasklist ())
          continue;

        if (WindowingAdapter.is_window_visible_on_workspace (window, workspace))
          count += 1;
      }

      return count;
    }

    public static bool has_window (Xfw.Application app) {
      foreach (unowned Xfw.Window window in get_ordered_window_stack (app)) {
        if (window != null && !window.is_skip_tasklist ())
          return true;
      }

      return false;
    }

    public static int window_count (Xfw.Application app) {
      int count = 0;

      foreach (unowned Xfw.Window window in get_ordered_window_stack (app)) {
        if (window != null && !window.is_skip_tasklist ())
          count += 1;
      }

      return count;
    }

    public static void update_icon_regions (Xfw.Application app, Gdk.Rectangle rect) {
      foreach (unowned Xfw.Window window in app.get_windows ()) {
        if (window != null)
          WindowingAdapter.set_window_icon_geometry (window, rect);
      }
    }

    public static void close_window (Xfw.Window window, uint32 event_time) {
      WindowingAdapter.close_window (window, event_time);
    }

    public static void close_all (Xfw.Application app, uint32 event_time) {
      foreach (unowned Xfw.Window window in get_ordered_window_stack (app)) {
        if (window != null && !window.is_skip_tasklist ())
          WindowingAdapter.close_window (window, event_time);
      }
    }

    public static void close_all_in_workspace (Xfw.Application app, uint32 event_time) {
      unowned Xfw.Workspace? active_workspace = WindowingAdapter.get_active_workspace ();
      if (active_workspace == null)
        return;

      foreach (unowned Xfw.Window window in get_ordered_window_stack (app)) {
        if (window != null && !window.is_skip_tasklist () && WindowingAdapter.is_window_visible_on_workspace (window, active_workspace))
          WindowingAdapter.close_window (window, event_time);
      }
    }

    public static void focus_window (Xfw.Window window, uint32 event_time) {
      center_and_focus_window (window, event_time);
    }

    static int find_active_window_index (GLib.List<unowned Xfw.Window> windows) {
      int i = 0;
      for (unowned GLib.List<unowned Xfw.Window>? iter = windows; iter != null; iter = iter.next) {
        unowned Xfw.Window? window = iter.data;
        if (window != null && window.is_active ())
          return i;
        i += 1;
      }

      return -1;
    }

    public static void focus_previous (Xfw.Application app, uint32 event_time, bool focus_workspace) {
      var windows = get_ordered_window_stack (app);
      if (windows.length () == 0)
        return;

      if (focus_workspace) {
        unowned Xfw.Workspace? active_workspace = WindowingAdapter.get_active_workspace ();
        if (active_workspace != null)
          windows = filter_windows_on_workspace (windows, active_workspace);
      }

      int len = (int) windows.length ();
      if (len == 0)
        return;

      var i = find_active_window_index (windows);
      i = i >= 0 ? i - 1 : 0;
      if (i < 0)
        i = len - 1;

      unowned Xfw.Window? target = windows.nth_data ((uint) i);
      if (target != null)
        center_and_focus_window (target, event_time);
    }

    public static void focus_next (Xfw.Application app, uint32 event_time, bool focus_workspace) {
      var windows = get_ordered_window_stack (app);
      if (windows.length () == 0)
        return;

      if (focus_workspace) {
        unowned Xfw.Workspace? active_workspace = WindowingAdapter.get_active_workspace ();
        if (active_workspace != null)
          windows = filter_windows_on_workspace (windows, active_workspace);
      }

      int len = (int) windows.length ();
      if (len == 0)
        return;

      var i = find_active_window_index (windows);
      i = i >= 0 ? i + 1 : 0;
      if (i >= len)
        i = 0;

      unowned Xfw.Window? target = windows.nth_data ((uint) i);
      if (target != null)
        center_and_focus_window (target, event_time);
    }

    static GLib.List<unowned Xfw.Window> filter_windows_on_workspace (GLib.List<unowned Xfw.Window> windows, Xfw.Workspace workspace) {
      var filtered = new GLib.List<unowned Xfw.Window> ();
      for (unowned GLib.List<unowned Xfw.Window>? iter = windows; iter != null; iter = iter.next) {
        unowned Xfw.Window? window = iter.data;
        if (window != null && WindowingAdapter.is_window_visible_on_workspace (window, workspace))
          filtered.append (window);
      }

      return filtered;
    }

    public static void minimize (Xfw.Application app) {
      unowned Xfw.Workspace? active_workspace = WindowingAdapter.get_active_workspace ();
      foreach (unowned Xfw.Window window in get_ordered_window_stack (app)) {
        if (!window.is_minimized () && active_workspace != null
            && WindowingAdapter.is_window_visible_on_workspace (window, active_workspace)) {
          WindowingAdapter.set_window_minimized (window, true);
          Thread.usleep (WINDOW_GROUP_DELAY);
        }
      }
    }

    public static void restore (Xfw.Application app, uint32 event_time) {
      var stack = get_ordered_window_stack (app);
      stack.reverse ();
      unowned Xfw.Workspace? active_workspace = WindowingAdapter.get_active_workspace ();
      foreach (unowned Xfw.Window window in stack) {
        if (window.is_minimized () && active_workspace != null
            && WindowingAdapter.is_window_visible_on_workspace (window, active_workspace)) {
          WindowingAdapter.set_window_minimized (window, false);
          Thread.usleep (WINDOW_GROUP_DELAY);
        }
      }
    }

    public static void maximize (Xfw.Application app) {
      foreach (unowned Xfw.Window window in get_ordered_window_stack (app))
        if (!window.is_maximized ())
          WindowingAdapter.set_window_maximized (window, true);
    }

    public static void unmaximize (Xfw.Application app) {
      foreach (unowned Xfw.Window window in get_ordered_window_stack (app))
        if (window.is_maximized ())
          WindowingAdapter.set_window_maximized (window, false);
    }

    public static GLib.List<unowned Xfw.Window> get_ordered_window_stack (Xfw.Application app) {
      var windows = new GLib.List<unowned Xfw.Window> ();

      unowned GLib.List<Xfw.Window>? stack = WindowingAdapter.get_windows_stacked ();
      for (unowned GLib.List<Xfw.Window>? iter = stack; iter != null; iter = iter.next) {
        unowned Xfw.Window? window = iter.data;
        if (window == null)
          continue;

        if (WindowingAdapter.application_owns_window (app, window))
          windows.append (window);
      }

      if (windows.length () > 0)
        return windows;

      unowned GLib.List<Xfw.Window>? app_windows = app.get_windows ();
      for (unowned GLib.List<Xfw.Window>? iter = app_windows; iter != null; iter = iter.next) {
        unowned Xfw.Window? window = iter.data;
        if (window != null)
          windows.append (window);
      }

      return windows;
    }

    public static void smart_focus (Xfw.Application app, uint32 event_time) {
      var windows = get_ordered_window_stack (app);

      var not_in_viewport = true;
      var urgent = false;
      unowned Xfw.Workspace? active_workspace = WindowingAdapter.get_active_workspace ();

      foreach (unowned Xfw.Window window in windows) {
        if (!window.is_skip_tasklist () && active_workspace != null && WindowingAdapter.is_window_visible_on_workspace (window, active_workspace))
          not_in_viewport = false;
        if (window.is_urgent ())
          urgent = true;
      }

      // Focus off-viewport window if it needs attention
      if (not_in_viewport || urgent) {
        foreach (unowned Xfw.Window window in windows) {
          if (urgent && !window.is_urgent ())
            continue;

          if (!window.is_skip_tasklist ()) {
            intelligent_focus_off_viewport_window (window, windows, event_time);
            return;
          }
        }
      }

      // Unminimize minimized windows if there is one or more
      foreach (unowned Xfw.Window window in windows) {
        if (window.is_minimized () && active_workspace != null && WindowingAdapter.is_window_visible_on_workspace (window, active_workspace)) {
          foreach (unowned Xfw.Window w in windows)
            if (w.is_minimized () && WindowingAdapter.is_window_visible_on_workspace (w, active_workspace)) {
              WindowingAdapter.set_window_minimized (w, false);
              Thread.usleep (WINDOW_GROUP_DELAY);
            }
          return;
        }
      }

      // Minimize all windows if this application owns the active window
      foreach (unowned Xfw.Window window in windows) {
        if ((window.is_active () && active_workspace != null && WindowingAdapter.is_window_visible_on_workspace (window, active_workspace))
            || window == WindowingAdapter.get_screen ().get_active_window ()) {
          foreach (unowned Xfw.Window w in windows)
            if (!w.is_minimized () && active_workspace != null && WindowingAdapter.is_window_visible_on_workspace (w, active_workspace)
                && w.get_window_type () != Xfw.WindowType.DOCK) {
              WindowingAdapter.set_window_minimized (w, true);
              Thread.usleep (WINDOW_GROUP_DELAY);
            }
          return;
        }
      }

      // Get all windows on the current workspace in the foreground
      foreach (unowned Xfw.Window window in windows) {
        if (active_workspace != null && WindowingAdapter.is_window_visible_on_workspace (window, active_workspace)) {
          foreach (unowned Xfw.Window w in windows)
            if (WindowingAdapter.is_window_visible_on_workspace (w, active_workspace)) {
              center_and_focus_window (w, event_time);
              Thread.usleep (WINDOW_GROUP_DELAY);
            }
          return;
        }
      }

      // Focus most-top window and all others on its workspace
      if (windows.length () == 0)
        return;

      unowned Xfw.Window? target_window = windows.nth_data (0);
      if (target_window != null)
        intelligent_focus_off_viewport_window (target_window, windows, event_time);
    }

    static void intelligent_focus_off_viewport_window (Xfw.Window target_window,
                                                       GLib.List<unowned Xfw.Window> additional_windows, uint32 event_time) {
      additional_windows.reverse ();

      foreach (unowned Xfw.Window window in additional_windows) {
        if (window == target_window)
          continue;
        if (!window.is_minimized () && windows_share_viewport (target_window, window)) {
          center_and_focus_window (window, event_time);
          Thread.usleep (WINDOW_GROUP_DELAY);
        }
      }

      center_and_focus_window (target_window, event_time);

      if (additional_windows.length () <= 1)
        return;

      if (delayed_focus_timer_id > 0U)
        GLib.Source.remove (delayed_focus_timer_id);

      delayed_focus_window = target_window;
      delayed_focus_timer_id = Gdk.threads_add_timeout (VIEWPORT_CHANGE_DELAY, () => {
        delayed_focus_timer_id = 0U;
        if (delayed_focus_window != null)
          WindowingAdapter.activate_window (delayed_focus_window, event_time);
        delayed_focus_window = null;
        return false;
      });
    }

    static bool windows_share_viewport (Xfw.Window? first, Xfw.Window? second) {
      if (first == null || second == null)
        return false;

      unowned Xfw.Workspace? workspace = first.get_workspace ();
      if (workspace == null)
        workspace = second.get_workspace ();

      if (workspace == null)
        return false;

      if (WindowingAdapter.is_virtual_workspace (workspace))
        return first.is_in_viewport (workspace) && second.is_in_viewport (workspace);

      return first.is_on_workspace (workspace) && second.is_on_workspace (workspace);
    }

    static void center_and_focus_window (Xfw.Window w, uint32 event_time) {
      unowned Xfw.Workspace? workspace = w.get_workspace ();
      unowned Xfw.Workspace? active_workspace = WindowingAdapter.get_active_workspace ();

      if (workspace != null && workspace != active_workspace) {
        try {
          workspace.activate ();
        } catch (Error e) {
          warning ("Failed to activate workspace via Xfw: %s", e.message);
        }
      }

      if (w.is_minimized ())
        WindowingAdapter.set_window_minimized (w, false);

      WindowingAdapter.activate_window (w, event_time);
    }

    public static Gdk.Rectangle get_easy_geometry (Xfw.Window window) {
      return window_geometry (window);
    }

    static Gdk.Rectangle window_geometry (Xfw.Window window) {
      Gdk.Rectangle rect = {};
      unowned Gdk.Rectangle? geo = window.get_geometry ();
      if (geo != null) {
        rect.x = geo.x;
        rect.y = geo.y;
        rect.width = geo.width;
        rect.height = geo.height;
      }
      return rect;
    }
  }
}
