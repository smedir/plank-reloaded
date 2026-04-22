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
  /**
   * A dock item for applications (with .desktop launchers).
   */
  public class ApplicationDockItem : DockItem {
    // for FDO Desktop Actions
    // see http://standards.freedesktop.org/desktop-entry-spec/desktop-entry-spec-latest.html#extra-actions
    private const string DESKTOP_ACTION_KEY = "Actions";
    private const string DESKTOP_ACTION_GROUP_NAME = "Desktop Action %s";

    // for the Unity static quicklists
    // see https://wiki.edubuntu.org/Unity/LauncherAPI#Static_Quicklist_entries
    private const string UNITY_QUICKLISTS_KEY = "X-Ayatana-Desktop-Shortcuts";
    private const string UNITY_QUICKLISTS_SHORTCUT_GROUP_NAME = "%s Shortcut Group";
    private const string UNITY_QUICKLISTS_TARGET_KEY = "TargetEnvironment";
    private const string UNITY_QUICKLISTS_TARGET_VALUE = "Unity";

    private const int MAX_WINDOW_NAME_LENGTH = 80;

    private const string[] SUPPORTED_GETTEXT_DOMAINS_KEYS = { "X-Ubuntu-Gettext-Domain", "X-GNOME-Gettext-Domain" };

    /**
     * Signal fired when the item's 'keep in dock' menu item is pressed.
     */
    public signal void pin_launcher ();

    /**
     * Signal fired when the application associated with this item closes.
     */
    public signal void app_closed ();

    /**
     * Signal fired when the application associated with this item opened a new window.
     */
    public signal void app_window_added ();

    /**
     * Signal fired when the application associated with this item closed a window.
     */
    public signal void app_window_removed ();

#if HAVE_DBUSMENU
    /**
     * The dock item's quicklist-dbusmenu.
     */
    DbusmenuGtk.Client? Quicklist { get; set; default = null; }
#endif

    Xfw.Application ? app = null;
    Gee.HashSet<Xfw.Window> tracked_windows;
    public Xfw.Application? App {
      internal get {
        return app;
      }
      internal construct set {
        if (app == value)
          return;

        if (app != null)
          app_signals_disconnect (app);

        app = value;

        if (app != null) {
          app_signals_connect (app);
          initialize_states ();
          if (is_running ())
            app_window_added ();
        } else {
          reset_application_status ();
        }

        unity_update_application_uri ();
      }
    }

    Gee.ArrayList<string> supported_mime_types;
    Gee.ArrayList<string> actions;
    Gee.HashMap<string, string> actions_map;

    string? unity_application_uri = null;
    string? unity_dbusname = null;

    /**
     * {@inheritDoc}
     */
    public ApplicationDockItem.with_dockitem_file (GLib.File file)
    {
      GLib.Object (Prefs : new DockItemPreferences.with_file (file));
    }

    /**
     * {@inheritDoc}
     */
    public ApplicationDockItem.with_dockitem_filename (string filename)
    {
      GLib.Object (Prefs : new DockItemPreferences.with_filename (filename));
    }

    construct
    {
      supported_mime_types = new Gee.ArrayList<string> ();
      actions = new Gee.ArrayList<string> ();
      actions_map = new Gee.HashMap<string, string> ();
      tracked_windows = new Gee.HashSet<Xfw.Window> ();

      load_from_launcher ();
    }

    ~ApplicationDockItem () {
      supported_mime_types = null;
      actions = null;
      actions_map = null;

      App = null;
#if HAVE_DBUSMENU
      Quicklist = null;
#endif
    }

    void app_signals_connect (Xfw.Application app) {
      app.icon_changed.connect_after (handle_app_icon_changed);

      var matcher = Matcher.get_default ();
      matcher.active_window_changed.connect_after (handle_active_window_changed);
      matcher.window_opened.connect_after (handle_window_added);
      matcher.window_closed.connect_after (handle_window_removed);

      sync_tracked_windows ();
    }

    void app_signals_disconnect (Xfw.Application app) {
      app.icon_changed.disconnect (handle_app_icon_changed);

      var matcher = Matcher.get_default ();
      matcher.active_window_changed.disconnect (handle_active_window_changed);
      matcher.window_opened.disconnect (handle_window_added);
      matcher.window_closed.disconnect (handle_window_removed);

      disconnect_all_tracked_windows ();
    }

    void initialize_states ()
    requires (App != null)
    {
      handle_active_changed (has_active_window ());
      handle_urgent_changed (has_urgent_window ());

      update_indicator (UpdateIndicatorEvent.INITIALIZE);
    }

    public bool is_running () {
      return (App != null && WindowControl.has_window (App));
    }

    public bool is_window () {
      if (App == null)
        return false;

      return launcher_uri_for_application (App) == null;
    }

    void handle_active_changed (bool is_active) {
      var was_active = (State & ItemState.ACTIVE) == ItemState.ACTIVE;

      if (is_active && !was_active) {
        LastActive = GLib.get_monotonic_time ();
        State |= ItemState.ACTIVE;
      } else if (!is_active && was_active) {
        LastActive = GLib.get_monotonic_time ();
        State &= ~ItemState.ACTIVE;
      }
    }

    public void set_urgent (bool is_urgent) {
      handle_urgent_changed (is_urgent);
    }

    void handle_urgent_changed (bool is_urgent) {
      var was_urgent = (State & ItemState.URGENT) == ItemState.URGENT;

      if (is_urgent && !was_urgent) {
        LastUrgent = GLib.get_monotonic_time ();
        State |= ItemState.URGENT;
      } else if (!is_urgent && was_urgent) {
        State &= ~ItemState.URGENT;
      }
    }

    [CCode (instance_pos = -1)]
    void handle_window_added (Xfw.Window child) {
      if (App == null || !WindowingAdapter.application_owns_window (App, child))
        return;

      connect_tracked_window (child);
      handle_active_changed (has_active_window ());
      handle_urgent_changed (has_urgent_window ());
      update_indicator (UpdateIndicatorEvent.WINDOW_ADDED);
      app_window_added ();
    }

    [CCode (instance_pos = -1)]
    void handle_window_removed (Xfw.Window child) {
      if (!tracked_windows.remove (child))
        return;

      disconnect_tracked_window (child);
      handle_active_changed (has_active_window ());
      handle_urgent_changed (has_urgent_window ());
      update_indicator (UpdateIndicatorEvent.WINDOW_REMOVED);
      app_window_removed ();
    }

    [CCode (instance_pos = -1)]
    void handle_active_window_changed (Xfw.Window? previous, Xfw.Window? current) {
      if (App == null)
        return;

      bool was_active = previous != null && WindowingAdapter.application_owns_window (App, previous);
      bool is_active = current != null && WindowingAdapter.application_owns_window (App, current);
      if (was_active != is_active)
        handle_active_changed (is_active);
    }

    [CCode (instance_pos = -1)]
    void handle_app_icon_changed () {
      if (!(this is TransientDockItem) || App == null)
        return;

      Text = App.get_name ();
      ForcePixbuf = WindowControl.get_app_icon (App);
    }

    [CCode (instance_pos = -1)]
    void handle_window_name_changed () {
      if (this is TransientDockItem && App != null)
        Text = App.get_name ();
    }

    [CCode (instance_pos = -1)]
    void handle_window_state_changed (Xfw.WindowState changed_mask, Xfw.WindowState new_state) {
      handle_active_changed (has_active_window ());
      handle_urgent_changed (has_urgent_window ());
    }

    [CCode (instance_pos = -1)]
    void handle_window_closed () {
      handle_active_changed (has_active_window ());
      handle_urgent_changed (has_urgent_window ());
    }

    void sync_tracked_windows () {
      disconnect_all_tracked_windows ();
      if (App == null)
        return;

      unowned GLib.List<Xfw.Window>? windows = App.get_windows ();
      for (unowned GLib.List<Xfw.Window>? iter = windows; iter != null; iter = iter.next) {
        unowned Xfw.Window? window = iter.data;
        if (window != null)
          connect_tracked_window (window);
      }
    }

    void connect_tracked_window (Xfw.Window window) {
      if (!tracked_windows.add (window))
        return;

      window.state_changed.connect_after (handle_window_state_changed);
      window.name_changed.connect_after (handle_window_name_changed);
      window.closed.connect_after (handle_window_closed);
    }

    void disconnect_tracked_window (Xfw.Window window) {
      window.state_changed.disconnect (handle_window_state_changed);
      window.name_changed.disconnect (handle_window_name_changed);
      window.closed.disconnect (handle_window_closed);
    }

    void disconnect_all_tracked_windows () {
      foreach (Xfw.Window window in tracked_windows)
        disconnect_tracked_window (window);
      tracked_windows.clear ();
    }

    bool has_active_window () {
      foreach (Xfw.Window window in tracked_windows)
        if (window != null && window.is_active ())
          return true;
      return false;
    }

    bool has_urgent_window () {
      foreach (Xfw.Window window in tracked_windows)
        if (window != null && window.is_urgent ())
          return true;
      return false;
    }

    internal static string? launcher_uri_for_application (Xfw.Application? app) {
      if (app == null)
        return null;

      unowned string class_id = app.get_class_id ();
      if (class_id == null || class_id == "")
        return null;

      var app_uri = "application://%s.desktop".printf (class_id);
      File? desktop_file = ApplicationDockItemProvider.desktop_file_for_application_uri (app_uri);
      if (desktop_file != null)
        return desktop_file.get_uri ();

      return null;
    }

    internal void close_application () {
      if (App == null)
        return;

      App = null;
      app_closed ();
    }

    public void external_update_indicator () {
      update_indicator (UpdateIndicatorEvent.EXTERNAL);
    }

    void update_indicator (UpdateIndicatorEvent event) {
      var is_running = is_running ();

      if (!is_running) {
        if (Indicator != IndicatorState.NONE)
          Indicator = IndicatorState.NONE;
        return;
      }

      unowned DefaultApplicationDockItemProvider? default_provider = (Container as DefaultApplicationDockItemProvider);
      int window_count = Helpers.window_count (App, default_provider);

      bool trigger_update = false;

      if (window_count == 0) {
        if (Indicator != IndicatorState.NONE) {
          Indicator = IndicatorState.NONE;
        }
        if (event == UpdateIndicatorEvent.WINDOW_REMOVED) {
          trigger_update = true;
        }
      } else if (window_count == 1) {
        if (Indicator != IndicatorState.SINGLE) {
          Indicator = IndicatorState.SINGLE;
        }
        if (event != UpdateIndicatorEvent.WINDOW_REMOVED) {
          trigger_update = true;
        }
      } else {
        if (Indicator != IndicatorState.SINGLE_PLUS) {
          Indicator = IndicatorState.SINGLE_PLUS;
        }
        if (event == UpdateIndicatorEvent.RUNNING_CHANGED) {
          trigger_update = true;
        }
      }

      if (event == UpdateIndicatorEvent.EXTERNAL) {
        return;
      }

      if (!trigger_update) {
        return;
      }

      // If the item isn't transient, then it will always be on the dock,
      // no need to update visible elements.
      unowned TransientDockItem? transient = (this as TransientDockItem);
      if (transient == null) {
        return;
      }

      default_provider?.trigger_update_visible_elements (false);
    }

    inline void reset_application_status () {
      handle_urgent_changed (false);
      handle_active_changed (false);

      if (Indicator != IndicatorState.NONE)
        Indicator = IndicatorState.NONE;
    }

    void launch () {
      System.get_default ().launch (File.new_for_uri (Prefs.Launcher));
    }

    /**
     * {@inheritDoc}
     */
    protected override AnimationType on_clicked (PopupButton button, Gdk.ModifierType mod, uint32 event_time) {
      unowned DefaultApplicationDockItemProvider? default_provider = (Container as DefaultApplicationDockItemProvider);

      if (!is_window ()) {
        if (button == PopupButton.MIDDLE
            || (button == PopupButton.LEFT && (App == null || Helpers.window_count (App, default_provider) == 0
                                               || (mod & Gdk.ModifierType.CONTROL_MASK) == Gdk.ModifierType.CONTROL_MASK))) {
          launch ();
          return AnimationType.BOUNCE;
        }
      }

      if (button == PopupButton.LEFT && App != null && Helpers.window_count (App, default_provider) > 0) {
        WindowControl.smart_focus (App, event_time);
        return AnimationType.DARKEN;
      }

      return AnimationType.NONE;
    }

    /**
     * {@inheritDoc}
     */
    protected override AnimationType on_scrolled (Gdk.ScrollDirection direction, Gdk.ModifierType mod, uint32 event_time) {
      if (App == null || WindowControl.window_count (App) == 0)
        return AnimationType.NONE;

      if (GLib.get_monotonic_time () - LastScrolled < ITEM_SCROLL_DURATION * 1000)
        return AnimationType.DARKEN;

      LastScrolled = GLib.get_monotonic_time ();

      unowned DefaultApplicationDockItemProvider? default_provider = (Container as DefaultApplicationDockItemProvider);

      if (direction == Gdk.ScrollDirection.UP || direction == Gdk.ScrollDirection.LEFT) {
        WindowControl.focus_previous (App, event_time, Helpers.current_workspace_only (default_provider));
      } else {
        WindowControl.focus_next (App, event_time, Helpers.current_workspace_only (default_provider));
      }

      return AnimationType.DARKEN;
    }

    string shorten_window_name (string window_name) {
      const string[] WINDOW_NAME_PATTERN = { "%s - (.+)", "(.+) - %s", "%s – (.+)", "(.+) – %s", "%s: (.+)" };
      const string[] APP_NAME_DELIMITER = { " ", "-", "–" };

      string[] app_strings = null;
      foreach (unowned string d in APP_NAME_DELIMITER) {
        app_strings = string_split_combine (Text, d);
        if (app_strings.length > 1)
          break;
      }

      MatchInfo? m;
      foreach (unowned string p in WINDOW_NAME_PATTERN) {
        foreach (unowned string s in app_strings) {
          if (s.char_count () < 3)
            continue;

          try {
            var r = new Regex ("^%s$".printf (p.printf (s)),
                               RegexCompileFlags.CASELESS | RegexCompileFlags.ANCHORED | RegexCompileFlags.DOLLAR_ENDONLY,
                               RegexMatchFlags.ANCHORED | RegexMatchFlags.NOTEMPTY);
            r.match (window_name, RegexMatchFlags.ANCHORED | RegexMatchFlags.NOTEMPTY, out m);
            if (m.matches ())
              return m.fetch (1);
          } catch (RegexError e) {
            warning (e.message);
          }
        }
      }

      return window_name;
    }

    /**
     * {@inheritDoc}
     */
    public override Gee.ArrayList<Gtk.MenuItem> get_menu_items () {
      var items = new Gee.ArrayList<Gtk.MenuItem> ();

      unowned GLib.List<Xfw.Window>? windows = null;
      if (App != null)
        windows = App.get_windows ();
      unowned Xfw.Application? app = App;

      var window_count = 0U;
      unowned DefaultApplicationDockItemProvider? default_provider = (Container as DefaultApplicationDockItemProvider);

      if (windows != null)
        window_count = Helpers.window_count (App, default_provider);

      if (default_provider != null
          && !default_provider.Prefs.LockItems
          && !is_window ()) {
        var item = new Gtk.CheckMenuItem.with_mnemonic (_("_Keep in Dock"));
        item.active = !(this is TransientDockItem);
        item.activate.connect (() => pin_launcher ());
        items.add (item);
      }

      var event_time = Gtk.get_current_event_time ();
      if (is_running () && window_count > 0 && app != null) {
        var item = create_menu_item ((window_count > 1 ? _("_Close All") : _("_Close")), "window-close-symbolic;;window-close");
        if (Helpers.current_workspace_only (default_provider)) {
          item.activate.connect (() => WindowControl.close_all_in_workspace (app, event_time));
        } else {
          item.activate.connect (() => WindowControl.close_all (app, event_time));
        }
        items.add (item);
      }

#if HAVE_DBUSMENU
      if (Quicklist != null) {
        if (items.size > 0)
          items.add (new Gtk.SeparatorMenuItem ());

        var dm_root = Quicklist.get_root ();
        if (dm_root != null) {
          Logger.verbose ("%i quicklist menuitems for %s", dm_root.get_children ().length (), Text);
          foreach (var menuitem in dm_root.get_children ())
            items.add (Quicklist.menuitem_get (menuitem));
        }
      }
#endif

      if (!is_window () && actions.size > 0) {
        if (items.size > 0)
          items.add (new Gtk.SeparatorMenuItem ());

        foreach (var s in actions) {
          var values = actions_map.get (s).split (";;");

          var item = create_menu_item (s, values[1], true);
          item.activate.connect (() => {
            try {
              AppInfo.create_from_commandline (values[0], null, AppInfoCreateFlags.NONE).launch (null, null);
            } catch {}
          });
          items.add (item);
        }
      }

      if (is_running () && window_count > 1 && windows != null) {
        if (items.size > 0)
          items.add (new Gtk.SeparatorMenuItem ());

        bool cw_only = Helpers.current_workspace_only (default_provider);
        unowned Xfw.Workspace? active_workspace = WindowingAdapter.get_active_workspace ();

        foreach (var window in windows) {
          if (window == null || window.is_skip_tasklist ()) {
            continue;
          }

          if (cw_only && WindowControl.get_window_workspace (window) != active_workspace) {
            continue;
          }

          var pbuf = WindowControl.get_window_icon (window);
          var window_name = window.get_name () ?? Text;
          window_name = shorten_window_name (window_name);
          window_name = Helpers.truncate_middle (window_name, MAX_WINDOW_NAME_LENGTH);

          var window_item = new Gtk.MenuItem ();
          var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
          box.margin_end = 5;

          Gtk.Image image;
          if (pbuf != null) {
            int width, height;
            Gtk.icon_size_lookup (Gtk.IconSize.MENU, out width, out height);

            if (width != pbuf.width || height != pbuf.height) {
              pbuf = DrawingService.ar_scale (pbuf, width, height);
            }
            image = new Gtk.Image.from_pixbuf (pbuf);
          } else {
            image = new Gtk.Image.from_icon_name (Icon, Gtk.IconSize.MENU);
          }

          var label = new Gtk.Label (window_name);
          label.halign = Gtk.Align.START;
          label.valign = Gtk.Align.CENTER;
          label.hexpand = true;

          var close_icon = new Gtk.Image.from_icon_name ("window-close-symbolic", Gtk.IconSize.MENU);

          box.pack_start (image, false, false, 0);
          box.pack_start (label, true, true, 0);
          box.pack_end (close_icon, false, false, 0);

          window_item.add (box);
          window_item.show_all ();

          bool was_close_click = false;

          window_item.button_release_event.connect ((event) => {
            Gtk.Allocation close_allocation;
            close_icon.get_allocation (out close_allocation);

            int close_x, close_y;
            if (close_icon.translate_coordinates (window_item, 0, 0, out close_x, out close_y)) {
              if (event.x >= close_x &&
                  event.x <= close_x + close_allocation.width &&
                  event.y >= close_y &&
                  event.y <= close_y + close_allocation.height) {

                was_close_click = true;
                WindowControl.close_window(window, event_time);
              }
            }

            return false;
          });

          window_item.activate.connect (() => {
            if (was_close_click) {
              return;
            }

            if (!window.is_active ()) {
              WindowControl.focus_window (window, event_time);
            }
          });

          if (window.is_active ()) {
            label.set_sensitive (false);
            image.set_sensitive (false);
          }

          items.add (window_item);
        }
      }

      return items;
    }

    /**
     * {@inheritDoc}
     */
    public override string get_drop_text () {
      return _("Drop to open with %s").printf (Text);
    }

    /**
     * {@inheritDoc}
     */
    public override bool can_accept_drop (Gee.ArrayList<string> uris) {
      if (uris == null || is_window ())
        return false;

      // if they dont specify mimes but have '%F' etc in their Exec, assume any file allowed
      // FIXME also check if the Exec key has %F/%f/%U/%u in it
      if (supported_mime_types.size == 0 /* && .. */)
        return true;

      try {
        foreach (var uri in uris) {
          var info = File.new_for_uri (uri).query_info (FileAttribute.STANDARD_CONTENT_TYPE, FileQueryInfoFlags.NONE);
          unowned string uri_content_type = info.get_content_type ();
          foreach (var content_type in supported_mime_types)
            if (ContentType.is_a (uri_content_type, content_type) || ContentType.equals (uri_content_type, content_type))
              return true;
        }
      } catch {}

      return false;
    }

    /**
     * {@inheritDoc}
     */
    public override bool accept_drop (Gee.ArrayList<string> uris) {
      var files = new Gee.ArrayList<File> ();
      foreach (var uri in uris)
        files.add (File.new_for_uri (uri));

      System.get_default ().launch_with_files (File.new_for_uri (Prefs.Launcher), files.to_array ());

      return true;
    }

    /**
     * {@inheritDoc}
     */
    protected override void load_from_launcher () {
      if (Prefs.Launcher == "")
        return;

      unity_update_application_uri ();

      string icon, text;
      parse_launcher (Prefs.Launcher, out icon, out text, actions, actions_map, supported_mime_types);
      Icon = icon;
      ForcePixbuf = null;
      Text = text;
    }

    /**
     * Parses a launcher to get the text, icon and actions.
     *
     * @param launcher the launcher file (.desktop file) to parse
     * @param icon the icon key from the launcher
     * @param text the text key from the launcher
     * @param actions a list of all actions by name
     * @param actions_map a map of actions from name to exec;;icon
     * @param mimes a list of all supported mime types
     */
    public static void parse_launcher (string launcher, out string icon, out string text, Gee.ArrayList<string>? actions = null, Gee.Map<string, string>? actions_map = null, Gee.ArrayList<string>? mimes = null) {
      icon = "";
      text = "";

      if (launcher == null || launcher == "")
        return;

      KeyFile file;

      try {
        file = new KeyFile ();
        file.load_from_file (Filename.from_uri (launcher), 0);
      } catch (Error e) {
        critical ("%s: %s", launcher, e.message);
        return;
      }

      try {
        text = file.get_locale_string (KeyFileDesktop.GROUP, KeyFileDesktop.KEY_NAME);

        if (file.has_key (KeyFileDesktop.GROUP, KeyFileDesktop.KEY_ICON))
          icon = file.get_locale_string (KeyFileDesktop.GROUP, KeyFileDesktop.KEY_ICON);

        var type = file.get_string (KeyFileDesktop.GROUP, KeyFileDesktop.KEY_TYPE);
        switch (type) {
        default :
        case KeyFileDesktop.TYPE_APPLICATION :
          break;
        case KeyFileDesktop.TYPE_DIRECTORY :
          if (icon == "")
            icon = "inode-directory";
          return;
        case KeyFileDesktop.TYPE_LINK :
          if (icon == "")
            icon = "document";
          return;
        }
      } catch (KeyFileError e) {
        critical ("%s: %s", launcher, e.message);
        return;
      }

      try {
        if (mimes != null && file.has_key (KeyFileDesktop.GROUP, KeyFileDesktop.KEY_MIME_TYPE)) {
          var mimestrings = file.get_string_list (KeyFileDesktop.GROUP, KeyFileDesktop.KEY_MIME_TYPE);
          foreach (unowned string mime in mimestrings)
            mimes.add (ContentType.from_mime_type (mime));
        }

        string? textdomain = null;
        foreach (unowned string domain_key in SUPPORTED_GETTEXT_DOMAINS_KEYS)
          if (file.has_key (KeyFileDesktop.GROUP, domain_key)) {
            textdomain = file.get_string (KeyFileDesktop.GROUP, domain_key);
            break;
          }

        // get FDO Desktop Actions
        // see http://standards.freedesktop.org/desktop-entry-spec/desktop-entry-spec-latest.html#extra-actions
        // get the Unity static quicklists
        // see https://wiki.edubuntu.org/Unity/LauncherAPI#Static Quicklist entries
        if (actions != null && actions_map != null) {
          actions.clear ();
          actions_map.clear ();

          string[] keys = { DESKTOP_ACTION_KEY, UNITY_QUICKLISTS_KEY };

          foreach (unowned string key in keys) {
            if (!file.has_key (KeyFileDesktop.GROUP, key))
              continue;

            foreach (unowned string action in file.get_string_list (KeyFileDesktop.GROUP, key)) {
              var group = DESKTOP_ACTION_GROUP_NAME.printf (action);
              if (!file.has_group (group)) {
                group = UNITY_QUICKLISTS_SHORTCUT_GROUP_NAME.printf (action);
                if (!file.has_group (group))
                  continue;
              }

              // check for TargetEnvironment
              if (file.has_key (group, UNITY_QUICKLISTS_TARGET_KEY)) {
                var target = file.get_string (group, UNITY_QUICKLISTS_TARGET_KEY);
                if (target != UNITY_QUICKLISTS_TARGET_VALUE && target != "Plank")
                  continue;
              }

              // check for NotShowIn
              if (file.has_key (group, KeyFileDesktop.KEY_NOT_SHOW_IN)) {
                var found = false;

                foreach (unowned string s in file.get_string_list (group, KeyFileDesktop.KEY_NOT_SHOW_IN))
                  if (s == "Plank") {
                    found = true;
                    break;
                  }

                if (found)
                  continue;
              }

              // check for OnlyShowIn
              if (file.has_key (group, KeyFileDesktop.KEY_ONLY_SHOW_IN)) {
                var found = false;

                foreach (unowned string s in file.get_string_list (group, KeyFileDesktop.KEY_ONLY_SHOW_IN))
                  if (s == UNITY_QUICKLISTS_TARGET_VALUE || s == "Plank") {
                    found = true;
                    break;
                  }

                if (!found)
                  continue;
              }

              var action_name = file.get_locale_string (group, KeyFileDesktop.KEY_NAME);

              var action_icon = "";
              if (file.has_key (group, KeyFileDesktop.KEY_ICON))
                action_icon = file.get_locale_string (group, KeyFileDesktop.KEY_ICON);

              var action_exec = "";
              if (file.has_key (group, KeyFileDesktop.KEY_EXEC))
                action_exec = file.get_string (group, KeyFileDesktop.KEY_EXEC);

              // apply given gettext-domain if available
              if (textdomain != null)
                action_name = GLib.dgettext (textdomain, action_name).dup ();

              actions.add (action_name);
              actions_map.set (action_name, "%s;;%s".printf (action_exec, action_icon));
            }
          }
        }
      } catch (KeyFileError e) {
        critical ("%s: %s", launcher, e.message);
        return;
      }
    }

    void unity_update_application_uri () {
      unity_application_uri = null;

      string? desktop_file = Launcher;
      if (App != null)
        desktop_file = launcher_uri_for_application (App);
      if (desktop_file == null || desktop_file == "")
        return;

      string basename;
      if (desktop_file.has_prefix ("application://")) {
        basename = desktop_file.replace ("application://", "");
      } else {
        string launcher_path;
        try {
          launcher_path = Filename.from_uri (desktop_file);
        } catch (ConvertError e) {
          warning ("%s: %s", desktop_file, e.message);
          return;
        }
        basename = Path.get_basename (launcher_path);
      }

      if (basename == null || basename == "")
        return;

      unity_application_uri = "application://%s".printf (basename);
    }

    /**
     * Get libunity application URI
     *
     * @return the libunity application uri of this item, or NULL
     */
    public unowned string ? get_unity_application_uri () {
      return unity_application_uri;
    }

    /**
     * Get current libunity dbusname
     *
     * @return the dbusname which provides the LauncherEntry interface, or NULL
     */
    public unowned string ? get_unity_dbusname () {
      return unity_dbusname;
    }

    /**
     * Whether this item provides information worth showing
     */
    public bool has_unity_info () {
      return (ProgressVisible || CountVisible);
    }

    /**
     * Update this item's remote libunity value based on the given data
     *
     * @param sender_name the corressponding dbusname
     * @param prop_iter the data in a standardize format from libunity
     */
    public void unity_update (string sender_name, VariantIter prop_iter) {
      unity_dbusname = sender_name;

      string prop_key;
      Variant prop_value;

      while (prop_iter.next ("{sv}", out prop_key, out prop_value)) {
        if (prop_key == "count") {
          var val = prop_value.get_int64 ();
          if (Count != val)
            Count = val;
        } else if (prop_key == "count-visible") {
          var val = prop_value.get_boolean ();
          if (CountVisible != val)
            CountVisible = val;
        } else if (prop_key == "progress") {
          var val = nround (prop_value.get_double (), 3U);
          if (Progress != val)
            Progress = val;
        } else if (prop_key == "progress-visible") {
          var val = prop_value.get_boolean ();
          if (ProgressVisible != val)
            ProgressVisible = val;
        } else if (prop_key == "urgent") {
          set_urgent (prop_value.get_boolean ());
#if HAVE_DBUSMENU
        } else if (prop_key == "quicklist") {
          /* The value is the object path of the dbusmenu */
          unowned string dbus_path = prop_value.get_string ();
          // Make sure we don't update our Quicklist instance if isn't necessary
          if (Quicklist == null || Quicklist.dbus_object != dbus_path)
            if (dbus_path != "") {
              Logger.verbose ("Loading dynamic quicklists for %s (%s)", Text, sender_name);
              Quicklist = new DbusmenuGtk.Client (sender_name, dbus_path);
            } else {
              Quicklist = null;
            }
#endif
        }
      }
    }

    /**
     * Reset this item's remote libunity values
     */
    public void unity_reset () {
      unity_dbusname = null;

      Count = 0;
      CountVisible = false;
      Progress = 0.0;
      ProgressVisible = false;
      set_urgent (false);
#if HAVE_DBUSMENU
      Quicklist = null;
#endif
    }
  }
}
