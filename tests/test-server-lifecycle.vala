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

private const string ADDRESS = "test.example:27015";

// Minimal Source server info and console login replies for the bundled scripts.
private const uint8[] SERVER_INFO = {
  0xff, 0xff, 0xff, 0xff, 0x49, 17, 'S', 0, 'M', 0, 'F', 0, 'G', 0,
  240, 0, 1, 16, 0, 'd', 'l', 0, 1, '1', 0,
};
private const uint8[] LOGIN_OK = { 10, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0 };

private class FakeTransport : NetTransport {
  public uint sends;

  public FakeTransport (string host, uint16 port) {
    Object (host : host, port : port);
  }

  public override void send (uint8[] data) {
    assert_false (cancelled);
    sends++;
    data_sent ();
  }
}

private class NullLocationResolver : Object, GeoLocationResolver {
  public string? country_code_by_ip (string ip_address) {
    return null;
  }

  public string? location_by_ip (string ip_address) {
    return null;
  }
}

private void drain_context () {
  while (MainContext.default ().iteration (false)) {}
}

private void register_protocol (ProtocolRegistry protocols, string id, ProtocolFeature feature) {
  Value path = Path.build_filename (Environment.get_variable ("GSW_PROTOCOLS_DIR"), id + ".lua");
  protocols.register (new ProtocolDesc () {
    id = id, name = id, feature = feature, transport = feature == QUERY ? "udp" : "tcp",
    class_type = feature == QUERY ? typeof (QueryLuaProtocol) : typeof (ConsoleLuaProtocol),
    class_params = { "script-path" }, class_values = { path },
  });
}

private PersistentServerList make_list (out Gee.ArrayList<FakeTransport> transports, bool multiple = false) {
  var protocols = new ProtocolRegistry ();
  register_protocol (protocols, "source", QUERY);
  register_protocol (protocols, "source-console", CONSOLE);
  if (multiple)
    register_protocol (protocols, "quake3", QUERY);

  var created = new Gee.ArrayList<FakeTransport> ();
  var registry = new TransportRegistry ();
  foreach (var id in new string[] { "udp", "tcp" }) {
    registry.register (new TransportDesc (id, (host, port) => {
      var transport = new FakeTransport (host, port);
      created.add (transport);
      return transport;
    }));
  }
  transports = created;

  var db = new GameDb ();
  var game = new Game ("css", "source");
  game.inf["server-name"] = new GameDef.LiteralExpression ("Source server");
  game.features[ProtocolFeature.CONSOLE] = "source-console";
  db.add_game (game);
  db.finish_loading ();
  var manager = new QuerierManager (protocols, registry, db);
  var backend = SettingsFile.SERVERS.open_backend (Path.get_dirname (settings_path ()));
  assert_cmpstr (backend.root_path, EQ, "/io/github/lxndr/gswatcher/servers/");
  return new PersistentServerList (manager, protocols, registry, db, new NullLocationResolver (), backend);
}

private string settings_path () {
  return Path.build_filename (Environment.get_user_config_dir (), "gswatcher", "servers.ini");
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
  var dir = Path.build_filename (Environment.get_user_config_dir (), "gswatcher");
  assert_cmpint (DirUtils.create_with_parents (dir, 0700), EQ, 0);
  try {
    FileUtils.set_contents (settings_path (), contents);
  } catch (FileError err) {
    assert_no_error (err);
  }
}

public static int main (string[] args) {
  Test.init (ref args, "isolate_dirs");

  Test.add_func ("/lifecycle/remove_before_activation", () => {
    Gee.ArrayList<FakeTransport> transports;
    var list = make_list (out transports);
    var server = list.add (ADDRESS);
    list.remove (server);
    list.start_monitoring ();
    drain_context ();
    assert_cmpuint (list.get_n_items (), EQ, 0);
    assert_true (transports.is_empty);

    // An observer can also remove the row before add() returns.
    list.added.connect ((sender, added) => sender.remove (added));
    var watcher = new ServerWatcher (list);
    var removed = list.add (ADDRESS);
    var weak_server = WeakRef (removed);
    removed = null;
    drain_context ();
    assert_nonnull (watcher);
    assert_null (weak_server.get ());
    assert_cmpuint (list.get_n_items (), EQ, 0);
    assert_true (transports.is_empty);
  });

  Test.add_func ("/lifecycle/remove_during_detection", () => {
    Gee.ArrayList<FakeTransport> transports;
    var list = make_list (out transports, true);
    list.start_monitoring ();
    var server = list.add (ADDRESS);
    assert_cmpint (transports.size, EQ, 2);
    list.remove (server);
    drain_context ();
    foreach (var transport in transports) {
      assert_true (transport.cancelled);
      assert_cmpuint (transport.sends, EQ, 0);
    }

    var replacement = list.add (ADDRESS);
    drain_context ();
    assert_true (replacement != server);
    assert_cmpint (transports.size, EQ, 4);
    replacement.favorite = true;
    list.remove (server);
    assert_true (list[0] == replacement);
    Gee.ArrayList<FakeTransport> ignored;
    var restored = make_list (out ignored);
    restored.reload ();
    assert_cmpuint (restored.get_n_items (), EQ, 1);
    assert_true (restored[0].favorite);
    assert_cmpuint (transports[2].sends, EQ, 1);
    assert_cmpuint (transports[3].sends, EQ, 1);
    list.remove (replacement);
    assert_true (transports[2].cancelled);
    assert_true (transports[3].cancelled);
  });

  Test.add_func ("/lifecycle/remove_during_notification", () => {
    Gee.ArrayList<FakeTransport> transports;
    var list = make_list (out transports);
    var watcher = new ServerWatcher (list);
    list.start_monitoring ();
    var server = list.add (ADDRESS);
    watcher.player_slot_available.connect ((sender, item) => sender.server_list.remove (item));
    server.sinfo.num_players = 1;
    server.sinfo.max_players = 2;
    assert_cmpuint (list.get_n_items (), EQ, 0);
    var weak_server = WeakRef (server);
    server = null;
    assert_null (weak_server.get ());
  });

  Test.add_func ("/lifecycle/restore_before_publish_and_stop", () => {
    write_settings ("[test.example:27015]\nprotocol-id='source'\ngame-id='css'\nfavorite=true\nconsole-command-history=['status']\n");
    Gee.ArrayList<FakeTransport> transports;
    var list = make_list (out transports, true);
    uint published = 0;
    list.items_changed.connect ((sender, pos, removed, added) => {
      var server = (Server) sender.get_item (pos);
      assert_true (server.favorite);
      assert_cmpstr (server.protocol_id, EQ, "source");
      assert_cmpstr (server.console_command_history[0], EQ, "status");
      assert_true (transports.is_empty);
      published++;
    });
    list.reload ();
    list.reload ();
    assert_cmpuint (published, EQ, 1);
    list.start_monitoring ();
    list.start_monitoring ();
    drain_context ();
    assert_cmpint (transports.size, EQ, 1);
    assert_cmpuint (transports[0].sends, EQ, 1);
    assert_true (list[0].is_console_supported);
    assert_cmpstr (list[0].console_command_history[0], EQ, "status");
    list.stop_monitoring ();
    list.stop_monitoring ();
    assert_true (transports[0].cancelled);
    assert_cmpuint (list.get_n_items (), EQ, 1);
    list.start_monitoring ();
    drain_context ();
    assert_cmpint (transports.size, EQ, 2);
    assert_cmpuint (transports[1].sends, EQ, 1);
    list.stop_monitoring ();
    var restored = make_list (out transports);
    restored.reload ();
    assert_cmpuint (restored.get_n_items (), EQ, 1);
    assert_true (restored[0].favorite);
    assert_cmpstr (restored[0].console_command_history[0], EQ, "status");
  });

  Test.add_func ("/lifecycle/remove_after_info_with_retained_reference", () => {
    Gee.ArrayList<FakeTransport> transports;
    var list = make_list (out transports);
    var watcher = new ServerWatcher (list);
    list.start_monitoring ();
    var server = list.add (ADDRESS);
    drain_context ();
    var probe = transports[0];
    probe.data_received (SERVER_INFO);
    drain_context ();
    assert_true (server.online);
    assert_true (server.is_console_supported);
    assert_cmpstr (server.protocol_id, EQ, "source");
    assert_cmpuint (probe.sends, EQ, 2);
    assert_true (FileUtils.test (settings_path (), FileTest.EXISTS));

    watcher.online.connect (() => assert_not_reached ());
    watcher.offline.connect (() => assert_not_reached ());
    watcher.player_slot_available.connect (() => assert_not_reached ());
    list.querier_manager.update_interval = 10;
    list.remove (server);
    assert_true (probe.cancelled);
    // Neither a late reply nor a dialog holding the model may restore the row.
    probe.data_received (SERVER_INFO);
    server.favorite = true;
    server.sinfo.server_name = "Changed";
    server.sinfo.num_players = 1;
    server.sinfo.max_players = 10;
    server.console_password = "changed";
    server.console_command_history.add ("status");
    server.notify_property ("console-command-history");
    server.send_console_command ("status");
    var loop = new MainLoop ();
    Timeout.add (50, () => {
      loop.quit ();
      return Source.REMOVE;
    });
    loop.run ();
    assert_cmpint (transports.size, EQ, 1);
    assert_cmpuint (probe.sends, EQ, 2);
    assert_cmpstr (server.sinfo.server_name, EQ, "Changed");
    var weak_server = WeakRef (server);
    server = null;
    assert_null (weak_server.get ());
    var restored = make_list (out transports);
    restored.reload ();
    assert_cmpuint (restored.get_n_items (), EQ, 0);
  });

  Test.add_func ("/lifecycle/remove_with_queued_reply", () => {
    Gee.ArrayList<FakeTransport> transports;
    var list = make_list (out transports);
    list.start_monitoring ();
    var server = list.add (ADDRESS);
    drain_context ();
    transports[0].data_received (SERVER_INFO);
    list.remove (server);
    drain_context ();
    assert_false (server.online);
    assert_cmpuint (transports[0].sends, EQ, 1);
    assert_cmpstr (server.protocol_id, EQ, "");
  });

  foreach (var action in new string[] { "remove", "stop", "password", "port", "protocol", "disconnect", "error" }) {
    Test.add_data_func (@"/lifecycle/console/$(action)", () => {
      write_settings ("[test.example:27015]\nprotocol-id='source'\ngame-id='css'\n");
      Gee.ArrayList<FakeTransport> transports;
      var list = make_list (out transports);
      list.reload ();
      list.start_monitoring ();
      var server = list[0];
      server.send_console_command ("status");
      drain_context ();
      var connection = transports[1];
      var weak_client = WeakRef (server.console_client);
      assert_cmpuint (connection.sends, EQ, 1);
      switch (action) {
        case "remove":
          list.remove (server);
          break;
        case "stop":
          list.stop_monitoring ();
          break;
        case "password":
          server.console_password = "changed";
          break;
        case "port":
          server.console_port = 27016;
          break;
        case "protocol":
          server.sinfo.game_id = "another-game";
          break;
        case "disconnect":
          connection.disconnected ();
          break;
        case "error":
          connection.error (new IOError.FAILED ("test error"));
          break;
        default:
          assert_not_reached ();
      }
      assert_null (server.console_client);
      assert_null (weak_client.get ());
      assert_true (connection.cancelled);
      connection.data_received (LOGIN_OK);
      drain_context ();
      assert_cmpuint (connection.sends, EQ, 1);
    });
  }

  Test.add_func ("/lifecycle/console/replace_after_login", () => {
    write_settings ("[test.example:27015]\nprotocol-id='source'\ngame-id='css'\n");
    Gee.ArrayList<FakeTransport> transports;
    var list = make_list (out transports);
    list.reload ();
    list.start_monitoring ();
    var server = list[0];
    server.send_console_command ("status");
    drain_context ();
    var old = server.console_client;
    transports[1].data_received (LOGIN_OK);
    // The old VM has queued a command, but the idle callback hasn't run yet.
    server.console_port = 27016;
    old.close ();
    old.exec_command ("status");
    server.send_console_command ("status");
    drain_context ();
    assert_cmpuint (transports[1].sends, EQ, 1);
    assert_cmpuint (transports[2].port, EQ, 27016);
    assert_cmpuint (transports[2].sends, EQ, 1);
    transports[2].data_received (LOGIN_OK);
    drain_context ();
    assert_cmpuint (transports[2].sends, EQ, 2);
    assert_cmpint (server.console_command_history.size, EQ, 1);
    var before_close = server.console_log_buffer.get_char_count ();
    server.console_password = "changed";
    assert_cmpint (server.console_log_buffer.get_char_count (), GT, before_close);
    assert_true (transports[2].cancelled);
    list.remove (server);
  });

  Test.add_func ("/persistence/server_without_reply", () => {
    Gee.ArrayList<FakeTransport> transports;
    var list = make_list (out transports);
    list.start_monitoring ();
    var server = list.add ("test.example:02715:2715");
    assert_true (server == list.add ("TEST.EXAMPLE:2715"));
    drain_context ();
    assert_cmpint (transports.size, EQ, 1);
    assert_false (server.online);
    list.stop_monitoring ();

    var restored = make_list (out transports);
    restored.reload ();
    assert_cmpuint (restored.get_n_items (), EQ, 1);
    assert_cmpstr (restored[0].endpoint.address, EQ, "test.example:2715");
  });

  Test.add_func ("/persistence/remove_then_edit_server", () => {
    Gee.ArrayList<FakeTransport> transports;
    var list = make_list (out transports);
    var a = list.add (ADDRESS);
    var b = list.add ("other.example:1234");
    a.favorite = true;
    list.remove (a);
    b.favorite = true;
    b.sinfo.server_name = "Other";
    b.console_command_history.add ("status");
    b.notify_property ("console-command-history");
    a.sinfo.game_id = "css";
    assert_false (read_settings ().contains (ADDRESS));

    var restored = make_list (out transports);
    restored.reload ();
    assert_cmpuint (restored.get_n_items (), EQ, 1);
    assert_cmpstr (restored[0].endpoint.address, EQ, "other.example:1234");
    assert_true (restored[0].favorite);
    assert_cmpstr (restored[0].sinfo.server_name, EQ, "Other");
    assert_cmpstr (restored[0].console_command_history[0], EQ, "status");
  });

  Test.add_func ("/persistence/legacy_server_id", () => {
    string original = "[Test.example:02715:2715]\nfavorite=true\n";
    write_settings (original);
    Gee.ArrayList<FakeTransport> transports;
    var list = make_list (out transports);
    list.reload ();
    list.reload ();
    assert_cmpstr (read_settings (), EQ, original);
    var server = list.add ("test.example:2715");
    assert_true (server == list[0]);
    assert_true (server.favorite);
    server.favorite = false;
    assert_true (read_settings ().contains ("[Test.example:02715:2715]"));
    list.remove (server);
    var restored = make_list (out transports);
    restored.reload ();
    assert_cmpuint (restored.get_n_items (), EQ, 0);
  });

  Test.add_func ("/persistence/failed_server_add", () => {
    Gee.ArrayList<FakeTransport> transports;
    var list = make_list (out transports);
    list.start_monitoring ();
    uint failures = 0;
    list.addition_failed.connect ((address, err) => {
      assert_true (err is IOError.WRONG_ETAG);
      failures++;
    });
    write_settings ("[external.example:2345]\n");
    assert_null (list.add (ADDRESS));
    assert_cmpuint (failures, EQ, 1);
    assert_cmpuint (list.get_n_items (), EQ, 0);
    assert_true (transports.is_empty);
    assert_cmpstr (read_settings (), EQ, "[external.example:2345]\n");
  });

  Test.add_func ("/lifecycle/retry_failed_removal", () => {
    Gee.ArrayList<FakeTransport> transports;
    var list = make_list (out transports);
    list.start_monitoring ();
    var server = list.add (ADDRESS);
    drain_context ();
    uint failures = 0;
    list.removal_failed.connect (() => failures++);
    var original = read_settings ();
    write_settings ("[unterminated\n");
    list.remove (server);
    assert_cmpuint (failures, EQ, 1);
    assert_true (server.error is IOError.WRONG_ETAG);
    assert_cmpstr (read_settings (), EQ, "[unterminated\n");
    assert_true (transports[0].cancelled);
    assert_cmpuint (list.get_n_items (), EQ, 1);
    list.stop_monitoring ();
    list.start_monitoring ();
    drain_context ();
    assert_cmpint (transports.size, EQ, 1);
    write_settings (original);
    list.remove (server);
    assert_cmpuint (failures, EQ, 1);
    assert_cmpuint (list.get_n_items (), EQ, 0);
  });

  return Test.run ();
}
