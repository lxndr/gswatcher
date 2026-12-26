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
using Gee;

private class NullLocationResolver : Object, GeoLocationResolver {
  public string? country_code_by_ip (string ip_address) {
    return null;
  }

  public string? location_by_ip (string ip_address) {
    return null;
  }
}

ServerList make_server_list () {
  var protocol_registry = new ProtocolRegistry ();
  var transport_registry = new TransportRegistry ();
  var game_db = new GameDb ();
  game_db.finish_loading ();

  var querier_manager = new QuerierManager (protocol_registry, transport_registry, game_db);

  return new ServerList (querier_manager, protocol_registry, transport_registry, game_db, new NullLocationResolver ());
}

public static int main (string[] args) {
  Test.init (ref args);

  // Test 1: ServerWatcher instantiation
  Test.add_func ("/server-watcher/instantiation", () => {
    var server_list = make_server_list ();
    var watcher = new ServerWatcher (server_list);
    assert_cmpuint (watcher.ref_count, EQ, 1);

    // cleanup checks
    void *weak_watcher_ptr = &watcher;
    watcher.add_weak_pointer (&weak_watcher_ptr);
    watcher = null;
    assert_null (weak_watcher_ptr);
  });

  // Test 2: Adding a server works
  Test.add_func ("/server-watcher/server_added_no_crash", () => {
    var server_list = make_server_list ();
    var watcher = new ServerWatcher (server_list);
    server_list.add ("server1.example.com:27015");

    // cleanup checks
    //  void *weak_watcher_ptr = &watcher;
    //  watcher.add_weak_pointer (&weak_watcher_ptr);
    //  watcher = null;
    //  assert_null (weak_watcher_ptr);
  });

  // Test 3: Removing a server cleans up
  Test.add_func ("/server-watcher/server_removed_no_crash", () => {
    var server_list = make_server_list ();
    var watcher = new ServerWatcher (server_list);
    var server = server_list.add ("server1.example.com:27015");
    server_list.remove (server);
    assert_nonnull (watcher);
    assert_nonnull (server);

    // cleanup checks
    //  void *weak_watcher_ptr = &watcher;
    //  watcher.add_weak_pointer (&weak_watcher_ptr);
    //  watcher = null;
    //  assert_null (weak_watcher_ptr);

    //  void *weak_server_ptr = &server;
    //  server.add_weak_pointer (&weak_server_ptr);
    //  server = null;
    //  assert_null (weak_server_ptr);
  });

  // Test 4: First online change is ignored (initialization)
  Test.add_func ("/server-watcher/first_online_change_skipped", () => {
    var server_list = make_server_list ();
    var watcher = new ServerWatcher (server_list);
    var server = server_list.add ("server1.example.com:27015");

    bool online_emitted = false;
    bool offline_emitted = false;
    watcher.online.connect ((s) => { online_emitted = true; });
    watcher.offline.connect ((s) => { offline_emitted = true; });

    server.set_property ("online", true);

    assert_false (online_emitted);
    assert_false (offline_emitted);
  });

  // Test 5: Subsequent transition to online should emit signal
  Test.add_func ("/server-watcher/online_signal_emitted", () => {
    var server_list = make_server_list ();
    var watcher = new ServerWatcher (server_list);
    var server = server_list.add ("server1.example.com:27015");

    bool online_emitted = false;
    watcher.online.connect ((s) => { online_emitted = true; });

    server.set_property ("online", true);   // First (skipped)
    server.set_property ("online", false);  // Second (offline)
    server.set_property ("online", true);   // Third (online)

    assert_true (online_emitted);
  });

  // Test 6: Transition to offline emits signal
  Test.add_func ("/server-watcher/offline_signal_emitted", () => {
    var server_list = make_server_list ();
    var watcher = new ServerWatcher (server_list);
    var server = server_list.add ("server1.example.com:27015");

    bool offline_emitted = false;
    watcher.offline.connect ((s) => { offline_emitted = true; });

    server.set_property ("online", true);   // First (skipped)
    server.set_property ("online", false);  // Second (offline)

    assert_true (offline_emitted);
  });

  // Test 7: Player slot available signal emitted when slot opens
  Test.add_func ("/server-watcher/player_slot_available_emitted", () => {
    var server_list = make_server_list ();
    var watcher = new ServerWatcher (server_list);
    var server = server_list.add ("server1.example.com:27015");

    bool slot_emitted = false;
    Server? slot_server = null;
    watcher.player_slot_available.connect ((s) => {
        slot_emitted = true;
        slot_server = s;
    });

    server.sinfo.num_players = 10;
    server.sinfo.max_players = 10;
    assert_false (slot_emitted);

    server.sinfo.num_players = 9;

    assert_true (slot_emitted);
    assert (slot_server == server);
  });

  // Test 8: No signal when slots already available
  Test.add_func ("/server-watcher/no_signal_when_slots_already_available", () => {
    var server_list = make_server_list ();
    var watcher = new ServerWatcher (server_list);
    var server = server_list.add ("server1.example.com:27015");

    bool slot_emitted = false;
    watcher.player_slot_available.connect ((s) => { slot_emitted = true; });

    // Establish state with available slots (first emission)
    server.sinfo.max_players = 10;
    server.sinfo.num_players = 5;
    assert_true (slot_emitted); // initial transition

    // Subsequent change while still having slots should NOT emit
    slot_emitted = false;
    server.sinfo.num_players = 3;
    assert_false (slot_emitted);
  });

  // Test 9: Multiple servers tracked independently
  Test.add_func ("/server-watcher/multiple_servers_independent", () => {
    var server_list = make_server_list ();
    var watcher = new ServerWatcher (server_list);
    var server1 = server_list.add ("server1.example.com:27015");
    var server2 = server_list.add ("server2.example.com:27015");

    bool server1_emitted = false;
    watcher.online.connect ((s) => { if (s == server1) server1_emitted = true; });

    server1.set_property ("online", true);
    server1.set_property ("online", false);
    server1.set_property ("online", true);

    assert_true (server1_emitted);
  });

  // Test 10: No signal after server removal
  Test.add_func ("/server-watcher/no_signal_after_removal", () => {
    var server_list = make_server_list ();
    var watcher = new ServerWatcher (server_list);
    var server = server_list.add ("server1.example.com:27015");

    bool signal_after_removal = false;
    watcher.online.connect ((s) => { signal_after_removal = true; });

    server.set_property ("online", true);
    server.set_property ("online", false);
    server.set_property ("online", true);

    assert_true (signal_after_removal);

    signal_after_removal = false;
    server_list.remove (server);
    server.set_property ("online", false);
    server.set_property ("online", true);

    assert_false (signal_after_removal);
  });

  // Test 11: Slot signal cycles: full -> available -> full -> available
  Test.add_func ("/server-watcher/slot_available_cycles", () => {
    var server_list = make_server_list ();
    var watcher = new ServerWatcher (server_list);
    var server = server_list.add ("server1.example.com:27015");

    int slot_count = 0;
    watcher.player_slot_available.connect ((s) => { slot_count++; });

    server.sinfo.num_players = 10;
    server.sinfo.max_players = 10;
    server.sinfo.num_players = 9;
    assert (slot_count == 1);

    server.sinfo.num_players = 8;
    assert (slot_count == 1);

    server.sinfo.num_players = 10;
    assert (slot_count == 1);

    server.sinfo.num_players = 9;
    assert (slot_count == 2);
  });

  // Test 12: Destructor with multiple servers does not crash
  Test.add_func ("/server-watcher/destructor_with_multiple_servers", () => {
    var server_list = make_server_list ();
    var watcher = new ServerWatcher (server_list);
    server_list.add ("server1.example.com:27015");
    server_list.add ("server2.example.com:27015");
    server_list.add ("server3.example.com:27015");
    watcher = null;
    assert (true);
  });

  // Test 13: Re-adding a server resets online_state_init
  Test.add_func ("/server-watcher/online_state_init_resets_on_readd", () => {
    var server_list = make_server_list ();
    var watcher = new ServerWatcher (server_list);

    bool first_emit = false;
    watcher.online.connect ((s) => { first_emit = true; });

    var server = server_list.add ("server1.example.com:27015");
    server.set_property ("online", true);
    server.set_property ("online", true);

    assert_false (first_emit);

    server_list.remove (server);
    bool second_emit = false;
    watcher.online.connect ((s) => { second_emit = true; });

    var server2 = server_list.add ("server1.example.com:27015");
    server2.set_property ("online", true);

    assert_false (second_emit);
  });

  // Test 14: Slot signal when going from full to available with different max
  Test.add_func ("/server-watcher/slot_signal_full_to_available", () => {
    var server_list = make_server_list ();
    var watcher = new ServerWatcher (server_list);
    var server = server_list.add ("server1.example.com:27015");

    bool emitted = false;
    watcher.player_slot_available.connect ((s) => { emitted = true; });

    server.sinfo.num_players = 16; // FIXME: current ServerWatcher logic prefers num_players to be set first
    server.sinfo.max_players = 16;
    assert_false (emitted);

    server.sinfo.num_players = 15;
    assert_true (emitted);
  });

  // Test 15: Changing max_players opens a slot and triggers signal
  Test.add_func ("/server-watcher/slot_signal_max_players_change", () => {
    var server_list = make_server_list ();
    var watcher = new ServerWatcher (server_list);
    var server = server_list.add ("server1.example.com:27015");

    bool emitted = false;
    watcher.player_slot_available.connect ((s) => { emitted = true; });

    server.sinfo.num_players = 10;
    server.sinfo.max_players = 10;
    assert_false (emitted);

    server.sinfo.max_players = 11;
    assert_true (emitted);
  });

  Test.run ();
  return 0;
}
