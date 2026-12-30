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
  private CollectionSettingsBackend backend;
  private Gee.Map<Server, SettingsBindings> bindings = new Gee.HashMap<Server, SettingsBindings> ();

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

  public PersistentServerList (QuerierManager querier_manager, ProtocolRegistry protocol_registry,
      TransportRegistry transport_registry, GameDb game_db, GeoLocationResolver location_resolver,
      CollectionSettingsBackend backend) {
    Object (
      querier_manager : querier_manager,
      protocol_registry : protocol_registry,
      transport_registry : transport_registry,
      game_db : game_db,
      location_resolver : location_resolver
    );
    this.backend = backend;
  }

  protected override void prepare_server (Server server, string? saved_id) throws Error {
    // Older groups may spell the same endpoint differently (e.g. padded ports).
    var id = saved_id ?? server.endpoint.address;
    if (saved_id == null)
      backend.create_entry (id);

    var entry = new SettingsBindings (backend, @"$(Config.APPID).Server", id);
    entry.bind (server, "protocol-id", DEFAULT | GET_NO_CHANGES);
    foreach (var key in INFO_KEYS)
      entry.bind (server.sinfo, key, DEFAULT | GET_NO_CHANGES);
    foreach (var key in SERVER_OPTIONS)
      entry.bind (server, key);

    entry.bind_with_mapping (
      server,
      "console-command-history",
      DEFAULT | GET_NO_CHANGES,
      (value, variant, user_data) => {
        var list = new Gee.ArrayList<string>.wrap (variant.dup_strv ());
        value.set_object (list);
        return true;
      },
      (value, expected_type, user_data) => {
        var list = (Gee.ArrayList<string>) value.get_object ();
        return new Variant.strv (list.to_array ());
      }
    );
    bindings[server] = entry;
  }

  protected override void release_server (Server server) throws Error {
    var entry = bindings[server];
    entry.unbind_all ();
    backend.remove_entry (entry.id);
    bindings.unset (server);
  }

  public void reload () {
    foreach (var address in backend.list_entries ()) {
      if (restore (address) == null)
        log (Config.LOG_DOMAIN, LEVEL_WARNING, "ignoring invalid saved server address '%s'", address);
    }
  }
}

}
