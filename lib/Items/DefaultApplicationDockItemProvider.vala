//
// Copyright (C) 2013 Rico Tzschichholz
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
   * The default container and controller class for managing application dock items on a dock.
   */
    public class DefaultApplicationDockItemProvider : ApplicationDockItemProvider {
      public DockPreferences Prefs { get; construct; }

      bool current_workspace_only;
      Xfw.WorkspaceManager? workspace_manager = null;
      GLib.List<unowned Xfw.WorkspaceGroup> connected_workspace_groups = new GLib.List<unowned Xfw.WorkspaceGroup> ();

    /**
     * Creates the default container for dock items.
     *
     * @param prefs the preferences of the dock which owns this provider
     */
    public DefaultApplicationDockItemProvider (DockPreferences prefs, File launchers_dir) {
      Object (Prefs: prefs, LaunchersDir: launchers_dir);
      Text = "DefaultApplicationDockItemProvider";
    }

    construct
    {
      Prefs.notify["CurrentWorkspaceOnly"].connect (handle_setting_changed);
      Prefs.notify["PinnedOnly"].connect (handle_pinned_only_changed);

      current_workspace_only = Prefs.CurrentWorkspaceOnly;

      if (current_workspace_only)
        connect_windowing ();
    }

    ~DefaultApplicationDockItemProvider () {
      Prefs.notify["CurrentWorkspaceOnly"].disconnect (handle_setting_changed);
      Prefs.notify["PinnedOnly"].disconnect (handle_pinned_only_changed);

      if (current_workspace_only)
        disconnect_windowing ();
    }

    public void trigger_update_visible_elements (bool update_indicator) {
      internal_update_visible_elements (update_indicator);
    }

    protected void internal_update_visible_elements (bool update_indicator) {
      Logger.verbose ("DefaultDockItemProvider.update_visible_items ()");

      if (Prefs.CurrentWorkspaceOnly) {
        unowned Xfw.Workspace? active_workspace = WindowingAdapter.get_active_workspace ();
        foreach (var item in internal_elements) {
          unowned TransientDockItem? transient = (item as TransientDockItem);

          item.IsAttached = (transient == null || transient.App == null || active_workspace == null
                             || WindowControl.has_window_on_workspace (transient.App, active_workspace));

          if (update_indicator && item.IsAttached) {
            unowned ApplicationDockItem? app_item = (item as ApplicationDockItem);
            if (app_item != null) {
              app_item.external_update_indicator ();
            }
          }
        }
      } else {
        foreach (var item in internal_elements) {
          unowned TransientDockItem? transient = (item as TransientDockItem);

          if (transient == null || transient.App == null) {
            item.IsAttached = true;
          } else {
            unowned Xfw.Application? app = transient.App;
            item.IsAttached = (app != null && WindowControl.has_window (app));
          }

          if (update_indicator && item.IsAttached) {
            unowned ApplicationDockItem? app_item = (item as ApplicationDockItem);
            if (app_item != null) {
              app_item.external_update_indicator ();
            }
          }
        }
      }

      base.update_visible_elements ();
    }

    protected override void update_visible_elements () {
      internal_update_visible_elements (true);
    }

    /**
     * {@inheritDoc}
     */
    public override void prepare () {
      if (!Prefs.PinnedOnly)
        add_transient_items ();

      var favs = new Gee.ArrayList<string> ();

      foreach (var element in internal_elements) {
        unowned ApplicationDockItem? item = (element as ApplicationDockItem);
        if (item != null && !(item is TransientDockItem))
          favs.add (item.Launcher);
      }

      Matcher.get_default ().set_favorites (favs);
    }

    protected override void app_opened (Xfw.Application app) {
      unowned ApplicationDockItem? found = item_for_application (app);
      if (found != null) {
        found.App = app;
        return;
      }

      if (Prefs.PinnedOnly)
        return;

      // Make sure plank never shows up if we don't want the dock item.
      if (!Prefs.ShowDockItem) {
        string? desktop_file = ApplicationDockItem.launcher_uri_for_application (app);
        if (desktop_file != null && desktop_file.contains ("plank.desktop")) {
          return;
        }
      }

      var new_item = new TransientDockItem.with_application (app);

      add (new_item);
    }

    void handle_item_app_closed (DockItem item) {
      if (item is TransientDockItem
          && !(((TransientDockItem) item).has_unity_info ()))
        remove (item);
    }

    void connect_windowing () {
      unowned Xfw.Screen screen = WindowingAdapter.get_screen ();

      screen.active_window_changed.connect_after (handle_window_changed);
      screen.window_closed.connect_after (handle_window_closed);

      workspace_manager = screen.get_workspace_manager ();
      if (workspace_manager != null) {
        workspace_manager.workspace_group_created.connect_after (handle_workspace_group_changed);
        workspace_manager.workspace_group_destroyed.connect_after (handle_workspace_group_changed);
      }
      connect_workspace_group_signals ();
    }

    void disconnect_windowing () {
      unowned Xfw.Screen screen = WindowingAdapter.get_screen ();

      screen.active_window_changed.disconnect (handle_window_changed);
      screen.window_closed.disconnect (handle_window_closed);

      disconnect_workspace_group_signals ();
      if (workspace_manager != null) {
        workspace_manager.workspace_group_created.disconnect (handle_workspace_group_changed);
        workspace_manager.workspace_group_destroyed.disconnect (handle_workspace_group_changed);
      }
    }

    [CCode (instance_pos = -1)]
    void handle_window_changed (Xfw.Window previous) {
      update_visible_elements ();
    }

    [CCode (instance_pos = -1)]
    void handle_window_closed (Xfw.Window window) {
      update_visible_elements ();
    }

    [CCode (instance_pos = -1)]
    void handle_workspace_changed (Xfw.Workspace? previous) {
      unowned Xfw.Workspace? active_workspace = WindowingAdapter.get_active_workspace ();
      if (active_workspace != null && WindowingAdapter.is_virtual_workspace (active_workspace))
        return;

      update_visible_elements ();
    }

    [CCode (instance_pos = -1)]
    void handle_viewports_changed () {
      unowned Xfw.Workspace? active_workspace = WindowingAdapter.get_active_workspace ();
      if (active_workspace != null && !WindowingAdapter.is_virtual_workspace (active_workspace))
        return;

      update_visible_elements ();
    }

    [CCode (instance_pos = -1)]
    void handle_workspace_group_changed (Xfw.WorkspaceGroup group) {
      connect_workspace_group_signals ();
      update_visible_elements ();
    }

    void connect_workspace_group_signals () {
      disconnect_workspace_group_signals ();
      if (workspace_manager == null)
        return;

      unowned GLib.List<Xfw.WorkspaceGroup>? groups = workspace_manager.list_workspace_groups ();
      for (unowned GLib.List<Xfw.WorkspaceGroup>? iter = groups; iter != null; iter = iter.next) {
        unowned Xfw.WorkspaceGroup? group = iter.data;
        if (group == null)
          continue;

        group.active_workspace_changed.connect_after (handle_workspace_changed);
        group.viewports_changed.connect_after (handle_viewports_changed);
        connected_workspace_groups.append (group);
      }
    }

    void disconnect_workspace_group_signals () {
      foreach (unowned Xfw.WorkspaceGroup group in connected_workspace_groups) {
        if (group == null)
          continue;

        group.active_workspace_changed.disconnect (handle_workspace_changed);
        group.viewports_changed.disconnect (handle_viewports_changed);
      }

      connected_workspace_groups = new GLib.List<unowned Xfw.WorkspaceGroup> ();
    }

    void handle_setting_changed () {
      if (current_workspace_only == Prefs.CurrentWorkspaceOnly)
        return;

      current_workspace_only = Prefs.CurrentWorkspaceOnly;

      if (current_workspace_only)
        connect_windowing ();
      else
        disconnect_windowing ();

      update_visible_elements ();
    }

    void handle_pinned_only_changed () {
      if (Prefs.PinnedOnly)
        remove_transient_items ();
      else
        add_transient_items ();
    }

    void add_transient_items () {
      var transient_items = new Gee.ArrayList<DockElement> ();

      // Match running applications to their available dock-items
      foreach (var app in Matcher.get_default ().active_launchers ()) {
        unowned ApplicationDockItem? found = item_for_application (app);
        if (found != null) {
          found.App = app;
          continue;
        }

        transient_items.add (new TransientDockItem.with_application (app));
      }

      add_all (transient_items);
    }

    void remove_transient_items () {
      var transient_items = new Gee.ArrayList<DockElement> ();

      foreach (var element in internal_elements) {
        if (element is TransientDockItem)
          transient_items.add (element);
      }

      remove_all (transient_items);
    }

    protected override void connect_element (DockElement element) {
      base.connect_element (element);

      unowned ApplicationDockItem? appitem = (element as ApplicationDockItem);
      if (appitem != null) {
        appitem.app_closed.connect (handle_item_app_closed);
        appitem.pin_launcher.connect (pin_item);
      }
    }

    protected override void disconnect_element (DockElement element) {
      base.disconnect_element (element);

      unowned ApplicationDockItem? appitem = (element as ApplicationDockItem);
      if (appitem != null) {
        appitem.app_closed.disconnect (handle_item_app_closed);
        appitem.pin_launcher.disconnect (pin_item);
      }
    }

    protected override void handle_item_deleted (DockItem item) {
      unowned Xfw.Application? app = null;
      if (item is ApplicationDockItem)
        app = ((ApplicationDockItem) item).App;

      if (app == null || !WindowControl.has_window (app) || Prefs.PinnedOnly) {
        remove (item);
        return;
      }

      var new_item = new TransientDockItem.with_application (app);
      item.copy_values_to (new_item);

      replace (new_item, item);
    }

    public void pin_item (DockItem item) {
      if (!internal_elements.contains (item)) {
        critical ("Item '%s' does not exist in this DockItemProvider.", item.Text);
        return;
      }

      Logger.verbose ("DefaultDockItemProvider.pin_item ('%s[%s]')", item.Text, item.DockItemFilename);

      unowned ApplicationDockItem? app_item = (item as ApplicationDockItem);
      if (app_item == null)
        return;

      // delay automatic add of new dockitems while creating this new one
      delay_items_monitor ();

      if (item is TransientDockItem) {
        var dockitem_file = Factory.item_factory.make_dock_item (item.Launcher, LaunchersDir);
        if (dockitem_file == null)
          return;

        var new_item = new ApplicationDockItem.with_dockitem_file (dockitem_file);
        item.copy_values_to (new_item);

        replace (new_item, item);
      } else {
        if (!(app_item.is_running () || app_item.has_unity_info ()))
          remove (item);
        item.delete ();
      }

      resume_items_monitor ();
    }
  }
}
