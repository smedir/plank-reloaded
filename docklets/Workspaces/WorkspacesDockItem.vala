//
// Copyright (C) 2025 Plank Reloaded Developers
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

using Plank;

namespace Docky {
  public class WorkspacesDockItem : DockletItem {
    private ulong invert_color_handler_id = 0;
    private ulong live_previews_handler_id = 0;
    private ulong prefs_handler_id = 0;
    private uint setup_timer_id = 0;
    private uint redraw_timeout_id = 0;
    private Gee.HashMap<Xfw.Window, Gee.ArrayList<ulong>> window_signals =
      new Gee.HashMap<Xfw.Window, Gee.ArrayList<ulong>> ();
    private int workspace_count = 0;
    private int current_workspace = 0;
    private int rows;
    private int cols;
    private bool is_light_theme;
    private bool needs_update = true;
    private Xfw.WorkspaceManager? workspace_manager = null;
    private GLib.List<unowned Xfw.WorkspaceGroup> connected_workspace_groups = new GLib.List<unowned Xfw.WorkspaceGroup> ();

    private WorkspacesPreferences workspaces_prefs {
      get { return (WorkspacesPreferences) Prefs; }
    }

    public WorkspacesDockItem.with_dockitem_file (GLib.File file)
    {
      GLib.Object (Prefs: new WorkspacesPreferences.with_file (file));
    }

    construct
    {
      Icon = WorkspacesDocklet.ICON;
      Text = _("Workspaces");

      is_light_theme = false;

      WindowingAdapter.initialize ();
      setup_workspace_info ();

      invert_color_handler_id = workspaces_prefs.notify["InvertColor"].connect (() => {
        update_cache ();
      });

      connect_screen_signals ();

      live_previews_handler_id = workspaces_prefs.notify["LivePreviews"].connect (() => {
        if (workspaces_prefs.LivePreviews)
          register_window_tracking (null);
        else
          unregister_all_window_tracking ();

        queue_redraw ();
      });

      register_window_tracking (null);

      // Setup theme detection with a slight delay to ensure dock is ready
      setup_timer_id = Timeout.add (2000, () => {
        setup_theme_signals ();
        setup_timer_id = 0;
        return false;
      });
    }

    private void connect_screen_signals () {
      unowned Xfw.Screen screen = WindowingAdapter.get_screen ();
      screen.window_opened.connect_after (handle_window_event);
      screen.window_closed.connect_after (handle_window_closed);
      screen.window_stacking_changed.connect_after (handle_stacking_changed);

      workspace_manager = screen.get_workspace_manager ();
      if (workspace_manager != null) {
        workspace_manager.workspace_created.connect_after (handle_workspace_count_changed);
        workspace_manager.workspace_destroyed.connect_after (handle_workspace_count_changed);
        workspace_manager.workspace_group_created.connect_after (handle_workspace_group_changed);
        workspace_manager.workspace_group_destroyed.connect_after (handle_workspace_group_changed);
      }

      connect_workspace_group_signals ();
    }

    private void connect_workspace_group_signals () {
      disconnect_workspace_group_signals ();
      if (workspace_manager == null)
        return;

      unowned GLib.List<Xfw.WorkspaceGroup>? groups = workspace_manager.list_workspace_groups ();
      for (unowned GLib.List<Xfw.WorkspaceGroup>? iter = groups; iter != null; iter = iter.next) {
        unowned Xfw.WorkspaceGroup? group = iter.data;
        if (group == null)
          continue;

        group.active_workspace_changed.connect_after (handle_workspace_changed);
        group.workspace_added.connect_after (handle_workspace_count_changed);
        group.workspace_removed.connect_after (handle_workspace_count_changed);
        group.viewports_changed.connect_after (handle_viewports_changed);
        connected_workspace_groups.append (group);
      }
    }

    private void setup_theme_signals () {
      var dock = get_dock ();
      if (dock != null) {
        prefs_handler_id = dock.prefs.notify.connect ((s, p) => {
          if (p.name == "Theme")
            update_cache ();
        });

        update_cache ();
      } else {
        warning ("WorkspacesDockItem: dock controller still null after timer");
      }
    }

    ~WorkspacesDockItem () {
      if (setup_timer_id > 0) {
        Source.remove (setup_timer_id);
        setup_timer_id = 0;
      }

      if (invert_color_handler_id > 0) {
        workspaces_prefs.disconnect (invert_color_handler_id);
        invert_color_handler_id = 0;
      }

      if (live_previews_handler_id > 0) {
        workspaces_prefs.disconnect (live_previews_handler_id);
        live_previews_handler_id = 0;
      }

      disconnect_screen_signals ();
      disconnect_theme_signals ();
      unregister_all_window_tracking ();

      if (redraw_timeout_id > 0) {
        Source.remove (redraw_timeout_id);
        redraw_timeout_id = 0;
      }
    }

    private void disconnect_screen_signals () {
      unowned Xfw.Screen screen = WindowingAdapter.get_screen ();
      screen.window_opened.disconnect (handle_window_event);
      screen.window_closed.disconnect (handle_window_closed);
      screen.window_stacking_changed.disconnect (handle_stacking_changed);

      disconnect_workspace_group_signals ();
      if (workspace_manager != null) {
        workspace_manager.workspace_created.disconnect (handle_workspace_count_changed);
        workspace_manager.workspace_destroyed.disconnect (handle_workspace_count_changed);
        workspace_manager.workspace_group_created.disconnect (handle_workspace_group_changed);
        workspace_manager.workspace_group_destroyed.disconnect (handle_workspace_group_changed);
      }

      workspace_manager = null;
    }

    private void disconnect_workspace_group_signals () {
      foreach (unowned Xfw.WorkspaceGroup group in connected_workspace_groups) {
        if (group == null)
          continue;

        group.active_workspace_changed.disconnect (handle_workspace_changed);
        group.workspace_added.disconnect (handle_workspace_count_changed);
        group.workspace_removed.disconnect (handle_workspace_count_changed);
        group.viewports_changed.disconnect (handle_viewports_changed);
      }

      connected_workspace_groups = new GLib.List<unowned Xfw.WorkspaceGroup> ();
    }

    private void disconnect_theme_signals () {
      var dock = get_dock ();
      if (dock != null && prefs_handler_id > 0) {
        dock.prefs.disconnect (prefs_handler_id);
        prefs_handler_id = 0;
      }
    }

    private bool update_cache () {
      var dock = get_dock ();
      if (dock == null)
        return false;

      var theme = dock.renderer.theme;
      Gdk.RGBA fill_color = theme.FillStartColor;

      double brightness = calculate_brightness (fill_color);
      is_light_theme = brightness > 0.5;

      needs_update = false;
      queue_redraw ();

      return true;
    }

    private double calculate_brightness (Gdk.RGBA color) {
      return 0.299 * color.red + 0.587 * color.green + 0.114 * color.blue;
    }

    private Gee.ArrayList<Xfw.Workspace> get_sorted_workspaces () {
      var list = new Gee.ArrayList<Xfw.Workspace> ();
      unowned Xfw.Screen screen = WindowingAdapter.get_screen ();
      unowned Xfw.WorkspaceManager manager = screen.get_workspace_manager ();
      if (manager == null)
        return list;

      unowned GLib.List<Xfw.Workspace>? workspaces = manager.list_workspaces ();
      for (unowned GLib.List<Xfw.Workspace>? iter = workspaces; iter != null; iter = iter.next) {
        unowned Xfw.Workspace? workspace = iter.data;
        if (workspace != null)
          list.add (workspace);
      }

      list.sort ((a, b) => {
        int a_num = (int) a.get_number ();
        int b_num = (int) b.get_number ();
        if (a_num < b_num)
          return -1;
        if (a_num > b_num)
          return 1;
        return 0;
      });

      return list;
    }

    private Xfw.Workspace? get_workspace_by_index (int index) {
      var workspaces = get_sorted_workspaces ();
      if (index < 0 || index >= workspaces.size)
        return null;

      return workspaces[index];
    }

    private void setup_workspace_info () {
      var workspaces = get_sorted_workspaces ();
      workspace_count = workspaces.size;

      unowned Xfw.Workspace? active_workspace = WindowingAdapter.get_active_workspace ();
      current_workspace = 0;
      if (active_workspace != null) {
        for (int i = 0; i < workspaces.size; i++) {
          if (workspaces[i] == active_workspace) {
            current_workspace = i;
            break;
          }
        }
      }

      if (workspace_count <= 0)
        Text = _("Workspaces");
      else
        Text = _("Workspace %d of %d").printf (current_workspace + 1, workspace_count);
    }

    [CCode (instance_pos = -1)]
    private void handle_workspace_changed (Xfw.Workspace? previous) {
      setup_workspace_info ();
      queue_redraw ();
    }

    [CCode (instance_pos = -1)]
    private void handle_workspace_count_changed (Xfw.Workspace workspace) {
      setup_workspace_info ();
      queue_redraw ();
    }

    [CCode (instance_pos = -1)]
    private void handle_workspace_group_changed (Xfw.WorkspaceGroup group) {
      connect_workspace_group_signals ();
      setup_workspace_info ();
      queue_redraw ();
    }

    [CCode (instance_pos = -1)]
    private void handle_viewports_changed () {
      setup_workspace_info ();
      queue_redraw ();
    }

    [CCode (instance_pos = -1)]
    private void handle_window_event (Xfw.Window window) {
      register_window_tracking (window);
      queue_redraw ();
    }

    [CCode (instance_pos = -1)]
    private void handle_stacking_changed () {
      queue_redraw ();
    }

    [CCode (instance_pos = -1)]
    private void handle_window_closed (Xfw.Window window) {
      unregister_window_tracking (window);
      queue_redraw ();
    }

    private void register_window_tracking (Xfw.Window? new_window) {
      if (!workspaces_prefs.LivePreviews)
        return;

      if (new_window != null) {
        if (!window_signals.has_key (new_window)) {
          if (window_signals[new_window] == null)
            window_signals[new_window] = new Gee.ArrayList<ulong> ();

          ulong geom_handler_id = new_window.geometry_changed.connect (() => {
            queue_redraw ();
          });
          window_signals[new_window].add (geom_handler_id);

          ulong state_handler_id = new_window.state_changed.connect ((changed_mask, new_state) => {
            Xfw.WindowState interesting_states = Xfw.WindowState.MINIMIZED
              | Xfw.WindowState.MAXIMIZED;
            if ((changed_mask & interesting_states) != 0)
              queue_redraw ();
          });
          window_signals[new_window].add (state_handler_id);
        }
        return;
      }

      unowned Xfw.Screen screen = WindowingAdapter.get_screen ();
      foreach (unowned Xfw.Window window in screen.get_windows ())
        register_window_tracking (window);
    }

    private void unregister_window_tracking (Xfw.Window window) {
      if (window_signals.has_key (window)) {
        var handler_ids = window_signals[window];
        foreach (ulong id in handler_ids)
          window.disconnect (id);
        window_signals.unset (window);
      }
    }

    private void unregister_all_window_tracking () {
      foreach (var entry in window_signals.entries) {
        Xfw.Window window = entry.key;
        var handler_ids = entry.value;
        foreach (ulong id in handler_ids)
          window.disconnect (id);
      }
      window_signals.clear ();
    }

    protected override AnimationType on_clicked (PopupButton button, Gdk.ModifierType mod, uint32 event_time) {
      if (button == PopupButton.LEFT && workspace_count > 0) {
        int next_workspace = (current_workspace + 1) % workspace_count;
        switch_to_workspace (next_workspace);
      }

      return AnimationType.NONE;
    }

    protected override AnimationType on_scrolled (Gdk.ScrollDirection direction, Gdk.ModifierType mod, uint32 event_time) {
      if (workspace_count <= 0)
        return AnimationType.NONE;

      int new_workspace = current_workspace;

      if (direction == Gdk.ScrollDirection.UP || direction == Gdk.ScrollDirection.LEFT)
        new_workspace = (current_workspace - 1 + workspace_count) % workspace_count;
      else if (direction == Gdk.ScrollDirection.DOWN || direction == Gdk.ScrollDirection.RIGHT)
        new_workspace = (current_workspace + 1) % workspace_count;

      switch_to_workspace (new_workspace);

      return AnimationType.NONE;
    }

    private void switch_to_workspace (int workspace_num) {
      if (workspace_num == current_workspace)
        return;

      Xfw.Workspace? workspace = get_workspace_by_index (workspace_num);
      if (workspace == null)
        return;

      try {
        workspace.activate ();
      } catch (Error e) {
        warning ("Failed to activate workspace: %s", e.message);
      }
    }

    private void queue_redraw () {
      if (redraw_timeout_id > 0)
        Source.remove (redraw_timeout_id);

      redraw_timeout_id = Timeout.add (100, () => {
        redraw_timeout_id = 0;
        reset_icon_buffer ();
        return false;
      });
    }

    protected override void draw_icon (Surface surface) {
      if (needs_update) {
        bool updated = update_cache ();
        if (!updated)
          is_light_theme = false;
      }

      int width = surface.Width;
      int height = surface.Height;
      unowned Cairo.Context cr = surface.Context;

      cr.save ();
      cr.set_source_rgba (0, 0, 0, 0);
      cr.set_operator (Cairo.Operator.CLEAR);
      cr.paint ();
      cr.restore ();

      if (workspace_count <= 0)
        return;

      rows = cols = 1;

      if (workspace_count == 1) {
        rows = cols = 1;
      } else if (workspace_count == 2) {
        rows = 1;
        cols = 2;
      } else if (workspace_count == 3) {
        rows = 2;
        cols = 2;
      } else {
        cols = (int) Math.ceil (Math.sqrt (workspace_count));
        rows = (int) Math.ceil ((double) workspace_count / cols);
      }

      unowned Gdk.Screen? gdk_screen = Gdk.Screen.get_default ();
      int screen_width = (gdk_screen != null ? gdk_screen.get_width () : 1920);
      int screen_height = (gdk_screen != null ? gdk_screen.get_height () : 1080);
      bool is_horizontal = screen_width >= screen_height;

      double aspect_ratio = is_horizontal ? 4.0 / 3.0 : 3.0 / 4.0;
      double scale = 1.0;

      int max_cell_width = (int) Math.floor ((width * scale) / cols);
      int max_cell_height = (int) Math.floor ((height * scale) / rows);

      int cell_width, cell_height;

      if (max_cell_width < max_cell_height * aspect_ratio) {
        cell_width = max_cell_width;
        cell_height = (int) (cell_width / aspect_ratio);
      } else {
        cell_height = max_cell_height;
        cell_width = (int) (cell_height * aspect_ratio);
      }

      if (cell_width * cols > width * scale) {
        cell_width = (int) (width * scale / cols);
        cell_height = (int) (cell_width / aspect_ratio);
      }

      if (cell_height * rows > height * scale) {
        cell_height = (int) (height * scale / rows);
        cell_width = (int) (cell_height * aspect_ratio);
      }

      int grid_width = cell_width * cols;
      int grid_height = cell_height * rows;

      int offset_x = (width - grid_width) / 2;
      int offset_y = (height - grid_height) / 2;

      for (int i = 0; i < workspace_count; i++) {
        int row = i / cols;
        int col = i % cols;

        int x = offset_x + col * cell_width;
        int y = offset_y + row * cell_height;

        draw_workspace (cr, x, y, cell_width, cell_height, i);
      }
    }

    private void draw_workspace (Cairo.Context cr, int x, int y, int width, int height, int workspace_num) {
      int padding = 1;
      int border = 1;

      int x_padded = x + padding;
      int y_padded = y + padding;
      int width_padded = width - (padding * 2);
      int height_padded = height - (padding * 2);

      if (width_padded <= 0 || height_padded <= 0)
        return;

      cr.save ();
      cr.set_operator (Cairo.Operator.OVER);

      bool use_dark = !is_light_theme;
      if (workspaces_prefs.InvertColor)
        use_dark = !use_dark;

      cr.rectangle (x_padded, y_padded, width_padded, height_padded);
      if (use_dark)
        cr.set_source_rgba (0.13, 0.13, 0.15, 0.95);
      else
        cr.set_source_rgba (0.92, 0.92, 0.94, 0.95);
      cr.fill ();

      int x_inner = x_padded + border;
      int y_inner = y_padded + border;
      int width_inner = width_padded - (border * 2);
      int height_inner = height_padded - (border * 2);

      cr.rectangle (x_inner, y_inner, width_inner, height_inner);

      if (use_dark) {
        if (workspace_num == current_workspace)
          cr.set_source_rgba (0.15, 0.25, 0.40, 1.0);
        else
          cr.set_source_rgba (0.22, 0.22, 0.25, 1.0);
      } else {
        if (workspace_num == current_workspace)
          cr.set_source_rgba (0.90, 0.95, 1.0, 1.0);
        else
          cr.set_source_rgba (0.82, 0.82, 0.85, 1.0);
      }
      cr.fill ();

      if (workspaces_prefs.LivePreviews) {
        Xfw.Workspace? workspace = get_workspace_by_index (workspace_num);
        unowned Xfw.Screen screen = WindowingAdapter.get_screen ();
        unowned Gdk.Screen? gdk_screen = Gdk.Screen.get_default ();
        int screen_width = (gdk_screen != null ? gdk_screen.get_width () : 1920);
        int screen_height = (gdk_screen != null ? gdk_screen.get_height () : 1080);

        foreach (unowned Xfw.Window window in screen.get_windows ()) {
          if (window == null)
            continue;

          if (workspace != null && !WindowingAdapter.is_window_visible_on_workspace (window, workspace))
            continue;

          if (window.is_minimized () || window.get_window_type () != Xfw.WindowType.NORMAL)
            continue;

          unowned Gdk.Rectangle? window_geo = window.get_geometry ();
          if (window_geo == null)
            continue;

          int preview_x = x_inner + (window_geo.x * width_inner / int.max (screen_width, 1));
          int preview_y = y_inner + (window_geo.y * height_inner / int.max (screen_height, 1));
          int preview_width = window_geo.width * width_inner / int.max (screen_width, 1);
          int preview_height = window_geo.height * height_inner / int.max (screen_height, 1);

          preview_width = int.max (preview_width, 3);
          preview_height = int.max (preview_height, 3);

          cr.rectangle (preview_x, preview_y, preview_width, preview_height);

          Gdk.RGBA window_color;
          if (use_dark) {
            if (workspace_num == current_workspace)
              window_color = { 0.35, 0.55, 0.85, 0.7 };
            else
              window_color = { 0.75, 0.75, 0.78, 0.7 };
          } else {
            if (workspace_num == current_workspace)
              window_color = { 0.0, 0.4, 0.8, 0.7 };
            else
              window_color = { 0.3, 0.3, 0.33, 0.7 };
          }

          cr.set_source_rgba (window_color.red, window_color.green, window_color.blue, window_color.alpha);
          cr.fill ();
        }
      }

      cr.restore ();
    }

    public override Gee.ArrayList<Gtk.MenuItem> get_menu_items () {
      var items = new Gee.ArrayList<Gtk.MenuItem> ();
      var workspaces = get_sorted_workspaces ();

      for (int i = 0; i < workspaces.size; i++) {
        var workspace = workspaces[i];
        string name = workspace.get_name ();
        if (name == null || name == "")
          name = _("Workspace %d").printf (i + 1);

        var item = new Gtk.MenuItem.with_label (name);

        if (i == current_workspace) {
          var label = item.get_child () as Gtk.Label;
          if (label != null)
            label.set_markup ("<b>" + label.get_text () + "</b>");
        }

        int workspace_num = i;
        item.activate.connect (() => {
          switch_to_workspace (workspace_num);
        });

        items.add (item);
      }

      items.add (new Gtk.SeparatorMenuItem ());

      var invert_item = new Gtk.CheckMenuItem.with_mnemonic (_("_Invert Color"));
      invert_item.active = workspaces_prefs.InvertColor;
      invert_item.activate.connect (() => {
        workspaces_prefs.InvertColor = !workspaces_prefs.InvertColor;
      });
      items.add (invert_item);

      var live_previews_item = new Gtk.CheckMenuItem.with_mnemonic (_("_Live Previews"));
      live_previews_item.active = workspaces_prefs.LivePreviews;
      live_previews_item.activate.connect (() => {
        workspaces_prefs.LivePreviews = !workspaces_prefs.LivePreviews;
      });
      items.add (live_previews_item);

      return items;
    }
  }
}
