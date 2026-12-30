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

static Regex address_re;

Regex create_address_re () ensures (result != null) {
  if (address_re == null) {
    try {
      address_re = new Regex ("^([a-z0-9.\\-]+):([0-9]{1,5})(?::([0-9]{1,5}))?\\z", RegexCompileFlags.CASELESS);
    } catch (Error err) {
      log (Config.LOG_DOMAIN, LEVEL_CRITICAL, "failed to create Regex: %s", err.message);
    }
  }

  return address_re;
}

public bool parse_address (string address, out string host, out uint16 gport, out uint16 qport) {
  host = address;
  gport = 0;
  qport = 0;

  MatchInfo match_info;
  var address_re = create_address_re ();

  if (!address_re.match (address, 0, out match_info))
    return false;

  var game_port = uint.parse (match_info.fetch (2), 10);
  var query = match_info.fetch (3);
  var query_port = query == null || query == "" ? game_port : uint.parse (query, 10);
  if (game_port == 0 || game_port > uint16.MAX || query_port == 0 || query_port > uint16.MAX)
    return false;

  host = match_info.fetch (1);
  gport = (uint16) game_port;
  qport = (uint16) query_port;
  return true;
}

}
