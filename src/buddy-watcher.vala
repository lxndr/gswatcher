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

class BuddyWatcher : Object {
  public ServerList server_list { get; construct; }
  public BuddyList buddy_list { get; construct; }
  public uint update_interval { get; construct; default = 5000; }
  private uint update_timer;

  public signal void online (Buddy buddy, Server server);

  construct {
    buddy_list.added.connect (on_buddy_added);
    update_timer = Timeout.add (update_interval, on_timer_tick);
  }

  public BuddyWatcher (ServerList server_list, BuddyList buddy_list) {
    Object (server_list : server_list, buddy_list : buddy_list);
  }

  ~BuddyWatcher () {
    Source.remove (update_timer);
  }

  private void on_buddy_added (Buddy buddy) {
    foreach (var server in server_list) {
      foreach (var player in server.plist) {
        var player_name = get_player_name (player);

        if (player_name != null && player_name == buddy.name)
          on_maybe_new_online (buddy, server);
      }
    }
  }

  private bool on_timer_tick () {
    foreach (var server in server_list) {
      foreach (var player in server.plist) {
        var player_name = get_player_name (player);

        if (player_name == null)
          continue;

        foreach (var buddy in buddy_list) {
          if (buddy.name == player_name) {
            on_maybe_new_online (buddy, server);
          }
        }
      }
    }

    return Source.CONTINUE;
  }

  private void on_maybe_new_online (Buddy buddy, Server server) {
    var expires_at = buddy.lastseen == null
      ? new DateTime.now_local ()
      : buddy.lastseen.add (TimeSpan.MILLISECOND * update_interval * 2);

    buddy.lastaddr = server.endpoint.address;
    buddy.lastseen = new DateTime.now_local ();

    if (buddy.lastseen.compare (expires_at) >= 0)
      online (buddy, server);
  }

  private string? get_player_name (Player player) {
    if (player.has_key ("name"))
      return player["name"];

    if (player.has_key ("player"))
      return player["player"];

    if (player.has_key ("player_"))
      return player["player_"];

    return null;
  }
}

}
