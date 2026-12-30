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

const uint TIMEOUT_MS = 5000;

public errordomain QuerierError {
  PROCESSING,
  SENDING,
  QUERYING,
  TIMEOUT,
  SETUP,
  RESOLVING,
  INVALID_RESPONSE,
  INCOMPLETE_RESPONSE,
  UNRECOGNIZED_PROTOCOL,
}

public class Querier : Object {
  public ServerEndpoint endpoint { get; construct; }
  public QueryProtocol protocol { get; construct; }
  public NetTransport transport { get; construct; }
  public GameDb game_db { get; construct; }
  public bool online { get; protected set; default = false; }
  public int64 ping { get; protected set; default = -1; }
  public Error? error { get; protected set; }

  internal bool pending { get; private set; }

  private enum State {
    READY,
    RUNNING,
    STOPPED,
  }

  private enum Response {
    NONE,
    INVALID,
    FAILED,
    PARTIAL,
  }

  private Response response;
  private State state;
  private int64 query_time;
  private int64 first_reply_ms;
  private uint timeout_id;
  private string? game_id;
  private bool plist_fields_resolved;

  public signal void address_resolve (string address);
  public signal void details_update (Gee.Map<string, string> details);
  public signal void sinfo_update (ServerInfo sinfo);
  public signal void plist_fields_update (Gee.List<PlayerField> plist_fields);
  public signal void plist_update (Gee.ArrayList<Player> plist);

  public Querier (ServerEndpoint endpoint, QueryProtocol protocol, NetTransport transport, GameDb game_db) {
    Object (
      endpoint : endpoint,
      protocol : protocol,
      transport : transport,
      game_db : game_db
    );
  }

  ~Querier () {
    stop ();
  }

  public void start () {
    if (state != State.READY)
      return;

    state = State.RUNNING;
    protocol.data_send.connect (send_data);
    protocol.sinfo_update.connect (on_sinfo_updated);
    protocol.plist_update.connect (on_plist_updated);

    transport.resolved.connect (on_address_resolved);
    transport.data_sent.connect (on_data_sent);
    transport.data_received.connect (on_data_received);
    transport.error.connect (on_transport_error);

    // Disconnect a waiting probe immediately when detection or monitoring stops.
    if (game_db.loaded)
      query ();
    else
      game_db.notify["loaded"].connect (on_game_db_loaded);
  }

  private void on_game_db_loaded () {
    game_db.notify["loaded"].disconnect (on_game_db_loaded);
    query ();
  }

  // A stopped session is never reused, even if a caller retains the querier.
  public void stop () {
    if (state == State.STOPPED)
      return;

    if (state == State.RUNNING) {
      game_db.notify["loaded"].disconnect (on_game_db_loaded);
      protocol.data_send.disconnect (send_data);
      protocol.sinfo_update.disconnect (on_sinfo_updated);
      protocol.plist_update.disconnect (on_plist_updated);
      transport.resolved.disconnect (on_address_resolved);
      transport.data_sent.disconnect (on_data_sent);
      transport.data_received.disconnect (on_data_received);
      transport.error.disconnect (on_transport_error);
    }

    state = State.STOPPED;
    stop_timeout_timer ();
    protocol.cancel ();
    transport.cancel ();
    pending = false;
  }

  public void query () {
    if (state != State.RUNNING || !game_db.loaded || pending)
      return;

    response = Response.NONE;
    first_reply_ms = -1;
    pending = true;
    if (state != State.RUNNING)
      return;

    try {
      protocol.query ();
    } catch (Error err) {
      log (Config.LOG_DOMAIN, LEVEL_DEBUG, "Failed to prepare %s query: %s", protocol.info.id, err.message);
      fail (new QuerierError.QUERYING (_("Could not prepare a %s query for this server."), protocol.info.name));
    }
  }

  private void send_data (uint8[] data) {
    transport.send (data);
  }

  private void on_data_sent () {
    // Challenge responses and player requests must not restart the deadline.
    if (!pending || timeout_id != 0)
      return;

    query_time = get_monotonic_time ();
    timeout_id = start_timeout_timer (this);
  }

  // Avoid capturing a strong reference to a discarded detection probe.
  // The querier removes its source on destruction.
  private static uint start_timeout_timer (Querier querier) {
    unowned var owner = querier;
    return Timeout.add (TIMEOUT_MS, () => {
      var current = owner;
      return current.on_timeout ();
    });
  }

  private void on_address_resolved (string address) {
    address_resolve (address);
  }

  private void on_transport_error (Error err) {
    if (!pending)
      return;

    log (Config.LOG_DOMAIN, LEVEL_DEBUG, "Failed to query %s:%u: %s", endpoint.host, endpoint.qport, err.message);
    fail (describe_transport_error (err));
  }

  private Error describe_transport_error (Error err) {
    if (err is NetTransportError.NO_IPV4)
      return new QuerierError.RESOLVING ("%s", err.message);
    if (err is ResolverError.NOT_FOUND || err is IOError.HOST_NOT_FOUND)
      return new QuerierError.RESOLVING (_("Could not resolve “%s”. Check the server address."), endpoint.host);
    if (err is ResolverError.TEMPORARY_FAILURE)
      return new QuerierError.RESOLVING (_("Could not resolve “%s”. The DNS service is temporarily unavailable."), endpoint.host);
    if (err is ResolverError)
      return new QuerierError.RESOLVING (_("Could not resolve “%s”. %s"), endpoint.host, err.message);

    if (err is NetTransportError)
      return new QuerierError.SENDING ("%s", err.message);
    if (err is IOError.NETWORK_UNREACHABLE)
      return new QuerierError.SENDING (_("The network is unreachable. Check your network connection."));
    if (err is IOError.HOST_UNREACHABLE)
      return new QuerierError.SENDING (_("Could not reach %s."), endpoint.host);
    if (err is IOError.CONNECTION_REFUSED)
      return new QuerierError.SENDING (_("Connection to %s:%u was refused."), endpoint.host, endpoint.qport);
    if (err is IOError.PERMISSION_DENIED)
      return new QuerierError.SENDING (_("Permission to send a query to %s:%u was denied."), endpoint.host, endpoint.qport);

    return new QuerierError.SENDING (_("Could not query %s:%u. %s"), endpoint.host, endpoint.qport, err.message);
  }

  private void on_data_received (uint8[] data) {
    // A protocol can still be fetching the player list after server info.
    if (timeout_id == 0 && (!online || pending || error != null))
      return;

    var elapsed = (get_monotonic_time () - query_time) / 1000;
    try {
      protocol.process_response (data);
      if (pending && response != Response.PARTIAL) {
        response = Response.PARTIAL;
        first_reply_ms = elapsed;
      }
    } catch (Error err) {
      // Every probe sees the same datagrams during protocol detection.
      // A later packet may still complete this query.
      if (err is ProtocolError.INVALID_RESPONSE) {
        if (response == Response.NONE)
          response = Response.INVALID;
      } else {
        log (Config.LOG_DOMAIN, LEVEL_DEBUG, "Failed to process %s response: %s", protocol.info.id, err.message);
        response = Response.FAILED;
      }
    }
  }

  private void on_sinfo_updated (ServerDetails details, ServerInfo sinfo) {
    if (!pending || timeout_id == 0)
      return;

    stop_timeout_timer ();
    ping = first_reply_ms >= 0 ? first_reply_ms : (get_monotonic_time () - query_time) / 1000;
    error = null;
    game_db.resolve (protocol.info.id, sinfo, details);

    if (game_id == null)
      game_id = sinfo.game_id;

    details_update (details);
    sinfo_update (sinfo);
    online = true;
    pending = false;
  }

  private void on_plist_updated (Gee.List<PlayerField> default_pfields, Gee.ArrayList<Player> plist) {
    if (!plist_fields_resolved) {
      var game_pfields = game_db.get_plist_fields (game_id);
      var new_pfields = (game_pfields != null && game_pfields.size > 0) ? game_pfields : default_pfields;
      plist_fields_update (new_pfields);
      plist_fields_resolved = true;
    }

    plist_update (plist);
  }

  private void fail (Error err) {
    stop_timeout_timer ();
    error = err;
    ping = -1;
    if (err is QuerierError.TIMEOUT)
      online = false;
    pending = false;
  }

  private bool on_timeout () {
    timeout_id = 0;
    switch (response) {
      case Response.NONE:
        fail (new QuerierError.TIMEOUT (_("No response from %s:%u within %u seconds."), endpoint.host, endpoint.qport, TIMEOUT_MS / 1000));
        break;
      case Response.INVALID:
        fail (new QuerierError.INVALID_RESPONSE (_("The server returned an invalid %s response."), protocol.info.name));
        break;
      case Response.PARTIAL:
        fail (new QuerierError.INCOMPLETE_RESPONSE (_("The server replied, but its response was incomplete.")));
        break;
      case Response.FAILED:
        fail (new QuerierError.PROCESSING (_("Could not process the server response using the %s protocol."), protocol.info.name));
        break;
    }
    return Source.REMOVE;
  }

  private void stop_timeout_timer () {
    if (timeout_id > 0) {
      Source.remove (timeout_id);
      timeout_id = 0;
    }
  }
}

}
