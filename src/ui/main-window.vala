/*
  Game Server Watcher
  Copyright (C) 2010-2026 Alexander Burobin

  This program is free software: you can redistribute it and/or modify
  it under the terms of the GNU Affero General Public License as
  published by the Free Software Foundation, either version 3 of the
  License, or (at your option) any later version.

  This program is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
  GNU Affero General Public License for more details.

  You should have received a copy of the GNU Affero General Public License
  along with this program.  If not, see <https://www.gnu.org/licenses/>.
*/

using Gtk;

namespace Gsw.Ui {

[GtkTemplate (ui = "/io/github/lxndr/gswatcher/ui/main-window.ui")]
class MainWindow : Adw.ApplicationWindow {
  public Gsw.BuddyList buddy_list { get; construct; }
  public Gsw.ServerList server_list { get; construct; }

  [GtkChild]
  private unowned Adw.ViewStack stack;

  [GtkChild]
  private unowned MenuButton add_server_menu_button;
  [GtkChild]
  private unowned Popover add_server_popover;
  [GtkChild]
  private unowned Entry add_server_address_entry;

  [GtkChild]
  private unowned MenuButton add_buddy_menu_button;
  [GtkChild]
  private unowned Popover add_buddy_popover;
  [GtkChild]
  private unowned Entry add_buddy_name_entry;

  [GtkChild]
  private unowned Paned main_paned;

  [GtkChild]
  private unowned Ui.ServerList server_list_ctl;
  [GtkChild]
  private unowned Ui.Preferences preferences_ctl;
  [GtkChild]
  private unowned Adw.Bin settings_errors;

#if GSW_ADWAITA_1_3_SUPPORTED
  private Adw.Banner settings_banner;
  private string settings_error_details = "";
#else
  private Label settings_error_label;
#endif

  construct {
    // https://gitlab.gnome.org/GNOME/gtk/-/issues/5500
    main_paned.shrink_start_child = false;
    main_paned.shrink_end_child = false;

#if GSW_ADWAITA_1_3_SUPPORTED
    settings_banner = new Adw.Banner ("") {
      button_label = _("Details"),
    };
    settings_banner.button_clicked.connect (on_settings_details_clicked);
    settings_errors.child = settings_banner;
#else
    settings_error_label = new Label (null) {
      visible = false,
      wrap = true,
      selectable = true,
      margin_top = 6,
      margin_bottom = 6,
      margin_start = 12,
      margin_end = 12,
    };
    settings_error_label.add_css_class ("error");
    settings_errors.child = settings_error_label;
#endif

    server_list_ctl.server_list = server_list;
    server_list.addition_failed.connect (on_server_addition_failed);
    server_list.removal_failed.connect (on_server_removal_failed);
    buddy_list.addition_failed.connect (on_buddy_addition_failed);
    buddy_list.removal_failed.connect (on_buddy_removal_failed);
  }

  class construct {
    typeof (Ui.ServerList).ensure ();
    typeof (Ui.ServerInfo).ensure ();
    typeof (Ui.ServerConsole).ensure ();
    typeof (Ui.ServerDetails).ensure ();
    typeof (Ui.ServerSettings).ensure ();
    typeof (Ui.BuddyList).ensure ();
    typeof (Ui.PlayerList).ensure ();
    typeof (Ui.Preferences).ensure ();
  }

  public MainWindow (Gtk.Application application, Gsw.ServerList server_list, Gsw.BuddyList buddy_list, GLib.Settings preferences) {
    Object (
      application : application,
      server_list : server_list,
      buddy_list : buddy_list
    );
    preferences_ctl.bind_settings (preferences);
  }

  public void show_settings_errors (string title, string details) {
#if GSW_ADWAITA_1_3_SUPPORTED
    settings_error_details = details;
    if (details != "")
      settings_banner.title = title;
    settings_banner.revealed = details != "";
#else
    settings_error_label.label = details;
    settings_error_label.visible = details != "";
#endif
  }

#if GSW_ADWAITA_1_3_SUPPORTED
  private void on_settings_details_clicked () {
    if (settings_error_details != "")
      show_error_dialog (this, settings_error_details);
  }
#endif

  [GtkCallback]
  private void on_stack_changed () {
    add_server_menu_button.visible = stack.visible_child_name == "server_list";
    add_buddy_menu_button.visible = stack.visible_child_name == "buddy_list";
  }

  [GtkCallback]
  private void on_add_server_clicked () {
    add_server_popover.popdown ();
    var address = add_server_address_entry.text;
    add_server_address_entry.text = "";

    if (address.length == 0) {
      return;
    }

    if (server_list.exists (address)) {
      var msg = _("\"%s\" is already on your server list.").printf (address);
      show_error_dialog (this, msg);
      return;
    }

    server_list.add (address);
  }

  private void on_server_addition_failed (string address, Error err) {
    add_server_address_entry.text = address;
    show_error_dialog (this, _("Could not add server “%s”.\n\n%s").printf (address, err.message));
  }

  private void on_server_removal_failed (Server server, Error err) {
    var msg = _("Monitoring stopped. The removal of “%s” could not be saved. The server may return after a restart. Choose Remove again to retry.\n\n%s");
    show_error_dialog (this, msg.printf (server.endpoint.address, err.message));
  }

  private void on_buddy_addition_failed (string name, Error err) {
    add_buddy_name_entry.text = name;
    show_error_dialog (this, _("Could not add buddy “%s”.\n\n%s").printf (name, err.message));
  }

  private void on_buddy_removal_failed (Buddy buddy, Error err) {
    var msg = _("Could not remove buddy “%s”. Choose Remove again to retry.\n\n%s");
    show_error_dialog (this, msg.printf (buddy.name, err.message));
  }

  [GtkCallback]
  private void remove_server (Server server) {
    var msg_heading = _("Remove server?");
    var msg_body = _("Are you sure you want to remove \"%s\" from the server list?").printf (server.endpoint.address);

    show_remove_dialog.begin (this, msg_heading, msg_body, (obj, res) => {
      if (show_remove_dialog.end (res) == ShowRemoveDialogResponse.REMOVE) {
        server_list.remove (server);
      }
    });
  }

  [GtkCallback]
  private void on_add_buddy_clicked () {
    add_buddy_popover.popdown ();
    var name = add_buddy_name_entry.text;
    add_buddy_name_entry.text = "";

    if (name.length == 0) {
      return;
    }

    if (buddy_list.exists (name)) {
      var msg = _("\"%s\" is already on your buddy list.").printf (name);
      show_error_dialog (this, msg);
      return;
    }

    buddy_list.add (name);
  }

  [GtkCallback]
  private void add_buddy (string buddy_name) {
    buddy_list.add (buddy_name);
  }

  [GtkCallback]
  private void remove_buddy (Buddy buddy) {
    var msg_heading = _("Remove buddy?");
    var msg_body = _("Are you sure you want to remove \"%s\" from the buddy list?").printf (buddy.name);

    show_remove_dialog.begin (this, msg_heading, msg_body, (obj, res) => {
      if (show_remove_dialog.end (res) == ShowRemoveDialogResponse.REMOVE) {
        buddy_list.remove (buddy);
      }
    });
  }
}

}
