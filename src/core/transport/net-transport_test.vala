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
      // A bound socket refuses connections until it starts listening.
      assert_true (send_probe (transport) is IOError.CONNECTION_REFUSED);
      listener.listen ();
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
