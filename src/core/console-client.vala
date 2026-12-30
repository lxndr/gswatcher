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

errordomain ConsoleError {
  SENDING,
  PROCESSING,
  AUTH_FAILED,
  TIMEOUT,
}

public class ConsoleClient : Object {
  public string host { get; construct; }
  public uint16 port { get; construct; }
  public string password { get; construct; }
  public ConsoleProtocol protocol { get; construct; }
  public NetTransport transport { get; construct; }

  private uint timeout_id;
  private bool closed;
  internal bool awaiting_reply { get; private set; }

  public signal void connected ();
  public signal void disconnected ();
  public signal void authenticated ();
  public signal void response_received (string response);
  public signal void error_occurred (Error error);

  construct {
    protocol.data_send.connect (send_data);
    protocol.response.connect (on_response);

    transport.connected.connect (on_connected);
    transport.authenticated.connect (on_authenticated);
    transport.disconnected.connect (on_disconnected);
    transport.data_sent.connect (on_data_sent);
    transport.data_received.connect (on_data_received);
    transport.error.connect (on_error);
  }

  public ConsoleClient (string host, uint16 port, string password, ConsoleProtocol protocol, NetTransport transport) {
    Object (
      host : host,
      port : port,
      password : password,
      protocol : protocol,
      transport : transport
    );
  }

  ~ConsoleClient () {
    close ();
  }

  public void close () {
    if (closed)
      return;

    closed = true;
    stop_timeout_timer ();
    protocol.data_send.disconnect (send_data);
    protocol.response.disconnect (on_response);
    transport.connected.disconnect (on_connected);
    transport.authenticated.disconnect (on_authenticated);
    transport.disconnected.disconnect (on_disconnected);
    transport.data_sent.disconnect (on_data_sent);
    transport.data_received.disconnect (on_data_received);
    transport.error.disconnect (on_error);
    protocol.cancel ();
    transport.cancel ();
  }

  public void exec_command (string command) {
    if (closed)
      return;

    try {
      var options = new Gee.HashMap<string, string> ();
      options.set ("password", password);
      start_timeout_timer ();
      protocol.send_command (command, options);
    } catch (Error err) {
      on_error (new ConsoleError.PROCESSING ("failed to send command: %s", err.message));
    }
  }

  private void send_data (uint8[] data) {
    transport.send (data);
  }

  private void on_data_sent () {
    awaiting_reply = true;
  }

  private void on_data_received (uint8[] data) {
    try {
      protocol.process_response (data);
    } catch (Error err) {
      if (err is ProtocolError.AUTH_FAILED)
        on_error (new ConsoleError.AUTH_FAILED ("authentication failed"));
      else
        on_error (new ConsoleError.PROCESSING ("failed to process data from %s:%u: %s", transport.host, transport.port, err.message));
    }
  }

  private void on_connected () {
    connected ();
  }

  private void on_authenticated () {
    authenticated ();
  }

  private void on_disconnected () {
    close ();
    disconnected ();
  }

  private void on_response (string response) {
    awaiting_reply = false;
    stop_timeout_timer ();
    response_received (response);
  }

  private void on_error (Error err) {
    if (closed)
      return;

    if (err is ConsoleError.AUTH_FAILED)
      awaiting_reply = false;

    close ();
    error_occurred (err);
  }

  private void start_timeout_timer () {
    stop_timeout_timer ();

    timeout_id = Timeout.add (TIMEOUT_MS, () => {
      timeout_id = 0;
      on_error (new ConsoleError.TIMEOUT ("failed to query %s:%d: %s", transport.host, transport.port, "failed to receive a response in reasonable amount of time"));
      return Source.REMOVE;
    });
  }

  private void stop_timeout_timer () {
    if (timeout_id > 0) {
      Source.remove (timeout_id);
      timeout_id = 0;
    }
  }
}

}
