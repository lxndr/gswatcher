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

  Test.add_func ("/core/ServerList/get()", () => {
    var list = make_server_list ();
    var server1 = list.add ("localhost:27015");
    var server2 = list.add ("localhost:27016");

    assert (list.get (0) == server1);
    assert (list.get (1) == server2);
  });

  Test.add_func ("/core/ServerList/iterator()", () => {
    var list = make_server_list ();
    var server1 = list.add ("localhost:27015");
    var server2 = list.add ("localhost:27016");

    var iterator = list.iterator ();
    assert_true (iterator.next ());
    assert (iterator.get () == server1);
    assert_true (iterator.next ());
    assert (iterator.get () == server2);
    assert_false (iterator.next ());
  });

  Test.add_func ("/core/ServerList/add()", () => {
    var list = make_server_list ();

    list.items_changed.connect ((pos, removed, added) => {
      assert_cmpuint (list.get_n_items (), EQ, 1);
      assert_cmpuint (pos, EQ, 0);
      assert_cmpuint (removed, EQ, 0);
      assert_cmpuint (added, EQ, 1);
    });

    Server? added_signal_server = null;
    list.added.connect ((server) => {
      assert_nonnull (server);
      added_signal_server = server;
    });

    list.removed.connect ((server) => {
      assert_not_reached ();
    });

    var server = list.add ("localhost:27015");

    assert_cmpuint (list.get_n_items (), EQ, 1);
    assert_nonnull (server);
    assert (list[0] == server);
    assert (added_signal_server == server);
  });

  Test.add_func ("/core/ServerList/add()/duplicate", () => {
    var list = make_server_list ();
    var server1 = list.add ("localhost:27015");

    list.items_changed.connect ((pos, removed, added) => {
      assert_not_reached ();
    });

    list.added.connect ((server) => {
      assert_not_reached ();
    });

    list.removed.connect ((server) => {
      assert_not_reached ();
    });

    var server2 = list.add ("localhost:27015");

    assert_cmpuint (list.get_n_items (), EQ, 1);
    assert_nonnull (server1);
    assert (server1 == server2);
  });

  Test.add_func ("/core/ServerList/add()/normalized_address", () => {
    var list = make_server_list ();
    assert_null (list.add ("example.com"));
    assert_null (list.add ("example.com:65536"));
    assert_cmpuint (list.get_n_items (), EQ, 0);

    var server = list.add ("example.com:01234");
    assert_true (list.add ("EXAMPLE.COM:1234:1234") == server);
    assert_true (list.find_by_address ("Example.com:1234") == server);
    assert_cmpstr (server.endpoint.address, EQ, "example.com:1234");
    assert_true (list.add ("example.com:1234:4321") != server);
    assert_cmpuint (list.get_n_items (), EQ, 2);
  });

  Test.add_func ("/core/ServerList/remove()", () => {
    var list = make_server_list ();
    var server = list.add ("localhost:27015");

    list.items_changed.connect ((pos, removed, added) => {
      assert_cmpuint (list.get_n_items (), EQ, 0);
      assert_cmpuint (pos, EQ, 0);
      assert_cmpuint (removed, EQ, 1);
      assert_cmpuint (added, EQ, 0);
    });

    list.added.connect ((server) => {
      assert_not_reached ();
    });

    Server? removed_signal_server = null;
    list.removed.connect ((server) => {
      assert_nonnull (server);
      removed_signal_server = server;
    });

    list.remove (server);

    assert_cmpuint (list.get_n_items (), EQ, 0);
    assert_nonnull (removed_signal_server);
    assert (removed_signal_server == server);
  });

  Test.add_func ("/core/ServerList/remove()/not_found", () => {
    var list = make_server_list ();
    var server = new Server (new ServerEndpoint ("localhost:27015"), list.querier_manager, list.protocol_registry, list.transport_registry, list.game_db, list.location_resolver);

    list.items_changed.connect ((pos, removed, added) => {
      assert_not_reached ();
    });

    list.added.connect ((server) => {
      assert_not_reached ();
    });

    list.removed.connect ((server) => {
      assert_not_reached ();
    });

    list.remove (server);

    assert_cmpuint (list.get_n_items (), EQ, 0);
  });

  Test.add_func ("/core/ServerList/find_by_address()", () => {
    var list = make_server_list ();
    var server1 = list.add ("localhost:27015");
    var server2 = list.add ("localhost:27016");

    var found_server1 = list.find_by_address ("localhost:27015");
    var found_server2 = list.find_by_address ("localhost:27016");

    assert_nonnull (found_server1);
    assert_nonnull (found_server2);
    assert (found_server1 == server1);
    assert (found_server2 == server2);
  });

  Test.add_func ("/core/ServerList/find_by_address()/not_found", () => {
    var list = make_server_list ();
    list.add ("localhost:27015");

    var found_server = list.find_by_address ("localhost:27016");
    assert_null (found_server);
  });

  Test.add_func ("/core/ServerList/exists()", () => {
    var list = make_server_list ();
    list.add ("localhost:27015");

    assert_true (list.exists ("localhost:27015"));
  });

  Test.add_func ("/core/ServerList/exists()/not_found", () => {
    var list = make_server_list ();
    list.add ("localhost:27015");

    assert_false (list.exists ("localhost:27016"));
  });

  /* ListModel implementation tests */

  Test.add_func ("/core/ServerList/get_item_type()", () => {
    var list = make_server_list ();
    assert (list.get_item_type () == typeof (Server));
  });

  Test.add_func ("/core/ServerList/get_n_items()", () => {
    var list = make_server_list ();
    assert_cmpuint (list.get_n_items (), EQ, 0);

    list.add ("localhost:27015");
    assert_cmpuint (list.get_n_items (), EQ, 1);

    list.add ("localhost:27016");
    assert_cmpuint (list.get_n_items (), EQ, 2);
  });

  Test.add_func ("/core/ServerList/get_item()", () => {
    var list = make_server_list ();
    var server1 = list.add ("localhost:27015");
    var server2 = list.add ("localhost:27016");

    assert (list.get_item (0) == server1);
    assert (list.get_item (1) == server2);
    assert_null (list.get_item (2));
  });

  Test.add_func ("/core/ServerList/items_changed/addition", () => {
    var list = make_server_list ();

    list.items_changed.connect ((pos, removed, added) => {
      assert_cmpuint (list.get_n_items (), EQ, 1);
      assert_cmpuint (pos, EQ, 0);
      assert_cmpuint (removed, EQ, 0);
      assert_cmpuint (added, EQ, 1);
    });

    list.add ("localhost:27015");
  });

  Test.add_func ("/core/ServerList/items_changed/removal", () => {
    var list = make_server_list ();
    var server = list.add ("localhost:27015");

    list.items_changed.connect ((pos, removed, added) => {
      assert_cmpuint (list.get_n_items (), EQ, 0);
      assert_cmpuint (pos, EQ, 0);
      assert_cmpuint (removed, EQ, 1);
      assert_cmpuint (added, EQ, 0);
    });

    list.remove (server);
  });

  Test.run ();
  return 0;
}
