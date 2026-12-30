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

/**
 * An observable list of game servers. The application starts monitoring once
 * protocols and game definitions are ready and saved settings are restored.
 */
public class ServerList : Object, ListModel {
  public QuerierManager querier_manager { get; construct; }
  public ProtocolRegistry protocol_registry { get; construct; }
  public TransportRegistry transport_registry { get; construct; }
  public GameDb game_db { get; construct; }
  public GeoLocationResolver location_resolver { get; construct; }

  private Gee.List<Server> _list = new Gee.ArrayList<Server> ();
  private bool monitoring;

  public ServerList (QuerierManager querier_manager, ProtocolRegistry protocol_registry, TransportRegistry transport_registry, GameDb game_db, GeoLocationResolver location_resolver) {
    Object (
      querier_manager : querier_manager,
      protocol_registry : protocol_registry,
      transport_registry : transport_registry,
      game_db : game_db,
      location_resolver : location_resolver
    );
  }

  /**
   * A signal emitted when a server is added to the list.
   */
  public signal void added (Server server);

  public signal void addition_failed (string address, Error error);

  /**
   * A signal emitted when a server is removed from the list.
   */
  public signal void removed (Server server);

  /** The row stays stopped. Calling remove() again retries the deletion. */
  public signal void removal_failed (Server server, Error error);

  /** A non-null saved ID identifies an existing entry being restored. */
  protected virtual void prepare_server (Server server, string? saved_id) throws Error {}

  /** Detach settings and delete the saved entry after all activity has stopped. */
  protected virtual void release_server (Server server) throws Error {}

  /** Activate current servers and automatically start subsequent additions. */
  public void start_monitoring () {
    if (monitoring)
      return;

    monitoring = true;
    foreach (var server in _list.to_array ()) {
      if (!monitoring)
        break;
      server.activate ();
    }
  }

  /** Stop network activity without removing rows or changing saved membership. */
  public void stop_monitoring () {
    if (!monitoring)
      return;

    monitoring = false;
    foreach (var server in _list.to_array ()) {
      if (monitoring)
        break;
      server.deactivate ();
    }
  }

  ~ServerList () {
    stop_monitoring ();
  }

  /**
   * Gets the server at the specified index.
   *
   * @param index The index of the server to retrieve.
   * @return The server at the specified index.
   */
  public new Server @get (int index) {
    return _list[index];
  }

  /**
   * Returns an iterator over the servers in the list.
   *
   * @return An iterator over the servers in the list.
   */
  public Gee.Iterator<Server> iterator () {
    return _list.iterator ();
  }

  public bool contains (Server server) {
    return _list.contains (server);
  }

  /**
   * Adds a server with the specified address to the list.
   *
   * If a server with the same address already exists, it will be returned instead of adding a new one.
   * The `added` and `items_changed` signals will be emitted if a new server is added to the list.
   *
   * @param address The address of the server to add.
   * @return The added or existing server, or null if validation or persistence failed.
   */
  public Server? add (string address) {
    return insert (address, false);
  }

  protected Server? restore (string address) {
    return insert (address, true);
  }

  private Server? insert (string address, bool restoring) {
    var endpoint = new ServerEndpoint (address);
    if (!endpoint.valid) {
      if (!restoring) {
        var message = _("Enter a server as host:port or host:port:query-port. Ports must be between 1 and 65535.");
        addition_failed (address, new IOError.INVALID_ARGUMENT ("%s", message));
      }
      return null;
    }

    var existing_server = find_by_endpoint (endpoint);
    if (existing_server != null)
      return existing_server;

    var server = new Server (endpoint, querier_manager, protocol_registry, transport_registry, game_db, location_resolver);
    try {
      prepare_server (server, restoring ? address : null);
    } catch (Error err) {
      addition_failed (address, err);
      return null;
    }

    _list.add (server);
    items_changed (_list.size - 1, 0, 1);
    if (contains (server))
      added (server);
    if (monitoring)
      server.activate ();
    return server;
  }

  /**
   * Removes the specified server from the list.
   *
   * If the server is found and removed, the `removed` and `items_changed` signals will be emitted.
   *
   * @param server The server to remove.
   */
  public void remove (Server server) {
    if (!contains (server))
      return;

    // Closing a console can run observers that remove or replace this row.
    server.retire ();
    if (!contains (server))
      return;

    try {
      release_server (server);
    } catch (Error err) {
      // Keep the stopped row so the user can retry the same removal.
      server.error = err;
      removal_failed (server, err);
      return;
    }

    var idx = _list.index_of (server);

    if (idx > -1) {
      _list.remove_at (idx);
      items_changed (idx, 1, 0);
      removed (server);
    }
  }

  /**
   * Finds a server in the list by its address.
   *
   * @param address The server address to search for.
   * @return The server with the specified address, or `null` if no such server exists.
   */
  public Server? find_by_address (string address) {
    var endpoint = new ServerEndpoint (address);
    return endpoint.valid ? find_by_endpoint (endpoint) : null;
  }

  private Server? find_by_endpoint (ServerEndpoint endpoint) {
    return _list.first_match (server => server.endpoint.matches (endpoint));
  }

  /**
   * Checks if a server with the specified address exists in the list.
   *
   * @param address The server address to check for.
   * @return `true` if a server with the specified address exists, `false` otherwise.
   */
  public bool exists (string address) {
    return find_by_address (address) != null;
  }

  /*
   * ListModel implementation
   */

  public Object? get_item (uint position) {
    if (position >= _list.size) {
      return null;
    }

    return _list[(int) position];
  }

  public Type get_item_type () {
    return _list.element_type;
  }

  public uint get_n_items () {
    return _list.size;
  }
}

}
