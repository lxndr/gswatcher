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

[CCode (has_type_id = false)]
private enum ServerOnlineStatus {
  UNKNOWN,
  ONLINE,
  OFFLINE,
}

private struct ServerWatcherRecord {
  ulong online_change_handler_id;
  ulong num_players_handler_id;
  ulong max_players_handler_id;
  ServerOnlineStatus prev_online;
  bool prev_has_slots;
}

public class ServerWatcher : Object {
  public ServerList server_list { get; construct; }
  private Gee.Map<Server, ServerWatcherRecord?> server_records;

  public signal void online (Server server);
  public signal void offline (Server server);
  public signal void player_slot_available (Server server);

  construct {
    server_records = new Gee.HashMap<Server, ServerWatcherRecord?> ();

    server_list.added.connect (on_server_added);
    server_list.removed.connect (on_server_removed);
  }

  public ServerWatcher (ServerList server_list) {
    Object (server_list : server_list);
  }

  ~ServerWatcher () {
    clear_server_records ();
  }

  private void on_server_added (Server server) {
    if (server_list.contains (server))
      server_records.set (server, connect_server_signals (this, server));
  }

  // The watcher owns the records and disconnects them on removal or destruction.
  // The signal closures must not keep either object alive.
  private static ServerWatcherRecord connect_server_signals (ServerWatcher watcher, Server server) {
    unowned var owner = watcher;
    unowned var target = server;
    return ServerWatcherRecord () {
      online_change_handler_id = server.notify["online"].connect (() => owner.on_online_change (target)),
      num_players_handler_id = server.sinfo.notify["num-players"].connect (() => owner.on_player_count_change (target)),
      max_players_handler_id = server.sinfo.notify["max-players"].connect (() => owner.on_player_count_change (target)),
      prev_has_slots = false,
      prev_online = UNKNOWN,
    };
  }

  private void on_server_removed (Server server) {
    ServerWatcherRecord? record;
    if (server_records.unset (server, out record))
      disconnect_all_server_signals (server, record);
  }

  private void on_online_change (Server server) {
    var record = server_records.get (server);
    var previous = record.prev_online;
    record.prev_online = server.online ? ServerOnlineStatus.ONLINE : ServerOnlineStatus.OFFLINE;
    server_records.set (server, record);

    // Store state before notifying observers: a handler can remove the server.
    if (server.online && previous == OFFLINE)
      online (server);
    else if (!server.online && previous == ONLINE)
      offline (server);
  }

  private void on_player_count_change (Server server) {
    var record = server_records.get (server);
    var had_slots = record.prev_has_slots;
    record.prev_has_slots = server.sinfo.num_players < server.sinfo.max_players;
    server_records.set (server, record);

    if (!had_slots && record.prev_has_slots)
      player_slot_available (server);
  }

  private void clear_server_records () {
    foreach (var entry in server_records.entries) {
      var server = entry.key;
      var record = entry.value;
      disconnect_all_server_signals (server, record);
    }
  }

  private void disconnect_all_server_signals (Server server, ServerWatcherRecord record) {
    server.disconnect (record.online_change_handler_id);
    server.sinfo.disconnect (record.num_players_handler_id);
    server.sinfo.disconnect (record.max_players_handler_id);
  }
}

}
