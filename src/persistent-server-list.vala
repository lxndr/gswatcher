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

class PersistentServerList : ServerList {
  public string config_file { get; private construct set; }
  public string root_path { get; private construct set; default = "/io/github/lxndr/gswatcher/servers/"; }

  private SettingsBackend settings_backend;

  private const string[] SERVER_OPTIONS = {
    "console-port",
    "console-password",
    "notify-server-online",
    "notify-server-offline",
    "notify-player-slot-available",
    "favorite",
  };
  private const string[] INFO_KEYS = {
    "game-id",
    "server-name",
  };

  public PersistentServerList (QuerierManager querier_manager, ProtocolRegistry protocol_registry, TransportRegistry transport_registry, GameDb game_db, GeoLocationResolver location_resolver) {
    Object (
      querier_manager : querier_manager,
      protocol_registry : protocol_registry,
      transport_registry : transport_registry,
      game_db : game_db,
      location_resolver : location_resolver
    );
  }

  construct {
    config_file = Path.build_filename (Environment.get_user_config_dir (), "gswatcher", "servers.ini");
    settings_backend = SettingsBackend.keyfile_settings_backend_new (config_file, root_path, null);
  }

  protected override void prepare_server (Server server) {
    var path = root_path + server.endpoint.address + "/";
    var server_settings = new Settings.with_backend_and_path (@"$(Config.APPID).Server", settings_backend, path);
    server_settings.bind ("protocol-id", server, "protocol-id", DEFAULT | GET_NO_CHANGES);
    foreach (var key in INFO_KEYS)
      server_settings.bind (key, server.sinfo, key, DEFAULT | GET_NO_CHANGES);
    foreach (var key in SERVER_OPTIONS)
      server_settings.bind (key, server, key, DEFAULT);

    server_settings.bind_with_mapping (
      "console-command-history",
      server,
      "console-command-history",
      DEFAULT | GET_NO_CHANGES,
      (value, variant, user_data) => {
        var list = new Gee.ArrayList<string>.wrap (variant.get_strv ());
        value.set_object (list);
        return true;
      },
      (value, expected_type, user_data) => {
        var list = (Gee.ArrayList<string>) value.get_object ();
        return new Variant.strv (list.to_array ());
      },
      null,
      null
    );
  }

  protected override void release_server (Server server) throws Error {
    Settings.unbind (server, "protocol-id");
    Settings.unbind (server, "console-command-history");
    foreach (var key in INFO_KEYS)
      Settings.unbind (server.sinfo, key);
    foreach (var key in SERVER_OPTIONS)
      Settings.unbind (server, key);

    remove_name (server.endpoint.address);
  }

  public void reload () {
    try {
      var names = get_names ();

      foreach (var name in names) {
        if (add (name) == null)
          log (Config.LOG_DOMAIN, LEVEL_WARNING, "ignoring invalid server address '%s' in '%s'", name, config_file);
      }
    } catch (Error err) {
      log (Config.LOG_DOMAIN, LEVEL_WARNING, "failed to load server list from '%s': %s", config_file, err.message);
    }
  }

  private string[] get_names () throws Error {
    // TODO: is there a better way to get addresses instead of directly read key file?
    try {
      var kf = new KeyFile ();
      kf.load_from_file (config_file, KeyFileFlags.NONE);
      return kf.get_groups ();
    } catch (FileError err) {
      if (err.code == FileError.NOENT) {
        return {};
      }

      throw err;
    }
  }

  private void remove_name (string address) throws Error {
    // TODO: is there a better way to remove address besides directly editing ini file?
    var kf = new KeyFile ();

    try {
      kf.load_from_file (config_file, KeyFileFlags.NONE);
    } catch (FileError err) {
      if (err.code == FileError.NOENT)
        return;
      throw err;
    }

    if (kf.has_group (address)) {
      kf.remove_group (address);
      kf.save_to_file (config_file);
    }
  }
}

}
