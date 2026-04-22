//
//  Copyright (C) 2011-2012 Robert Dyer, Rico Tzschichholz
//
//  This file is part of Plank.
//
//  Plank is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  Plank is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

namespace Plank {
  /**
   * Wrapper for application/window tracking backed by libxfce4windowing.
   */
  public class Matcher : GLib.Object {
    public signal void active_window_changed (Xfw.Window? old_win, Xfw.Window? new_win);
    public signal void window_opened (Xfw.Window w);
    public signal void window_closed (Xfw.Window w);

    public signal void active_application_changed (Xfw.Application? old_app, Xfw.Application? new_app);
    public signal void application_opened (Xfw.Application app);
    public signal void application_closed (Xfw.Application app);

    static Matcher? matcher = null;

    public static Matcher get_default () {
      if (matcher == null)
        matcher = new Matcher ();
      return matcher;
    }

    Xfw.Screen? screen = null;
    Xfw.Window? current_active_window = null;
    Xfw.Application? current_active_application = null;

    Gee.HashSet<Xfw.Window> known_windows;
    Gee.HashMap<Xfw.Application, int> app_window_counts;

    private Matcher () {
    }

    construct {
      known_windows = new Gee.HashSet<Xfw.Window> ();
      app_window_counts = new Gee.HashMap<Xfw.Application, int> ();

      WindowingAdapter.initialize ();
      screen = WindowingAdapter.get_screen ();
      screen.window_opened.connect_after (handle_window_opened);
      screen.window_closed.connect_after (handle_window_closed);
      screen.active_window_changed.connect_after (handle_active_window_changed);

      unowned GLib.List<Xfw.Window>? windows = screen.get_windows ();
      for (unowned GLib.List<Xfw.Window>? iter = windows; iter != null; iter = iter.next) {
        unowned Xfw.Window? window = iter.data;
        if (window == null)
          continue;
        track_window_open (window, false);
      }

      current_active_window = screen.get_active_window ();
      current_active_application = (current_active_window != null ? current_active_window.get_application () : null);
    }

    ~Matcher () {
      if (screen != null) {
        screen.window_opened.disconnect (handle_window_opened);
        screen.window_closed.disconnect (handle_window_closed);
        screen.active_window_changed.disconnect (handle_active_window_changed);
      }
      screen = null;
    }

    void track_window_open (Xfw.Window window, bool emit_signals = true) {
      if (!known_windows.add (window))
        return;

      if (emit_signals)
        window_opened (window);

      unowned Xfw.Application? app = window.get_application ();
      if (app == null)
        return;

      int count = app_window_counts.has_key (app) ? app_window_counts.get (app) : 0;
      app_window_counts.set (app, count + 1);
      if (count == 0 && emit_signals)
        application_opened (app);
    }

    void track_window_close (Xfw.Window window) {
      if (!known_windows.remove (window))
        return;

      window_closed (window);

      unowned Xfw.Application? app = window.get_application ();
      if (app == null)
        return;

      int count = app_window_counts.has_key (app) ? app_window_counts.get (app) : 0;
      if (count <= 1) {
        app_window_counts.unset (app);
        application_closed (app);
      } else {
        app_window_counts.set (app, count - 1);
      }
    }

    [CCode (instance_pos = -1)]
    void handle_window_opened (Xfw.Window window) {
      track_window_open (window);
    }

    [CCode (instance_pos = -1)]
    void handle_window_closed (Xfw.Window window) {
      track_window_close (window);
    }

    [CCode (instance_pos = -1)]
    void handle_active_window_changed (Xfw.Window previous) {
      unowned Xfw.Window? old_window = current_active_window;
      unowned Xfw.Window? new_window = screen.get_active_window ();
      current_active_window = new_window;
      active_window_changed (old_window, new_window);

      unowned Xfw.Application? old_app = current_active_application;
      unowned Xfw.Application? new_app = (new_window != null ? new_window.get_application () : null);
      if (old_app != new_app) {
        current_active_application = new_app;
        active_application_changed (old_app, new_app);
      }
    }

    public Gee.ArrayList<Xfw.Application> active_launchers () {
      var list = new Gee.ArrayList<Xfw.Application> ();
      foreach (var app in app_window_counts.keys)
        list.add (app);
      return list;
    }

    public Xfw.Application? app_for_uri (string uri) {
      string launcher;
      try {
        launcher = Filename.from_uri (uri);
      } catch (ConvertError e) {
        warning (e.message);
        return null;
      }

      var basename = Path.get_basename (launcher);
      var class_key = basename.replace (".desktop", "");
      foreach (var app in active_launchers ()) {
        unowned string class_id = app.get_class_id ();
        if (class_id == class_key || class_id.down ().contains (class_key.down ()))
          return app;
      }

      return null;
    }

    public void set_favorites (Gee.ArrayList<string> favs) {
      // No-op: BAMF favorites API has no direct Xfw equivalent.
    }
  }
}
