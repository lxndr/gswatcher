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

namespace Gsw {

class Application : Adw.Application {
  private ProtocolRegistry protocol_registry = new ProtocolRegistry ();
  private TransportRegistry transport_registry = new TransportRegistry ();
  private UdpTransportManager udp_transport_manager = new UdpTransportManager ();
  private GameDb game_db = new GameDb ();
  private QuerierManager querier_manager;
  private MaxMindLocationResolver location_resolver;
  private PersistentServerList server_list;
  private ServerWatcher server_watcher;
  private BuddyList buddy_list;
  private BuddyWatcher buddy_watcher;
  private Settings preferences;
  private Gee.Map<SettingsFile, CollectionSettingsBackend> settings_backends = new Gee.HashMap<SettingsFile, CollectionSettingsBackend> ();
  private Ui.MainWindow main_window;
  private bool shutting_down;

  construct {
    add_main_option_entries ({
      { "version", 'v', OptionFlags.NONE, OptionArg.NONE, null, _("Display version number"), null },
      { null }
    });
  }

  public Application () {
    Object (application_id: Config.APPID);
  }

  public override int handle_local_options (VariantDict options) {
    var version = options.lookup_value ("version", VariantType.BOOLEAN);

    if (version != null && version.get_boolean ()) {
      print ("%s\n", Config.VERSION);
      return 0;
    }

    return -1;
  }

  public override void activate () {
    if (main_window == null) {
      main_window = new Ui.MainWindow (this, server_list, buddy_list, preferences);
      add_window (main_window);
      update_settings_errors ();

      main_window.close_request.connect (() => {
        if (preferences != null && preferences.get_boolean ("work-in-background")) {
          main_window.present ();
          return true;
        }

        return false;
      });

      main_window.present ();

      if (location_resolver.init_error != null) {
        var msg = _("Failed to initialize GeoIP: %s").printf (location_resolver.init_error.message);
        show_error_dialog (main_window, msg);
      }
    } else {
      main_window.present ();
    }
  }

  public override void startup () {
    base.startup ();

    // udp transport manager
    udp_transport_manager.error.connect ((err) => {
      log (Config.LOG_DOMAIN, LEVEL_WARNING, "%s", err.message);
    });

    // transports
    transport_registry.register (new TransportDesc ("udp", (host, port) => new UdpTransport (udp_transport_manager, host, port)));
    transport_registry.register (new TransportDesc ("tcp", (host, port) => new TcpTransport (host, port)));

    // games
    game_db.load.begin ();

    // queriers
    querier_manager = new QuerierManager (protocol_registry, transport_registry, game_db);

    // geoip
    location_resolver = new MaxMindLocationResolver ();

    // servers
    server_list = new PersistentServerList (querier_manager, protocol_registry, transport_registry,
      game_db, location_resolver, open_settings (SettingsFile.SERVERS));
    server_watcher = new ServerWatcher (server_list);
    server_watcher.online.connect (on_server_online);
    server_watcher.offline.connect (on_server_offline);
    server_watcher.player_slot_available.connect (on_player_slot_available);

    // protocols
    register_protocols.begin ((obj, res) => {
      register_protocols.end (res);

      game_db.ensure_loaded.begin ((obj2, res2) => {
        game_db.ensure_loaded.end (res2);
        if (shutting_down)
          return;

        var query_ids = new Gee.ArrayList<string> ();
        foreach (var desc in protocol_registry.list_by_feature (ProtocolFeature.QUERY))
          query_ids.add (desc.id);

        game_db.warn_missing_generics (query_ids);

        server_list.reload ();
        server_list.start_monitoring ();
      });
    });

    // buddies
    buddy_list = new PersistentBuddyList (open_settings (SettingsFile.BUDDIES));
    buddy_watcher = new BuddyWatcher (server_list, buddy_list);
    buddy_watcher.online.connect (on_buddy_online);

    // settings
    preferences = new Settings.with_backend (@"$(Config.APPID).Preferences", open_settings (SettingsFile.PREFERENCES));
    preferences.bind ("local-udp-port", udp_transport_manager, "local-port", DEFAULT);
    preferences.bind ("query-interval", querier_manager, "update-interval", DEFAULT);

    // app actions
    ActionEntry[] action_entries = {
      { "about", activate_about },
      { "pause", activate_pause, null, "false" }
    };

    add_action_entries (action_entries, this);
  }

  private CollectionSettingsBackend open_settings (SettingsFile file) {
    if (settings_backends.has_key (file))
      return settings_backends[file];

    var directory = Path.build_filename (Environment.get_user_config_dir (), "gswatcher");
    var backend = file.open_backend (directory);
    settings_backends[file] = backend;
    backend.notify["write-error"].connect (update_settings_errors);
    return backend;
  }

  private void update_settings_errors () {
    if (main_window == null || shutting_down)
      return;

    string[] messages = {};
    bool load_failed = false;
    bool save_failed = false;
    foreach (var entry in settings_backends.entries) {
      var backend = entry.value;
      if (backend.load_error != null) {
        load_failed = true;
        messages += _("Could not load %s. Fix the file and restart the application. %s").printf (entry.key.filename (), backend.load_error.message);
      } else if (backend.write_error != null) {
        save_failed = true;
        messages += _("Could not save changes to %s. %s").printf (entry.key.filename (), backend.write_error.message);
      }
    }

    string title = "";
    if (load_failed && save_failed)
      title = _("Some settings could not be loaded or saved");
    else if (load_failed)
      title = _("Some settings could not be loaded");
    else if (save_failed)
      title = _("Some settings could not be saved");

    main_window.show_settings_errors (title, string.joinv ("\n", messages));
  }

  public override void shutdown () {
    shutting_down = true;
    server_list.stop_monitoring ();
    base.shutdown ();
  }

  private void activate_about (SimpleAction action, Variant? parameter) {
    Ui.show_about (main_window, transport_registry.list (), protocol_registry.list ());
  }

  private void activate_pause (SimpleAction action, Variant? parameter) {
    var paused = !action.get_state ().get_boolean ();
    action.set_state (new Variant.boolean (paused));
    querier_manager.paused = paused;
  }

  private void on_buddy_online (Buddy buddy, Server server) {
    if (!(preferences.get_boolean ("enable-notifications") && buddy.notifications))
      return;

    var title = _("Player %s has connected").printf (buddy.name);

    var text = _("Address: %s\nServer: %s\nPlayers: %d / %d").printf (
      server.endpoint.address,
      server.sinfo.server_name_clean,
      server.sinfo.num_players,
      server.sinfo.max_players
    );

    var n = new Notification (title);
    n.set_body (text);
    send_notification (null, n);
  }

  private void on_server_online (Server server) {
      if (!(preferences.get_boolean ("enable-notifications") && server.notify_server_online))
        return;

      var title = _("Server %s is online").printf (server.sinfo.server_name_clean);
      var text = _("Address: %s").printf (
        server.endpoint.address
      );

      var n = new Notification (title);
      n.set_body (text);
      send_notification (null, n);
  }

  private void on_server_offline (Server server) {
      if (!(preferences.get_boolean ("enable-notifications") && server.notify_server_offline))
        return;

      var title = _("Server %s is offline").printf (server.sinfo.server_name_clean);
      var text = _("Address: %s").printf (server.endpoint.address);

      var n = new Notification (title);
      n.set_body (text);
      send_notification (null, n);
  }

  private void on_player_slot_available (Server server) {
      if (!(preferences.get_boolean ("enable-notifications") && server.notify_player_slot_available))
        return;

      var title = _("A player slot is now available on %s").printf (server.sinfo.server_name_clean);
      var text = _("Address: %s\nPlayers: %d / %d").printf (
        server.endpoint.address,
        server.sinfo.num_players,
        server.sinfo.max_players
      );

      var n = new Notification (title);
      n.set_body (text);
      send_notification (null, n);
  }

  private async void register_protocols () {
    var files = yield get_app_data_files ("protocols", "GSW_PROTOCOLS_DIR");

    foreach (var file in files) {
      var script = file.get_path ();

      if (!script.has_suffix (".lua"))
        continue;

      try {
        var protocol = new DummyLuaProtocol (script);

        var script_value = Value (typeof (string));
        script_value.set_string (script);

        var class_type = typeof (QueryLuaProtocol);

        if (protocol.info.feature == CONSOLE)
          class_type = typeof (ConsoleLuaProtocol);

        protocol_registry.register (new ProtocolDesc () {
          id = protocol.info.id,
          name = protocol.info.name,
          feature = protocol.info.feature,
          transport = protocol.info.transport,
          class_type = class_type,
          class_params = { "script-path" },
          class_values = { script_value },
        });
      } catch (Error err) {
        if (!(err is LuaProtocolError && err.code == LuaProtocolError.INVALID_PROTOCOL_INFO))
          log (Config.LOG_DOMAIN, LEVEL_WARNING, "failed to load protocol script '%s': %s", script, err.message);
      }
    }
  }
}

}
