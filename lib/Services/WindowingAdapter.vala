//
// Copyright (C) 2026 Plank Reloaded Developers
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
  public class WindowingAdapter : Object {
    static Xfw.Screen? screen_cache = null;

    WindowingAdapter () {
    }

    public static void initialize () {
      Xfw.set_client_type (Xfw.ClientType.PAGER);
      screen_cache = Xfw.Screen.get_default ();
    }

    public static unowned Xfw.Screen get_screen () {
      if (screen_cache == null)
        screen_cache = Xfw.Screen.get_default ();
      return screen_cache;
    }

    public static unowned Xfw.WorkspaceGroup? get_active_workspace_group () {
      unowned Xfw.Workspace? active_workspace = get_active_workspace ();
      if (active_workspace != null) {
        unowned Xfw.WorkspaceGroup? group = active_workspace.get_workspace_group ();
        if (group != null)
          return group;
      }

      unowned Xfw.WorkspaceManager? manager = get_screen ().get_workspace_manager ();
      if (manager == null)
        return null;

      unowned GLib.List<Xfw.WorkspaceGroup>? groups = manager.list_workspace_groups ();
      for (var iter = groups; iter != null; iter = iter.next) {
        unowned Xfw.WorkspaceGroup? group = iter.data;
        if (group != null)
          return group;
      }

      return null;
    }

    public static unowned Xfw.Workspace? get_active_workspace () {
      unowned Xfw.Window? active_window = get_screen ().get_active_window ();
      if (active_window != null) {
        unowned Xfw.Workspace? workspace = active_window.get_workspace ();
        if (workspace != null)
          return workspace;
      }

      unowned Xfw.WorkspaceManager? manager = get_screen ().get_workspace_manager ();
      if (manager == null)
        return null;

      unowned GLib.List<Xfw.WorkspaceGroup>? groups = manager.list_workspace_groups ();
      for (var iter = groups; iter != null; iter = iter.next) {
        unowned Xfw.WorkspaceGroup? group = iter.data;
        if (group == null)
          continue;

        unowned Xfw.Workspace? workspace = group.get_active_workspace ();
        if (workspace != null)
          return workspace;
      }

      return null;
    }

    public static bool is_virtual_workspace (Xfw.Workspace? workspace) {
      return workspace != null && (workspace.get_state () & Xfw.WorkspaceState.VIRTUAL) != 0;
    }

    public static bool is_window_visible_on_workspace (Xfw.Window window, Xfw.Workspace workspace) {
      if (is_virtual_workspace (workspace))
        return window.is_in_viewport (workspace);

      return window.is_on_workspace (workspace);
    }

    public static unowned GLib.List<Xfw.Window>? get_windows_stacked () {
      return get_screen ().get_windows_stacked ();
    }

    public static unowned GLib.List<Xfw.Window>? get_windows () {
      return get_screen ().get_windows ();
    }

    public static unowned Xfw.Window? get_window_for_xid (uint32 xid) {
      for (var iter = get_windows_stacked (); iter != null; iter = iter.next) {
        unowned Xfw.Window? window = iter.data;
        if (window != null && (uint32) window.x11_get_xid () == xid)
          return window;
      }

      for (var iter = get_windows (); iter != null; iter = iter.next) {
        unowned Xfw.Window? window = iter.data;
        if (window != null && (uint32) window.x11_get_xid () == xid)
          return window;
      }

      return null;
    }

    public static bool application_owns_window (Xfw.Application app, Xfw.Window window) {
      if (app.get_instance (window) != null)
        return true;

      // Fallback for backends where instance mapping can be missing (e.g. some Chrome windows):
      // treat the window as belonging to the owning Xfw.Application if it is present in app windows.
      for (var iter = app.get_windows (); iter != null; iter = iter.next) {
        unowned Xfw.Window? app_window = iter.data;
        if (app_window == window)
          return true;
      }

      return false;
    }

    public static uint32 window_pid_for_application (Xfw.Application app, Xfw.Window window) {
      unowned Xfw.ApplicationInstance? instance = app.get_instance (window);
      if (instance != null)
        return (uint32) instance.get_pid ();

      // Fallback when no instance is available for this window:
      // collapse to one logical instance for the application.
      for (var iter = app.get_instances (); iter != null; iter = iter.next) {
        unowned Xfw.ApplicationInstance? app_instance = iter.data;
        if (app_instance != null)
          return (uint32) app_instance.get_pid ();
      }

      return 0U;
    }

    public static unowned Xfw.Seat? get_default_seat () {
      for (var iter = get_screen ().get_seats (); iter != null; iter = iter.next) {
        unowned Xfw.Seat? seat = iter.data;
        if (seat != null)
          return seat;
      }

      return null;
    }

    public static void activate_window (Xfw.Window window, uint32 event_time) {
      try {
        unowned Xfw.Seat? seat = get_default_seat ();
        if (seat != null)
          window.activate (seat, event_time);
      } catch (Error e) {
        warning ("Failed to activate window via Xfw: %s", e.message);
      }
    }

    public static void close_window (Xfw.Window window, uint32 event_time) {
      try {
        window.close (event_time);
      } catch (Error e) {
        warning ("Failed to close window via Xfw: %s", e.message);
      }
    }

    public static void set_window_minimized (Xfw.Window window, bool minimized) {
      try {
        window.set_minimized (minimized);
      } catch (Error e) {
        warning ("Failed to set minimized state via Xfw: %s", e.message);
      }
    }

    public static void set_window_maximized (Xfw.Window window, bool maximized) {
      try {
        window.set_maximized (maximized);
      } catch (Error e) {
        warning ("Failed to set maximized state via Xfw: %s", e.message);
      }
    }

    public static void set_window_icon_geometry_by_xid (uint32 xid, Gdk.Rectangle rect) {
      unowned Xfw.Window? window = get_window_for_xid (xid);
      if (window == null)
        return;

      set_window_icon_geometry (window, rect);
    }

    public static void set_window_icon_geometry (Xfw.Window window, Gdk.Rectangle rect) {
      unowned Gdk.Window? root = Gdk.get_default_root_window ();
      if (root == null)
        return;

      try {
        window.set_button_geometry (root, rect);
      } catch (Error e) {
        warning ("Failed to set icon geometry via Xfw: %s", e.message);
      }
    }

    public static string get_windowing_name () {
      switch (Xfw.windowing_get ()) {
      case Xfw.Windowing.X11:
        return "x11";
      case Xfw.Windowing.WAYLAND:
        return "wayland";
      case Xfw.Windowing.GNOME_DBUS:
        return "gnome-dbus";
      default:
        return "unknown";
      }
    }
  }
}
