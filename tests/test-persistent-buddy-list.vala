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

private string settings_path () {
  return Path.build_filename (Environment.get_user_config_dir (), "buddies.ini");
}

private CollectionSettingsBackend open_backend () {
  var backend = SettingsFile.BUDDIES.open_backend (Environment.get_user_config_dir ());
  assert_cmpstr (backend.root_path, EQ, "/io/github/lxndr/gswatcher/buddies/");
  assert_no_error (backend.load_error);
  return backend;
}

private string read_settings () {
  string contents;
  try {
    FileUtils.get_contents (settings_path (), out contents);
    return contents;
  } catch (FileError err) {
    assert_no_error (err);
    assert_not_reached ();
  }
}

private void write_settings (string contents) {
  assert_cmpint (DirUtils.create_with_parents (Environment.get_user_config_dir (), 0700), EQ, 0);
  try {
    FileUtils.set_contents (settings_path (), contents);
  } catch (FileError err) {
    assert_no_error (err);
  }
}

public static int main (string[] args) {
  Test.init (ref args, "isolate_dirs");

  Test.add_func ("/buddies/legacy_and_reload", () => {
    string initial = "[Player]\nnotifications=false\nlastaddr='test.example:27015'\nlastseen='2025-01-02T12:34:56Z'\n";
    write_settings (initial);
    var list = new PersistentBuddyList (open_backend ());
    var buddy = list[0];
    assert_false (buddy.notifications);
    assert_cmpstr (buddy.lastaddr, EQ, "test.example:27015");
    assert_cmpint (buddy.lastseen.get_year (), EQ, 2025);
    list.reload ();
    list.reload ();
    assert_true (list.add ("Player") == buddy);
    assert_cmpuint (list.get_n_items (), EQ, 1);
    assert_cmpstr (read_settings (), EQ, initial);

    buddy.lastaddr = null;
    buddy.lastseen = null;
    var restored = new PersistentBuddyList (open_backend ());
    assert_null (restored[0].lastaddr);
    assert_null (restored[0].lastseen);
  });

  Test.add_func ("/buddies/restore_before_publish", () => {
    var backend = open_backend ();
    var list = new PersistentBuddyList (backend);
    try {
      backend.create_entry ("Player");
    } catch (Error err) {
      assert_no_error (err);
    }
    var settings = backend.settings_for (@"$(Config.APPID).Buddy", "Player");
    assert_true (settings.set_boolean ("notifications", false));
    uint published = 0;
    list.items_changed.connect ((sender, pos, removed, added) => {
      var buddy = (Buddy) sender.get_item (pos);
      assert_false (buddy.notifications);
      published++;
    });
    list.reload ();
    list.reload ();
    assert_cmpuint (published, EQ, 1);
  });

  Test.add_func ("/buddies/names", () => {
    // An old plain group may already occupy the encoded spelling of a new name.
    write_settings ("[@%5BABC%5DGuest]\nnotifications=false\n");
    var list = new PersistentBuddyList (open_backend ());
    string[] names = {
      "@%5BABC%5DGuest", "[ABC]Guest", "Player", "猫", "team/one", "team%2Fone",
      " \tspace ", "line\nbreak", "a\\b", "100%", "player//two", "@team%2Fone",
    };
    for (int i = 0; i < names.length; i++) {
      var buddy = list.add (names[i]);
      assert_nonnull (buddy);
      buddy.lastaddr = @"address-$(i)";
    }
    assert_true (read_settings ().contains ("[Player]"));
    assert_true (read_settings ().contains ("[猫]"));
    var restored = new PersistentBuddyList (open_backend ());
    assert_cmpuint (restored.get_n_items (), EQ, names.length);
    assert_false (restored[0].notifications);
    assert_true (restored[1].notifications);
    for (int i = 0; i < names.length; i++) {
      assert_cmpstr (restored[i].name, EQ, names[i]);
      assert_cmpstr (restored[i].lastaddr, EQ, @"address-$(i)");
    }
    restored.remove (restored[1]);
    var final_list = new PersistentBuddyList (open_backend ());
    assert_true (final_list.exists ("@%5BABC%5DGuest"));
    assert_false (final_list.exists ("[ABC]Guest"));
  });

  Test.add_func ("/buddies/remove_then_edit", () => {
    var list = new PersistentBuddyList (open_backend ());
    var a = list.add ("A");
    var b = list.add ("B");
    list.remove (a);
    b.notifications = false;
    b.lastaddr = "host:1234";
    b.lastseen = new DateTime.now_utc ();
    a.lastaddr = "old";
    assert_false (read_settings ().contains ("[A]"));
    var restored = new PersistentBuddyList (open_backend ());
    assert_cmpuint (restored.get_n_items (), EQ, 1);
    assert_cmpstr (restored[0].name, EQ, "B");
    assert_false (restored[0].notifications);
    assert_cmpstr (restored[0].lastaddr, EQ, b.lastaddr);
    assert_true (restored[0].lastseen.equal (b.lastseen));

    var replacement = list.add ("A");
    list.remove (a);
    a.notifications = false;
    assert_true (list.find_by_name ("A") == replacement);
    var after = new PersistentBuddyList (open_backend ());
    assert_true (after.find_by_name ("A").notifications);
    assert_null (after.find_by_name ("A").lastaddr);
  });

  Test.add_func ("/buddies/failed_binding_write", () => {
    var backend = open_backend ();
    var list = new PersistentBuddyList (backend);
    var buddy = list.add ("Player");
    var original = read_settings ();
    write_settings ("[External]\n");
    buddy.notifications = false;
    buddy.lastaddr = "host:1234";
    while (MainContext.default ().iteration (false)) {}
    assert_true (backend.write_error is IOError.WRONG_ETAG);
    assert_true (buddy.notifications);
    assert_cmpstr (buddy.lastaddr, EQ, "host:1234");
    assert_cmpstr (read_settings (), EQ, "[External]\n");

    write_settings (original);
    buddy.notifications = false;
    assert_no_error (backend.write_error);
    assert_false (new PersistentBuddyList (open_backend ())[0].notifications);
  });

  Test.add_func ("/buddies/failed_add_and_remove", () => {
    var list = new PersistentBuddyList (open_backend ());
    var buddy = list.add ("A");
    var original = read_settings ();
    uint failures = 0;
    list.addition_failed.connect ((name, err) => {
      assert_true (err is IOError.WRONG_ETAG);
      failures++;
    });
    list.removal_failed.connect ((item, err) => {
      assert_true (err is IOError.WRONG_ETAG);
      failures++;
    });
    write_settings ("[External]\n");
    assert_null (list.add ("B"));
    list.remove (buddy);
    assert_cmpuint (failures, EQ, 2);
    assert_cmpuint (list.get_n_items (), EQ, 1);
    assert_true (list[0] == buddy);
    assert_cmpstr (read_settings (), EQ, "[External]\n");

    write_settings (original);
    buddy.notifications = false;
    assert_true (read_settings ().contains ("notifications=false"));
    list.remove (buddy);
    assert_nonnull (list.add ("B"));
    var restored = new PersistentBuddyList (open_backend ());
    assert_false (restored.exists ("A"));
    assert_true (restored.exists ("B"));
  });

  return Test.run ();
}
