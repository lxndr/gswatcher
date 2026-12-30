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

class TcpTransport : NetTransport {
  private Socket? socket;
  private SocketSource? socket_source;
  private ByteArray output_buffer = new ByteArray ();

  public TcpTransport (string host, uint16 port) {
    Object (host : host, port : port);
  }

  ~TcpTransport () {
    cancel ();
  }

  public override void cancel () {
    if (cancelled)
      return;

    base.cancel ();
    close_socket ();
  }

  private void resolve_address () {
    resolve.begin ((obj, res) => {
      try {
        resolve.end (res);
        if (!cancelled)
          flush ();
      } catch (Error err) {
        if (!cancelled)
          on_error (err);
      }
    });
  }

  private void open_socket () {
    try {
      socket = new Socket (IPV4, STREAM, DEFAULT);
      socket.blocking = false;
      setup_socket_source (OUT);

      try {
        socket.connect (saddr, cancellable);
      } catch (IOError err) {
        if (err.code != IOError.PENDING)
          throw err;
      }
    } catch (Error err) {
      on_error (err);
    }
  }

  private void close_socket () {
    try {
      if (socket_source != null)
        socket_source.destroy ();

      if (socket != null)
        socket.close ();
    } catch (Error err) {
      log (Config.LOG_DOMAIN, LEVEL_WARNING, "%s", err.message);
    } finally {
      socket_source = null;
      socket = null;
      output_buffer.set_size (0);
    }
  }

  private void setup_socket_source (IOCondition condition) {
    if (socket_source != null)
      socket_source.destroy ();

    socket_source = watch_socket (this, condition);
  }

  // Keep this helper static so the callback can't implicitly capture this.
  // The transport owns the source, so the callback uses an unowned reference
  // back to the transport to avoid a cycle that would prevent socket cleanup.
  private static SocketSource watch_socket (TcpTransport transport, IOCondition condition) {
    unowned var owner = transport;
    var source = transport.socket.create_source (condition, transport.cancellable);
    source.set_callback ((sock, cond) => {
      // A signal handler can close the session and drop its last reference.
      var current = owner;
      return current.on_socket_event (sock, cond, condition == OUT);
    });
    source.attach ();
    return source;
  }

  private void send_pending_data () {
    try {
      var written = socket.send (output_buffer.data, cancellable);
      if (written != output_buffer.len)
        throw new IOError.FAILED ("incomplete TCP write");

      output_buffer.set_size (0);
      data_sent ();
    } catch (Error err) {
      on_error (err);
    }
  }

  public override void send (uint8[] data) {
    if (cancelled)
      return;

    output_buffer.append (data);
    flush ();
  }

  private void flush () {
    if (output_buffer.len > 0) {
      if (!is_resolved) {
        resolve_address ();
      } else if (socket == null) {
        open_socket ();
      } else {
        send_pending_data ();
      }
    }
  }

  private bool on_socket_event (Socket socket, IOCondition cond, bool connecting) {
    if (cancelled)
      return Source.REMOVE;

    try {
      // A refused connection can report OUT, HUP and ERR together.
      // Read the socket's actual error before falling back to a generic one.
      if (connecting) {
        if (socket.check_connect_result ()) {
          connected ();
          if (cancelled)
            return Source.REMOVE;

          setup_socket_source (IN);
          flush ();
          return Source.REMOVE;
        }
      }

      if (HUP in cond)
        throw new IOError.FAILED ("socket has hung up");

      if (ERR in cond)
        throw new IOError.FAILED ("socket error has occurred");

      if (IN in cond) {
        var size = socket.get_available_bytes ();

        if (size > 0) {
          var data = new uint8[size];
          socket.receive (data, cancellable);
          data_received (data);
        } else {
          close_socket ();
          disconnected ();
        }
      }

      return Source.CONTINUE;
    } catch (Error err) {
      on_error (err);
      return Source.REMOVE;
    }
  }

  private void on_error (Error err) {
    close_socket ();
    error (err);
  }
}

}
