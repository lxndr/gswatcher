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

/** Owns the bindings for one list entry, including properties of child objects. */
class SettingsBindings : Object {
  public string id { get; private set; }

  private Settings settings;
  private Gee.MultiMap<Object, string> properties = new Gee.HashMultiMap<Object, string> ();

  public SettingsBindings (CollectionSettingsBackend backend, string schema_id, string id) {
    this.id = id;
    settings = backend.settings_for (schema_id, id);
  }

  public void bind (Object target, string key, SettingsBindFlags flags = DEFAULT) {
    settings.bind (key, target, key, flags);
    properties.set (target, key);
  }

  public void bind_with_mapping (Object target, string key, SettingsBindFlags flags,
      SettingsBindGetMappingShared getter, SettingsBindSetMappingShared setter) {
    settings.bind_with_mapping (key, target, key, flags, getter, setter, null, null);
    properties.set (target, key);
  }

  public void unbind_all () {
    foreach (var target in properties.get_keys ()) {
      foreach (var key in properties.get (target))
        Settings.unbind (target, key);
    }
    properties.clear ();
  }

  ~SettingsBindings () {
    unbind_all ();
  }
}

}
