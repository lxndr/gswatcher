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

enum SettingsFile {
  SERVERS,
  BUDDIES,
  PREFERENCES;

  private unowned string stem () {
    switch (this) {
      case SERVERS:
        return "servers";
      case BUDDIES:
        return "buddies";
      case PREFERENCES:
        return "preferences";
      default:
        assert_not_reached ();
    }
  }

  public string filename () {
    return stem () + ".ini";
  }

  public CollectionSettingsBackend open_backend (string directory) {
    const string ROOT = "/io/github/lxndr/gswatcher/";
    var path = Path.build_filename (directory, filename ());
    if (this == PREFERENCES)
      return new IniSettingsBackend (path, ROOT, stem ());

    return new IniSettingsBackend (path, ROOT + stem () + "/");
  }
}

}
