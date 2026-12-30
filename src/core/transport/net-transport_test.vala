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

private void wait_until (SourceFunc ready) {
  bool expired = false;
  var guard = Timeout.add (2000, () => {
    expired = true;
    return Source.REMOVE;
  });
  while (!ready () && !expired)
    MainContext.default ().iteration (true);
  assert_false (expired);
  Source.remove (guard);
}

private Error? send_probe (NetTransport transport) {
  Error? failure = null;
  bool sent = false;
  var send_id = transport.data_sent.connect (() => sent = true);
  var error_id = transport.error.connect ((err) => failure = err.copy ());

  transport.send ({ 42 });
  wait_until (() => sent || failure != null);

  transport.disconnect (send_id);
  transport.disconnect (error_id);
  assert_true (sent == (failure == null));
  return failure;
}

public static int main (string[] args) {
  Test.init (ref args);

  Test.add_func ("/core/transport/cancel-during-resolution", () => {
    var manager = new UdpTransportManager ();
    foreach (var tcp in new bool[] { false, true }) {
      NetTransport transport = tcp
        ? (NetTransport) new TcpTransport ("127.0.0.1", 27015)
        : (NetTransport) new UdpTransport (manager, "127.0.0.1", 27015);
      transport.data_sent.connect (() => assert_not_reached ());
      transport.resolved.connect (() => assert_not_reached ());
      transport.error.connect (() => assert_not_reached ());
      transport.send ({ 42 });
      transport.cancel ();
      transport.cancel ();
      transport.send ({ 43 });
      var weak_transport = WeakRef (transport);
      transport = null;
      wait_until (() => weak_transport.get () == null);
    }
  });

  Test.add_func ("/core/udp/cancel-keeps-shared-socket", () => {
    try {
      var listener = new Socket (IPV4, DATAGRAM, UDP);
      listener.bind (new InetSocketAddress (new InetAddress.loopback (IPV4), 0), false);
      var port = ((InetSocketAddress) listener.get_local_address ()).get_port ();
      var manager = new UdpTransportManager ();
      manager.local_port = 0;
      var first = new UdpTransport (manager, "127.0.0.1", port);
      var second = new UdpTransport (manager, "127.0.0.1", port);
      assert_no_error (send_probe (first));
      first.cancel ();
      first.data_received.connect (() => assert_not_reached ());
      first.error.connect (() => assert_not_reached ());
      assert_no_error (send_probe (second));
      listener.timeout = 1;
      SocketAddress source;
      var data = new uint8[1];
      listener.receive_from (out source, data);
      bool received = false;
      second.data_received.connect (() => received = true);
      listener.send_to (source, data);
      wait_until (() => received);
      manager.local_port = port;
    } catch (IOError.PERMISSION_DENIED err) {
      Test.skip (err.message);
    } catch (Error err) {
      assert_no_error (err);
    }
  });

  Test.add_func ("/core/tcp/cancel-before-flush", () => {
    try {
      var listener = new Socket (IPV4, STREAM, TCP);
      listener.bind (new InetSocketAddress (new InetAddress.loopback (IPV4), 0), false);
      listener.listen ();
      var port = ((InetSocketAddress) listener.get_local_address ()).get_port ();
      var transport = new TcpTransport ("127.0.0.1", port);
      transport.connected.connect ((sender) => ((NetTransport) sender).cancel ());
      transport.error.connect (() => assert_not_reached ());
      transport.data_sent.connect (() => assert_not_reached ());
      transport.send ({ 42 });
      wait_until (() => transport.cancelled);
      listener.timeout = 1;
      var peer = listener.accept ();
      peer.timeout = 1;
      assert_cmpint ((int) peer.receive (new uint8[1]), EQ, 0);
    } catch (IOError.PERMISSION_DENIED err) {
      Test.skip (err.message);
    } catch (Error err) {
      assert_no_error (err);
    }
  });

  Test.add_func ("/core/udp/local-port-in-use-and-rebind", () => {
    try {
      var listener = new Socket (IPV4, DATAGRAM, UDP);
      listener.bind (new InetSocketAddress (new InetAddress.loopback (IPV4), 0), false);
      var address = (InetSocketAddress) listener.get_local_address ();
      var manager = new UdpTransportManager ();
      manager.local_port = address.get_port ();
      var transport = new UdpTransport (manager, "127.0.0.1", address.get_port ());

      var failure = send_probe (transport);
      assert_true (failure is NetTransportError.LOCAL_PORT_IN_USE);
      assert_true (failure.message.contains (address.port.to_string ()));

      manager.local_port = 0;
      assert_no_error (send_probe (transport));
      listener.timeout = 1;
      var data = new uint8[1];
      SocketAddress source;
      assert_cmpint ((int) listener.receive_from (out source, data), EQ, 1);
      assert_cmpuint (data[0], EQ, 42);

      bool received = false;
      transport.data_received.connect ((reply) => {
        assert_cmpint (reply.length, EQ, 1);
        assert_cmpuint (reply[0], EQ, 42);
        received = true;
      });
      listener.send_to (source, data);
      wait_until (() => received);

      // Rebinding also invalidates any request sent from the old socket.
      assert_no_error (send_probe (transport));
      Error? interrupted = null;
      transport.error.connect ((err) => interrupted = err.copy ());
      manager.local_port = address.get_port ();
      assert_true (interrupted is NetTransportError.LOCAL_PORT_IN_USE);
    } catch (IOError.PERMISSION_DENIED err) {
      Test.skip (err.message);
    } catch (Error err) {
      assert_no_error (err);
    }
  });

  Test.add_func ("/core/udp/no-ipv4-address", () => {
    var transport = new UdpTransport (new UdpTransportManager (), "::1", 27015);
    assert_true (send_probe (transport) is NetTransportError.NO_IPV4);
    assert_false (transport.is_resolved);
  });

  Test.add_func ("/core/tcp/refused-then-connected", () => {
    try {
      var listener = new Socket (IPV4, STREAM, TCP);
      listener.bind (new InetSocketAddress (new InetAddress.loopback (IPV4), 0), false);
      var address = (InetSocketAddress) listener.get_local_address ();
      var transport = new TcpTransport ("127.0.0.1", address.get_port ());
      // Some platforms leave connects to a bound, non-listening socket pending.
      // Close it so the first connection targets an unused loopback port.
      listener.close ();
      Test.message ("Waiting for a refused connection");
      assert_true (send_probe (transport) is IOError.CONNECTION_REFUSED);
      listener = new Socket (IPV4, STREAM, TCP);
      listener.bind (address, false);
      listener.listen ();
      Test.message ("Retrying with a listener on the same port");
      assert_no_error (send_probe (transport));
      listener.timeout = 1;
      var peer = listener.accept ();
      peer.timeout = 1;
      var data = new uint8[2];
      assert_cmpint ((int) peer.receive (data), EQ, 1);
      assert_cmpuint (data[0], EQ, 42);
    } catch (IOError.PERMISSION_DENIED err) {
      Test.skip (err.message);
    } catch (Error err) {
      assert_no_error (err);
    }
  });

  return Test.run ();
}
