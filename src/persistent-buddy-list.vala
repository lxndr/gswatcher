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

class PersistentBuddyList : BuddyList {
  private CollectionSettingsBackend backend;
  private Gee.Map<Buddy, SettingsBindings> bindings = new Gee.HashMap<Buddy, SettingsBindings> ();

  public PersistentBuddyList (CollectionSettingsBackend backend) {
    this.backend = backend;
    reload ();
  }

  protected override void prepare_buddy (Buddy buddy, bool restoring) throws Error {
    if (!restoring)
      backend.create_entry (buddy.name);

    var entry = new SettingsBindings (backend, @"$(Config.APPID).Buddy", buddy.name);
    bind_buddy (buddy, entry);
    bindings[buddy] = entry;
  }

  private void bind_buddy (Buddy buddy, SettingsBindings entry) {
    entry.bind (buddy, "notifications");
    // Live presence comes from the watcher after the initial restore.
    entry.bind_with_mapping (buddy, "lastaddr", DEFAULT | GET_NO_CHANGES,
      settings_nullable_string_getter, settings_nullable_string_setter);
    entry.bind_with_mapping (buddy, "lastseen", DEFAULT | GET_NO_CHANGES,
      settings_nullable_datetime_getter, settings_nullable_datetime_setter);
  }

  protected override void release_buddy (Buddy buddy) throws Error {
    var entry = bindings[buddy];
    entry.unbind_all ();
    try {
      backend.remove_entry (entry.id);
    } catch (Error err) {
      // The buddy remains on the list and may still receive presence updates.
      bind_buddy (buddy, entry);
      throw err;
    }
    bindings.unset (buddy);
  }

  public void reload () {
    foreach (var name in backend.list_entries ())
      restore (name);
  }
}

}
