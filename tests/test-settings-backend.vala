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

using Gsw;

private const string ROOT = "/io/github/lxndr/gswatcher/";
private const string SERVERS = ROOT + "servers/";
private const string SERVER = "io.github.lxndr.gswatcher.Server";
private const string PREFERENCES = "io.github.lxndr.gswatcher.Preferences";
private const string ADDRESS = "test.example:27015";

private delegate void BackendTest (string path) throws Error;

private void test_backend (string name, owned BackendTest run) {
  Test.add_data_func ("/settings/" + name, () => {
    var dir = Environment.get_user_config_dir ();
    assert_cmpint (DirUtils.create_with_parents (dir, 0700), EQ, 0);
    try {
      run (Path.build_filename (dir, "test.ini"));
    } catch (Error err) {
      assert_no_error (err);
    }
  });
}

private string read_file (string path) throws FileError {
  string contents;
  FileUtils.get_contents (path, out contents);
  return contents;
}

public static int main (string[] args) {
  Test.init (ref args, "isolate_dirs");

  test_backend ("membership", (path) => {
    var backend = new IniSettingsBackend (path, SERVERS);
    assert_no_error (backend.load_error);
    assert_false (FileUtils.test (path, EXISTS));
    var settings = backend.settings_for (SERVER, ADDRESS);
    assert_false (settings.is_writable ("favorite"));
    backend.create_entry (ADDRESS);
    backend.create_entry (ADDRESS);
    assert_true (settings.is_writable ("favorite"));
    assert_null (settings.get_user_value ("favorite"));
    assert_true (read_file (path).contains ("[test.example:27015]"));
    var restored = new IniSettingsBackend (path, SERVERS);
    assert_cmpint (restored.list_entries ().length, EQ, 1);
    assert_cmpstr (restored.list_entries ()[0], EQ, ADDRESS);

    assert_true (settings.set_boolean ("favorite", true));
    backend.remove_entry (ADDRESS);
    assert_false (settings.get_boolean ("favorite"));
    assert_false (settings.is_writable ("favorite"));
    assert_false (settings.set_boolean ("favorite", true));
    assert_cmpint (new IniSettingsBackend (path, SERVERS).list_entries ().length, EQ, 0);
  });

  test_backend ("glib_keyfile_compatibility", (path) => {
    // Generate a file with the same backend as earlier application versions.
    {
      var legacy = SettingsBackend.keyfile_settings_backend_new (path, SERVERS, null);
      var settings = new Settings.with_backend_and_path (SERVER, legacy, SERVERS + ADDRESS + "/");
      assert_true (settings.set_string ("server-name", "Player's server"));
      assert_true (settings.set_value ("console-port", new Variant.uint16 (2345)));
      assert_true (settings.set_strv ("console-command-history", { "status", "players" }));
    }

    var before = read_file (path);
    var backend = new IniSettingsBackend (path, SERVERS);
    var restored = backend.settings_for (SERVER, ADDRESS);
    assert_cmpstr (restored.get_string ("server-name"), EQ, "Player's server");
    assert_cmpuint (restored.get_value ("console-port").get_uint16 (), EQ, 2345);
    assert_cmpstr (restored.get_strv ("console-command-history")[1], EQ, "players");
    assert_cmpstr (read_file (path), EQ, before);
  });

  test_backend ("legacy_and_batch", (path) => {
    string initial = "# keep\n[test.example:27015]\nfavorite=true\nserver-name='Old'\nconsole-port=2345\nfuture-key=keep\n";
    FileUtils.set_contents (path, initial);
    var backend = new IniSettingsBackend (path, SERVERS);
    var reader = backend.settings_for (SERVER, ADDRESS);
    var writer = backend.settings_for (SERVER, ADDRESS);
    assert_true (reader.get_boolean ("favorite"));
    assert_false (reader.get_default_value ("favorite").get_boolean ());
    assert_cmpuint (reader.get_value ("console-port").get_uint16 (), EQ, 2345);
    assert_cmpstr (read_file (path), EQ, initial);

    uint changes = 0;
    reader.changed["server-name"].connect (() => changes++);
    writer.delay ();
    writer.reset ("favorite");
    writer.set_string ("server-name", "New 'name'\n2");
    writer.set_strv ("console-command-history", { "one", "two" });
    assert_cmpstr (read_file (path), EQ, initial);
    assert_cmpstr (reader.get_string ("server-name"), EQ, "Old");
    writer.apply ();
    assert_cmpuint (changes, EQ, 1);
    assert_null (reader.get_user_value ("favorite"));
    assert_cmpstr (reader.get_string ("server-name"), EQ, "New 'name'\n2");
    assert_true (read_file (path).contains ("# keep"));
    assert_true (read_file (path).contains ("future-key=keep"));

    var restored = new IniSettingsBackend (path, SERVERS).settings_for (SERVER, ADDRESS);
    assert_cmpstr (restored.get_strv ("console-command-history")[1], EQ, "two");
    assert_cmpstr (restored.get_string ("server-name"), EQ, "New 'name'\n2");
    restored.reset ("server-name");
    assert_cmpstr (restored.get_string ("server-name"), EQ, "");
  });

  test_backend ("external_edit", (path) => {
    string initial = "[test.example:27015]\nserver-name='Old'\n";
    string edited = "[test.example:27015]\nserver-name='New'\n";
    FileUtils.set_contents (path, initial);
    var backend = new IniSettingsBackend (path, SERVERS);
    var settings = backend.settings_for (SERVER, ADDRESS);
    FileUtils.set_contents (path, edited);
    assert_false (settings.set_boolean ("favorite", true));
    assert_true (backend.write_error is IOError.WRONG_ETAG);
    assert_false (settings.get_boolean ("favorite"));
    assert_cmpstr (settings.get_string ("server-name"), EQ, "Old");
    var batch = backend.settings_for (SERVER, ADDRESS);
    batch.delay ();
    batch.reset ("server-name");
    batch.set_boolean ("favorite", true);
    batch.apply ();
    assert_true (backend.write_error is IOError.WRONG_ETAG);
    assert_false (settings.get_boolean ("favorite"));
    assert_cmpstr (settings.get_string ("server-name"), EQ, "Old");
    assert_cmpstr (read_file (path), EQ, edited);

    FileUtils.set_contents (path, initial);
    assert_true (settings.set_boolean ("favorite", true));
    assert_no_error (backend.write_error);
    assert_true (new IniSettingsBackend (path, SERVERS).settings_for (SERVER, ADDRESS).get_boolean ("favorite"));
  });

  test_backend ("file_removed_outside_application", (path) => {
    var backend = new IniSettingsBackend (path, SERVERS);
    backend.create_entry (ADDRESS);
    var settings = backend.settings_for (SERVER, ADDRESS);
    assert_true (settings.set_boolean ("favorite", true));
    var original = read_file (path);
    File.new_for_path (path).move (File.new_for_path (path + ".away"), NONE);
    settings.reset ("favorite");
    assert_true (backend.write_error is IOError.WRONG_ETAG);
    assert_true (settings.get_boolean ("favorite"));
    assert_false (FileUtils.test (path, EXISTS));
    FileUtils.set_contents (path, original);
    settings.reset ("favorite");
    assert_no_error (backend.write_error);
    assert_false (settings.get_boolean ("favorite"));
    assert_cmpint (new IniSettingsBackend (path, SERVERS).list_entries ().length, EQ, 1);
  });

  test_backend ("directory_error_and_retry", (path) => {
    var file = Path.build_filename (path, "servers.ini");
    var backend = new IniSettingsBackend (file, SERVERS);
    FileUtils.set_contents (path, "blocking parent");
    try {
      backend.create_entry (ADDRESS);
      assert_not_reached ();
    } catch (Error err) {
      assert_cmpint (backend.list_entries ().length, EQ, 0);
      assert_cmpstr (read_file (path), EQ, "blocking parent");
    }
    File.new_for_path (path).move (File.new_for_path (path + ".away"), NONE);
    backend.create_entry (ADDRESS);
    assert_cmpint (new IniSettingsBackend (file, SERVERS).list_entries ().length, EQ, 1);
  });

  test_backend ("invalid_file", (path) => {
    FileUtils.set_contents (path, "[unterminated\n");
    var backend = new IniSettingsBackend (path, SERVERS);
    assert_true (backend.load_error is KeyFileError);
    try {
      backend.create_entry (ADDRESS);
      assert_not_reached ();
    } catch (KeyFileError err) {}
    assert_cmpstr (read_file (path), EQ, "[unterminated\n");
  });

  test_backend ("embedded_nul", (path) => {
    uint8[] contents = { '[', 'A', ']', '\n', 0, '[', 'B', ']', '\n' };
    FileUtils.set_data (path, contents);
    var backend = new IniSettingsBackend (path, SERVERS);
    assert_true (backend.load_error is IOError.INVALID_DATA);
    assert_cmpint (backend.list_entries ().length, EQ, 0);
  });

  test_backend ("preferences", (path) => {
    var directory = Path.get_dirname (path);
    var backend = SettingsFile.PREFERENCES.open_backend (directory);
    assert_cmpstr (backend.root_path, EQ, ROOT);
    var settings = new Settings.with_backend (PREFERENCES, backend);
    assert_cmpuint (settings.get_uint ("query-interval"), EQ, 2000);
    assert_true (settings.set_uint ("query-interval", 3500));
    assert_true (settings.set_value ("local-udp-port", new Variant.uint16 (2345)));
    var saved = Path.build_filename (directory, "preferences.ini");
    assert_true (read_file (saved).contains ("[preferences]"));
    var restored = new Settings.with_backend (PREFERENCES, SettingsFile.PREFERENCES.open_backend (directory));
    assert_cmpuint (restored.get_uint ("query-interval"), EQ, 3500);
    assert_cmpuint (restored.get_value ("local-udp-port").get_uint16 (), EQ, 2345);
  });

  return Test.run ();
}
