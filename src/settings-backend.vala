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

/** Settings for a collection of named entries, or a single fixed settings path. */
abstract class CollectionSettingsBackend : SettingsBackend {
  public string root_path { get; construct; }
  public Error? load_error { get; protected set; }

  // GSettings' write and reset callbacks cannot propagate a GLib.Error.
  public Error? write_error { get; protected set; }

  public abstract string[] list_entries ();
  public abstract void create_entry (string id) throws Error;
  public abstract void remove_entry (string id) throws Error;

  protected string entry_path (string id) {
    return root_path + Uri.escape_string (id, ":", false) + "/";
  }

  public Settings settings_for (string schema_id, string id) {
    return new Settings.with_backend_and_path (schema_id, this, entry_path (id));
  }
}

class IniSettingsBackend : CollectionSettingsBackend {
  private const string ID_KEY = "gsw-entry-id";
  private File file;
  private bool fixed;

  // All readers see the last successful commit. Mutate a private copy and
  // publish it only after the file has been replaced successfully.
  private KeyFile ini = new KeyFile ();
  private Bytes? snapshot;
  // Only paths registered here are writable. Keep the original file order
  // separately so opening a list never reorders the user's entries.
  private Gee.Map<string, string> groups_by_path = new Gee.HashMap<string, string> ();
  private Gee.List<string> entries = new Gee.ArrayList<string> ();

  public IniSettingsBackend (string filename, string root_path, string? fixed_entry = null) {
    Object (root_path : root_path);
    file = File.new_for_path (filename);
    fixed = fixed_entry != null;
    try {
      snapshot = read_file ();
      if (snapshot != null && snapshot.get_size () > 0 &&
          !((string) snapshot.get_data ()).validate_len (snapshot.get_size ()))
        throw new IOError.INVALID_DATA (_("Invalid text in %s."), filename);
      ini = copy_snapshot ();
      if (fixed_entry != null) {
        // The preferences path exists even before the first setting is saved.
        groups_by_path[entry_path (fixed_entry)] = fixed_entry;
        entries.add (fixed_entry);
        return;
      }

      foreach (var group in ini.get_groups ()) {
        // Old groups, including literal percent escapes, are always plain names.
        var id = group.has_prefix ("@") && ini.has_key (group, ID_KEY)
          ? ini.get_string (group, ID_KEY) : group;
        var path = entry_path (id);
        if (id == "" || groups_by_path.has_key (path))
          throw new IOError.INVALID_DATA (_("Invalid or duplicate entry in %s."), filename);
        groups_by_path[path] = group;
        entries.add (id);
      }
    } catch (Error err) {
      // Never replace an unreadable file with an empty collection.
      load_error = err;
      groups_by_path.clear ();
      entries.clear ();
    }
  }

  private Bytes? read_file (out string? etag = null) throws Error {
    try {
      return file.load_bytes (null, out etag);
    } catch (IOError.NOT_FOUND err) {
      etag = null;
      return null;
    }
  }

  private KeyFile copy_snapshot () throws Error {
    if (load_error != null)
      throw load_error.copy ();

    var copy = new KeyFile ();
    if (snapshot != null && snapshot.get_size () > 0)
      copy.load_from_bytes (snapshot, KEEP_COMMENTS | KEEP_TRANSLATIONS);
    return copy;
  }

  private void commit (KeyFile updated) throws Error {
    var data = updated.to_data ();
    string? etag;
    var current = read_file (out etag);
    if ((current == null) != (snapshot == null) || (current != null && current.compare (snapshot) != 0))
      throw new IOError.WRONG_ETAG (_("%s changed outside the application. Restore the original file and retry, or restart to use the edited file."), file.get_basename ());

    if (current == null) {
      if (DirUtils.create_with_parents (file.get_parent ().get_path (), 0700) != 0)
        throw new IOError.FAILED (_("Cannot create the settings directory for %s."), file.get_basename ());
      FileUtils.set_contents_full (file.get_path (), data, -1, CONSISTENT, 0600);
    } else {
      string? new_etag;
      file.replace_contents (data.data, etag, false, PRIVATE | REPLACE_DESTINATION, out new_etag);
    }

    snapshot = new Bytes (data.data);
    ini = updated;
  }

  public override string[] list_entries () {
    lock (ini) {
      return entries.to_array ();
    }
  }

  private static bool needs_encoding (string id) {
    if (id.strip () != id)
      return true;
    for (int i = 0; i < id.length; i++) {
      var c = id[i];
      if (c == '[' || c == ']' || c == '/' || (uint8) c < 32 || c == 127)
        return true;
    }
    return false;
  }

  public override void create_entry (string id) throws Error {
    if (id == "" || !id.validate ())
      throw new IOError.INVALID_ARGUMENT (_("A settings entry needs a valid name."));

    var path = entry_path (id);
    lock (ini) {
      if (groups_by_path.has_key (path))
        return;
      if (fixed)
        throw new IOError.NOT_SUPPORTED (_("The settings path is fixed."));

      var updated = copy_snapshot ();
      var group = id;
      if (needs_encoding (id) || updated.has_group (id)) {
        group = "@" + Uri.escape_string (id, null, false);
        while (updated.has_group (group))
          group = "@" + group;
        updated.set_string (group, ID_KEY, id);
      } else {
        // KeyFile has no add_group(). Removing the last key keeps the group.
        updated.set_boolean (group, ID_KEY, true);
        updated.remove_key (group, ID_KEY);
      }
      commit (updated);
      groups_by_path[path] = group;
      entries.add (id);
    }

    write_error = null;
    path_writable_changed (path);
  }

  public override void remove_entry (string id) throws Error {
    var path = entry_path (id);
    lock (ini) {
      if (load_error != null)
        throw load_error.copy ();
      if (fixed)
        throw new IOError.NOT_SUPPORTED (_("The settings path is fixed."));
      var group = groups_by_path[path];
      if (group == null)
        return;

      var updated = copy_snapshot ();
      updated.remove_group (group);
      commit (updated);
      groups_by_path.unset (path);
      entries.remove (id);
    }

    write_error = null;
    path_changed (path, null);
    path_writable_changed (path);
  }

  // Only an explicit addition may create a collection member. A stale
  // GSettings instance cannot recreate a deleted group by writing a key.
  private string? lookup_group (string key, out string name) {
    name = "";
    int end = key.last_index_of_char ('/');
    if (end < 0 || end == key.length - 1)
      return null;

    name = key.substring (end + 1);
    if (name == ID_KEY)
      return null;
    return groups_by_path[key.substring (0, end + 1)];
  }

  public override bool get_writable (string key) {
    lock (ini) {
      string name;
      return lookup_group (key, out name) != null;
    }
  }

  public override Variant read (string key, VariantType expected_type, bool default_value) {
    // The Vala declaration omits the nullable return of the GIO virtual method.
    Variant? result = null;
    lock (ini) {
      string name;
      var group = lookup_group (key, out name);
      if (!default_value && group != null && ini.has_group (group)) {
        try {
          if (ini.has_key (group, name))
            result = Variant.parse (expected_type, ini.get_value (group, name));
        } catch (Error err) {
          log (Config.LOG_DOMAIN, LEVEL_DEBUG, "ignoring invalid setting '%s'", key);
        }
      }
    }
    return result;
  }

  public override Variant read_user_value (string key, VariantType expected_type) {
    return read (key, expected_type, false);
  }

  private bool apply_key (KeyFile updated, string key, Variant? value) throws Error {
    string name;
    var group = lookup_group (key, out name);
    if (group == null)
      throw new IOError.NOT_FOUND (_("The settings entry no longer exists."));

    bool exists = updated.has_group (group) && updated.has_key (group, name);
    if (value == null) {
      if (!exists)
        return false;
      updated.remove_key (group, name);
    } else {
      var text = value.print (false);
      if (exists && updated.get_value (group, name) == text)
        return false;
      updated.set_value (group, name, text);
    }
    return true;
  }

  private bool update_key (string key, Variant? value, void* origin_tag) {
    try {
      lock (ini) {
        var updated = copy_snapshot ();
        if (!apply_key (updated, key, value))
          return true;
        commit (updated);
      }
      write_error = null;
      changed (key, origin_tag);
      return true;
    } catch (Error err) {
      write_error = err;
      // GSettings.bind ignores notifications during the setter. Refresh the
      // control afterwards so it shows the last committed value on failure.
      Idle.add (() => {
        changed (key, null);
        return Source.REMOVE;
      });
      return false;
    }
  }

  public override bool write (string key, Variant value, void* origin_tag) {
    return update_key (key, value, origin_tag);
  }

  public override void reset (string key, void* origin_tag) {
    update_key (key, null, origin_tag);
  }

  public override bool write_tree (Tree<string, Variant> tree, void* origin_tag) {
    try {
      lock (ini) {
        var updated = copy_snapshot ();
        bool dirty = false;
        for (unowned var node = tree.node_first (); node != null; node = node.next ()) {
          if (apply_key (updated, node.key (), node.value ()))
            dirty = true;
        }
        if (!dirty)
          return true;
        commit (updated);
      }
      write_error = null;
      changed_tree (tree, origin_tag);
      return true;
    } catch (Error err) {
      write_error = err;
      return false;
    }
  }
}

}
