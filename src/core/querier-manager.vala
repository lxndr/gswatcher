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

using Gee;

namespace Gsw {

public class QuerierManager : Object {
  public uint update_interval { get; set; default = 5000; }
  public bool paused { get; set; }
  public GameDb game_db { get; construct; }
  public ProtocolRegistry protocol_registry { get; construct; }
  public TransportRegistry transport_registry { get; construct; }

  private uint timer_source;
  private Set<Querier> queriers = new HashSet<Querier> ();

  public QuerierManager (ProtocolRegistry protocol_registry, TransportRegistry transport_registry, GameDb game_db) {
    Object (
      protocol_registry : protocol_registry,
      transport_registry : transport_registry,
      game_db : game_db
    );
  }

  construct {
    notify["update-interval"].connect (update_timer);
    notify["paused"].connect (update_timer);
    update_timer ();
  }

  ~QuerierManager () {
    if (timer_source != 0)
      Source.remove (timer_source);

    foreach (var querier in queriers)
      querier.stop ();
  }

  public Querier create_querier (ServerEndpoint endpoint, string protocol_id) throws Error {
    var desc = protocol_registry.lookup (protocol_id);
    QueryProtocol? protocol = null;
    if (desc != null && desc.feature == QUERY) {
      try {
        protocol = protocol_registry.create (protocol_id) as QueryProtocol;
      } catch (Error err) {
        log (Config.LOG_DOMAIN, LEVEL_DEBUG, "failed to initialize protocol '%s': %s", protocol_id, err.message);
      }
    }

    if (protocol == null || protocol.info == null || protocol.info.feature != QUERY)
      throw new QuerierError.SETUP (_("The %s query protocol is unavailable."), desc?.name ?? protocol_id);

    var transport = transport_registry.create_net_transport (protocol.info.transport, endpoint.host, endpoint.qport);
    if (transport == null)
      throw new QuerierError.SETUP (_("The %s transport is unavailable for the %s query protocol."), protocol.info.transport, protocol.info.name);

    return new Querier (endpoint, protocol, transport, game_db);
  }

  public void register_querier (Querier querier) {
    if (!queriers.add (querier))
      return;

    if (queriers.size == 1)
      update_timer ();
    querier.start ();
  }

  public void unregister_querier (Querier querier) {
    if (queriers.remove (querier) && queriers.is_empty)
      update_timer ();
    querier.stop ();
  }

  private void update_timer () {
    if (timer_source != 0) {
      Source.remove (timer_source);
      timer_source = 0;
      log (Config.LOG_DOMAIN, LEVEL_DEBUG, "update timer stopped");
    }

    if (!paused && queriers.size > 0) {
      timer_source = start_update_timer (this);
      log (Config.LOG_DOMAIN, LEVEL_DEBUG, "update timer started with interval %u ms", update_interval);
    }
  }

  // The polling source must not keep the manager alive after its servers leave.
  private static uint start_update_timer (QuerierManager manager) {
    unowned var owner = manager;
    return Timeout.add (manager.update_interval, () => {
      var current = owner;
      current.update_tick ();
      return Source.CONTINUE;
    });
  }

  private void update_tick () {
    // Wait for all probes of an endpoint to finish before starting a new round.
    var pending_endpoints = new HashSet<ServerEndpoint> ();
    foreach (var querier in queriers) {
      if (querier.pending)
        pending_endpoints.add (querier.endpoint);
    }

    // A synchronous reply can unregister other probes during this round.
    foreach (var querier in queriers.to_array ()) {
      if (pending_endpoints.contains (querier.endpoint))
        continue;

      log (Config.LOG_DOMAIN, LEVEL_DEBUG, "querying %s:%d", querier.endpoint.host, querier.endpoint.qport);
      querier.query ();
    }
  }
}

}
