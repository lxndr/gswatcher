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

private enum Reply {
  INVALID,
  CHALLENGE,
  BROKEN,
  COMPLETE,
}

private class FakeTransport : NetTransport {
  public Error? send_error;
  public bool defer_send;
  public uint sends;

  public FakeTransport () {
    Object (host : "test.example", port : 27015);
  }

  public override void send (uint8[] data) {
    sends++;
    if (send_error != null)
      error (send_error);
    else if (!defer_send)
      data_sent ();
  }

  public void reply (Reply kind) {
    data_received ({ (uint8) kind });
  }
}

private class FakeProtocol : Object, Initable, Protocol, QueryProtocol {
  public ProtocolInfo info { get; protected set; }
  public string protocol_id { get; construct; }

  construct {
    info = new ProtocolInfo () { id = protocol_id, name = protocol_id, transport = "fake" };
  }

  public FakeProtocol (string id) {
    Object (protocol_id : id);
  }

  public bool init (Cancellable? cancellable = null) throws Error {
    if (protocol_id == "broken")
      throw new IOError.FAILED ("private script details");
    return true;
  }

  public void query () throws Error {
    if (protocol_id == "cannot-query")
      throw new IOError.FAILED ("private script details");
    data_send ({ 0 });
  }

  public void process_response (uint8[] data) throws Error {
    switch ((Reply) data[0]) {
      case Reply.INVALID:
        throw new ProtocolError.INVALID_RESPONSE ("unexpected packet");
      case Reply.BROKEN:
        throw new IOError.FAILED ("private script details");
      case Reply.CHALLENGE:
        data_send ({ 1 });
        break;
      case Reply.COMPLETE:
        sinfo_update (new ServerDetails (), new ServerInfo () { server_name = "Test server" });
        break;
    }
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

private Querier make_querier (FakeTransport transport, string id = "test") {
  var db = new GameDb ();
  db.finish_loading ();
  var querier = new Querier (new ServerEndpoint ("test.example:27015"), new FakeProtocol (id), transport, db);
  querier.start ();
  drain_context ();
  return querier;
}

private Server make_server (string[] ids, out Gee.ArrayList<FakeTransport> probes, string? saved = null, Error? failure = null) {
  var protocols = new ProtocolRegistry ();
  foreach (var id in ids) {
    Value value = id;
    protocols.register (new ProtocolDesc () {
      feature = QUERY,
      id = id,
      name = id,
      transport = "fake",
      class_type = typeof (FakeProtocol),
      class_params = { "protocol-id" },
      class_values = { value },
    });
  }

  var transports = new TransportRegistry ();
  var created = new Gee.ArrayList<FakeTransport> ();
  transports.register (new TransportDesc ("fake", (host, port) => {
    var transport = new FakeTransport ();
    transport.send_error = failure;
    created.add (transport);
    return transport;
  }));

  var db = new GameDb ();
  db.finish_loading ();
  var manager = new QuerierManager (protocols, transports, db);
  manager.paused = true;
  var server = new Server (new ServerEndpoint ("test.example:27015"), manager, protocols, transports, db, new NullLocationResolver ());
  if (saved != null)
    server.set_property ("protocol-id", saved);
  server.activate ();
  drain_context ();
  probes = created;
  return server;
}

public static int main (string[] args) {
  Test.init (ref args);

  Test.add_func ("/core/Querier/stop_before_database_ready", () => {
    var transport = new FakeTransport ();
    var db = new GameDb ();
    var querier = new Querier (new ServerEndpoint ("test.example:27015"), new FakeProtocol ("test"), transport, db);
    querier.start ();
    querier.stop ();
    var weak_querier = WeakRef (querier);
    querier = null;
    assert_null (weak_querier.get ());
    db.finish_loading ();
    drain_context ();
    assert_cmpuint (transport.sends, EQ, 0);
  });

  Test.add_func ("/core/Querier/database_readiness", () => {
    var db = new GameDb ();
    var endpoint = new ServerEndpoint ("test.example:27015");
    var discarded = new FakeTransport ();
    var temporary = new Querier (endpoint, new FakeProtocol ("test"), discarded, db);
    temporary.start ();
    temporary = null;
    var transport = new FakeTransport ();
    var querier = new Querier (endpoint, new FakeProtocol ("test"), transport, db);
    querier.start ();
    querier.query ();
    assert_cmpuint (transport.sends, EQ, 0);
    db.finish_loading ();
    drain_context ();
    assert_cmpuint (discarded.sends, EQ, 0);
    assert_cmpuint (transport.sends, EQ, 1);
  });

  Test.add_func ("/core/Querier/explicit_lifecycle", () => {
    var db = new GameDb ();
    db.finish_loading ();
    var transport = new FakeTransport ();
    var protocol = new FakeProtocol ("test");
    var querier = new Querier (new ServerEndpoint ("test.example:27015"), protocol, transport, db);
    drain_context ();
    assert_cmpuint (transport.sends, EQ, 0);
    querier.start ();
    querier.start ();
    assert_true (querier.pending);
    assert_cmpuint (transport.sends, EQ, 1);
    querier.stop ();
    querier.stop ();
    querier.query ();
    transport.reply (CHALLENGE);
    transport.reply (COMPLETE);
    transport.error (new IOError.FAILED ("late error"));
    protocol.data_send ({ 1 });
    assert_true (transport.cancelled);
    assert_false (querier.pending);
    assert_false (querier.online);
    assert_no_error (querier.error);
    assert_cmpuint (transport.sends, EQ, 1);
  });

  Test.add_func ("/core/Querier/resolution", () => {
    var transport = new FakeTransport ();
    transport.send_error = new ResolverError.NOT_FOUND ("unknown host");
    var querier = make_querier (transport);
    assert_true (querier.error is QuerierError.RESOLVING);
    assert_true (querier.error.message.contains (transport.host));
    assert_false (querier.pending);

    transport.send_error = new ResolverError.TEMPORARY_FAILURE ("try again");
    querier.query ();
    drain_context ();
    assert_true (querier.error is QuerierError.RESOLVING);

    transport.send_error = new NetTransportError.NO_IPV4 ("no IPv4 address");
    querier.query ();
    drain_context ();
    assert_true (querier.error is QuerierError.RESOLVING);
    assert_true (querier.error.message.contains ("IPv4"));
  });

  Test.add_func ("/core/Querier/recovery", () => {
    var transport = new FakeTransport ();
    var querier = make_querier (transport);
    transport.reply (COMPLETE);
    assert_true (querier.online);

    transport.send_error = new IOError.NETWORK_UNREACHABLE ("network unreachable");
    querier.query ();
    drain_context ();
    assert_true (querier.error is QuerierError.SENDING);
    assert_true (querier.online);
    assert_false (querier.pending);
    assert_true (querier.ping == -1);

    transport.send_error = null;
    querier.query ();
    drain_context ();
    transport.reply (INVALID);
    transport.reply (CHALLENGE);
    assert_true (querier.pending);
    assert_true (querier.error is QuerierError.SENDING);
    transport.reply (COMPLETE);
    assert_false (querier.pending);
    assert_no_error (querier.error);
    assert_true (querier.ping >= 0);
    assert_true (querier.online);
  });

  Test.add_func ("/core/Querier/interrupted", () => {
    var transport = new FakeTransport ();
    var querier = make_querier (transport);
    transport.reply (COMPLETE);

    foreach (var failure in new Error[] {
      new IOError.CANCELLED ("local port changed"),
      new IOError.CONNECTION_REFUSED ("refused"),
      new IOError.PERMISSION_DENIED ("denied"),
    }) {
      querier.query ();
      drain_context ();
      assert_true (querier.pending);
      transport.error (failure);
      assert_true (querier.error is QuerierError.SENDING);
      assert_true (querier.error.message.contains ("test.example:27015"));
      assert_true (querier.online);
      assert_false (querier.pending);
    }
  });

  Test.add_func ("/core/Querier/query_failure", () => {
    var transport = new FakeTransport ();
    var querier = make_querier (transport, "cannot-query");
    assert_true (querier.error is QuerierError.QUERYING);
    assert_false (querier.error.message.contains ("private script details"));
    assert_false (querier.pending);
    assert_cmpuint (transport.sends, EQ, 0);
  });

  Test.add_func ("/core/Server/setup", () => {
    Gee.ArrayList<FakeTransport> probes;
    var empty = make_server ({}, out probes);
    assert_true (empty.error is QuerierError.SETUP);
    var broken = make_server ({ "broken" }, out probes);
    assert_true (broken.error is QuerierError.SETUP);
    assert_false (broken.error.message.contains ("private script details"));
    var unresolved = make_server ({ "first", "second" }, out probes, null, new ResolverError.NOT_FOUND ("unknown host"));
    assert_cmpint (probes.size, EQ, 2);
    assert_true (unresolved.error is QuerierError.RESOLVING);
  });

  Test.add_func ("/core/Server/saved_protocol", () => {
    Gee.ArrayList<FakeTransport> probes;
    var saved = make_server ({ "first", "second" }, out probes, "second");
    assert_cmpint (probes.size, EQ, 1);
    probes[0].reply (COMPLETE);
    assert_cmpstr (saved.protocol_id, EQ, "second");

    foreach (var id in new string[] { "missing", "broken" }) {
      var server = make_server ({ "broken", "good" }, out probes, id);
      assert_cmpstr (server.protocol_id, EQ, id);
      assert_cmpint (probes.size, EQ, 1);
      probes[0].reply (COMPLETE);
      assert_cmpstr (server.protocol_id, EQ, "good");
      assert_no_error (server.error);
      assert_true (server.online);
    }
  });

  Test.add_func ("/core/Server/refresh_saved_game_id", () => {
    Gee.ArrayList<FakeTransport> probes;
    var server = make_server ({ "test" }, out probes, "test");
    server.sinfo.game_id = "saved-game";
    server.game_db.add_game (new Game ("detected-game", "test"));

    probes[0].reply (INVALID);
    assert_cmpstr (server.sinfo.game_id, EQ, "saved-game");
    probes[0].reply (COMPLETE);
    assert_cmpstr (server.sinfo.game_id, EQ, "detected-game");
  });

  Test.add_func ("/core/Server/detection", () => {
    Gee.ArrayList<FakeTransport> probes;
    var server = make_server ({ "first", "second" }, out probes);
    probes[0].error (new IOError.HOST_UNREACHABLE ("unreachable"));
    assert_no_error (server.error);
    probes[1].reply (COMPLETE);
    assert_nonnull (server.protocol_id);
    assert_true (server.online);
    assert_true (probes[0].cancelled);
    assert_false (probes[1].cancelled);
    probes[0].error (new IOError.FAILED ("late error"));
    assert_no_error (server.error);
    assert_cmpstr (server.sinfo.server_name, EQ, "Test server");
  });

  Test.add_func ("/core/Server/retry", () => {
    Gee.ArrayList<FakeTransport> probes;
    var server = make_server ({ "first", "second" }, out probes, null, new ResolverError.NOT_FOUND ("unknown host"));
    assert_true (server.error is QuerierError.RESOLVING);
    probes[1].send_error = null;
    server.querier_manager.paused = false;
    server.querier_manager.update_interval = 10;
    var loop = new MainLoop ();
    Timeout.add (50, () => {
      loop.quit ();
      return Source.REMOVE;
    });
    loop.run ();
    server.querier_manager.paused = true;

    // The failed probe must wait for the other probe before retrying again.
    assert_cmpuint (probes[0].sends, EQ, 2);
    assert_cmpuint (probes[1].sends, EQ, 2);
    assert_true (server.error is QuerierError.RESOLVING);
    probes[1].reply (COMPLETE);
    assert_true (server.online);
    assert_no_error (server.error);
    assert_true (server.ping >= 0);
  });

  Test.add_func ("/core/Querier/deadlines", () => {
    // Exercise all deadlines concurrently with the default two-second poll.
    var silent = new FakeTransport ();
    var invalid = new FakeTransport ();
    var partial = new FakeTransport ();
    var broken = new FakeTransport ();
    var delayed = new FakeTransport ();
    delayed.defer_send = true;
    var no_reply = make_querier (silent);
    var rejected = make_querier (invalid);
    var incomplete = make_querier (partial);
    var processing = make_querier (broken);
    var resolving = make_querier (delayed);
    var stopped = make_querier (new FakeTransport ());
    stopped.stop ();
    silent.reply (COMPLETE);
    invalid.reply (COMPLETE);
    no_reply.query ();
    rejected.query ();
    drain_context ();
    invalid.reply (INVALID);
    broken.reply (BROKEN);

    Gee.ArrayList<FakeTransport> probes;
    // One rejected packet outranks the other probe's silence.
    var detecting = make_server ({ "first", "second" }, out probes);
    probes[0].reply (INVALID);
    assert_no_error (detecting.error);

    var loop = new MainLoop ();
    uint polls = 0;
    Timeout.add (2000, () => {
      no_reply.query ();
      if (++polls == 1) {
        delayed.data_sent ();
        partial.reply (CHALLENGE);
      }
      return polls < 2;
    });
    Timeout.add (TIMEOUT_MS + 200, () => {
      loop.quit ();
      return Source.REMOVE;
    });
    loop.run ();

    assert_cmpuint (silent.sends, EQ, 2);
    assert_no_error (stopped.error);
    assert_false (stopped.pending);
    assert_true (no_reply.error is QuerierError.TIMEOUT);
    assert_false (no_reply.online);
    assert_true (rejected.error is QuerierError.INVALID_RESPONSE);
    assert_true (rejected.online);
    assert_true (incomplete.error is QuerierError.INCOMPLETE_RESPONSE);
    assert_true (processing.error is QuerierError.PROCESSING);
    assert_false (processing.error.message.contains ("private script details"));
    assert_true (detecting.error is QuerierError.UNRECOGNIZED_PROTOCOL);
    assert_true (resolving.pending);
    delayed.reply (COMPLETE);
    assert_no_error (resolving.error);
  });

  return Test.run ();
}
