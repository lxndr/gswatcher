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

private static Gtk.TextTagTable console_log_buffer_tag_table;

public class Server : Object {
  public QuerierManager querier_manager { get; construct; }
  public ProtocolRegistry protocol_registry { get; construct; }
  public TransportRegistry transport_registry { get; construct; }
  public GameDb game_db { get; construct; }
  public GeoLocationResolver location_resolver { get; construct; }

  private bool active;
  private bool retired;
  private Gee.List<Querier> tmp_queriers = new Gee.ArrayList<Querier> ();

  public ServerEndpoint endpoint { get; construct set; }
  public string? ip_address { get; protected set; }
  public string? country_code { get; protected set; }
  public string? location { get; protected set; }
  public string? protocol_id { get; protected set; }

  // query
  private Querier? querier;
  private Gee.List<Binding> querier_bindings = new Gee.ArrayList<Binding> ();
  public bool online { get; protected set; default = false; }
  public Error? error { get; internal set; }
  public int64 ping { get; protected set; default = -1; }
  public ServerDetailsList details { get; construct set; }
  public ServerInfo sinfo { get; construct set; }
  public PlayerList plist { get; construct set; }
  public ListStore? plist_fields { get; construct set; }

  // remote console
  public uint16 console_port { get; set; default = 0; }
  public string console_password { get; set; default = ""; }
  public bool is_console_supported { get; private set; default = false; }
  private string? console_protocol;
  private ConsoleClient? _console_client;
  public Gtk.TextBuffer? console_log_buffer { get; private set; }
  public Gee.ArrayList<string> console_command_history { get; set; default = new Gee.ArrayList<string> (); }

  // notifications
  public bool notify_server_online { get; set; default = false; }
  public bool notify_server_offline { get; set; default = false; }
  public bool notify_player_slot_available { get; set; default = false; }

  public bool favorite { get; set; default = false; }

  class construct {
    console_log_buffer_tag_table = new Gtk.TextTagTable ();

    var inf_tag = new Gtk.TextTag ("inf");
    inf_tag.foreground = "dark gray";
    console_log_buffer_tag_table.add (inf_tag);

    var cmd_tag = new Gtk.TextTag ("cmd");
    cmd_tag.foreground = "dark green";
    console_log_buffer_tag_table.add (cmd_tag);

    var err_tag = new Gtk.TextTag ("err");
    err_tag.foreground = "dark red";
    console_log_buffer_tag_table.add (err_tag);
  }

  construct {
    details = new ServerDetailsList ();
    sinfo = new ServerInfo ();
    sinfo.notify["game-id"].connect(setup_console_feature);
    plist = new PlayerList ();
    plist_fields = new ListStore (typeof (PlayerField));
    notify["console-port"].connect(on_console_options_changed);
    notify["console-password"].connect(on_console_options_changed);
  }

  public Server (ServerEndpoint endpoint, QuerierManager querier_manager, ProtocolRegistry protocol_registry, TransportRegistry transport_registry, GameDb game_db, GeoLocationResolver location_resolver) {
    Object (
      endpoint : endpoint,
      querier_manager : querier_manager,
      protocol_registry : protocol_registry,
      transport_registry : transport_registry,
      game_db : game_db,
      location_resolver : location_resolver
    );
  }

  ~Server () {
    deactivate ();
    sinfo.notify["game-id"].disconnect(setup_console_feature);
    notify["console-port"].disconnect(on_console_options_changed);
    notify["console-password"].disconnect(on_console_options_changed);
  }

  private void use_querier (Querier selected) {
    querier = selected;
    freeze_notify ();
    querier_bindings.add_all_array ({
      selected.bind_property ("ping", this, "ping", DEFAULT | SYNC_CREATE),
      selected.bind_property ("error", this, "error", DEFAULT | SYNC_CREATE),
      selected.bind_property ("online", this, "online", DEFAULT),
    });
    thaw_notify ();
  }

  public void activate () {
    if (active || retired || !endpoint.valid)
      return;

    active = true;
    setup_console_feature ();
    if (!active)
      return;

    Error? setup_error = null;
    if (protocol_id != null && protocol_id.length > 0) {
      try {
        var saved = setup_querier (endpoint, protocol_id);
        use_querier (saved);
        if (querier == saved)
          querier_manager.register_querier (saved);
        return;
      } catch (Error err) {
        log (Config.LOG_DOMAIN, LEVEL_DEBUG, "could not use saved protocol '%s': %s", protocol_id, err.message);
        setup_error = err;
      }
    }

    // Keep the saved protocol until an alternative produces valid server info.
    foreach (var protocol_desc in protocol_registry.list_by_feature (QUERY)) {
      if (protocol_desc.id == protocol_id)
        continue;

      try {
        var probe = setup_querier (endpoint, protocol_desc.id);
        probe.notify["pending"].connect (update_detection_error);
        tmp_queriers.add (probe);
      } catch (Error err) {
        log (Config.LOG_DOMAIN, LEVEL_DEBUG, "could not probe protocol '%s': %s", protocol_desc.id, err.message);
        if (setup_error == null)
          setup_error = err;
      }
    }

    if (tmp_queriers.is_empty) {
      error = setup_error ?? new QuerierError.SETUP (_("No query protocols are available."));
      return;
    }

    // Install every probe before the first one can report a result.
    foreach (var probe in tmp_queriers.to_array ()) {
      if (!active || querier != null)
        break;
      querier_manager.register_querier (probe);
    }
  }

  public void deactivate () {
    if (!active)
      return;

    active = false;
    console_client = null;
    stop_probes ();
    if (querier != null) {
      foreach (var binding in querier_bindings)
        binding.unbind ();
      querier_bindings.clear ();
      stop_querier (querier);
      querier = null;
    }
  }

  // Removal is final for this instance, even if deleting its settings needs a retry.
  internal void retire () {
    retired = true;
    deactivate ();
  }

  private void stop_probes (Querier? selected = null) {
    foreach (var probe in tmp_queriers) {
      probe.notify["pending"].disconnect (update_detection_error);
      if (probe != selected)
        stop_querier (probe);
    }
    tmp_queriers.clear ();
  }

  private void stop_querier (Querier target) {
    target.address_resolve.disconnect (on_address_resolve);
    target.sinfo_update.disconnect (on_sinfo_update);
    target.details_update.disconnect (on_details_update);
    target.plist_fields_update.disconnect (on_plist_fields_updated);
    target.plist_update.disconnect (on_plist_update);
    querier_manager.unregister_querier (target);
  }

  private void update_detection_error () {
    unowned Error? incomplete = null;
    unowned Error? timeout = null;
    unowned Error? network = null;
    bool unrecognized = false;

    foreach (var probe in tmp_queriers) {
      unowned Error? failure = probe.error;
      if (probe.pending || failure == null)
        return;

      if (failure is QuerierError.INCOMPLETE_RESPONSE)
        incomplete = failure;
      else if (failure is QuerierError.INVALID_RESPONSE || failure is QuerierError.PROCESSING)
        unrecognized = true;
      else if (failure is QuerierError.TIMEOUT)
        timeout = failure;
      else if (failure is QuerierError.RESOLVING || failure is QuerierError.SENDING)
        network = failure;
    }

    // An actual reply takes precedence over silence from other probes.
    if (incomplete != null)
      error = incomplete;
    else if (unrecognized)
      error = new QuerierError.UNRECOGNIZED_PROTOCOL (_("The server replied, but none of the supported protocols recognized its response."));
    else
      error = timeout ?? network ?? tmp_queriers[0].error;
  }

  private Querier setup_querier (ServerEndpoint endpoint, string protocol_id) throws Error {
    var querier = querier_manager.create_querier (endpoint, protocol_id);
    querier.address_resolve.connect(on_address_resolve);
    querier.sinfo_update.connect (on_sinfo_update);
    querier.details_update.connect (on_details_update);
    querier.plist_fields_update.connect (on_plist_fields_updated);
    querier.plist_update.connect (on_plist_update);
    return querier;
  }

  private void on_address_resolve (string address) {
    ip_address = address;

    var code = location_resolver.country_code_by_ip (address);
    country_code = (code == null || code.length == 0) ? null : code;

    var loc = location_resolver.location_by_ip (address);
    location = (loc == null || loc.length == 0) ? null : loc;
  }

  private void on_details_update (Gee.Map<string, string> details) {
    this.details.apply (details);
  }

  private void on_sinfo_update (Querier querier, ServerInfo sinfo) {
    this.sinfo.game_id = sinfo.game_id;
    this.sinfo.game_name = sinfo.game_name;
    this.sinfo.game_mode = sinfo.game_mode;
    this.sinfo.server_name = sinfo.server_name;
    this.sinfo.server_name_markup = sinfo.server_name_markup;
    this.sinfo.server_type = sinfo.server_type;
    this.sinfo.server_os = sinfo.server_os;
    this.sinfo.game_version = sinfo.game_version;
    this.sinfo.map = sinfo.map;
    this.sinfo.num_players = sinfo.num_players;
    this.sinfo.max_players = sinfo.max_players;
    this.sinfo.private = sinfo.private;
    this.sinfo.secure = sinfo.secure;

    if (tmp_queriers.contains (querier)) {
      stop_probes (querier);
      use_querier (querier);
      if (this.querier == querier)
        protocol_id = querier.protocol.info.id;
    }
  }

  private void on_plist_fields_updated (Gee.List<PlayerField> plist_fields) {
    this.plist_fields.remove_all ();

    foreach (var field in plist_fields)
      this.plist_fields.append (field);
  }

  private void on_plist_update (Gee.ArrayList<Player> plist) {
    this.plist.apply (plist);
  }

  /*
   * Remote console
   */

  public ConsoleClient? console_client {
    get {
      return _console_client;
    }

    private set {
      if (_console_client == value)
        return;

      bool interrupted = false;
      if (_console_client != null) {
        interrupted = _console_client.awaiting_reply;
        console_client.connected.disconnect (on_console_connected);
        console_client.authenticated.disconnect (on_console_authenticated);
        console_client.disconnected.disconnect (on_console_disconnected);
        console_client.response_received.disconnect (on_console_response_received);
        console_client.error_occurred.disconnect (on_console_error_occurred);
        console_client.close ();
      }

      _console_client = value;

      if (interrupted && console_log_buffer != null)
        log_to_console (_("The connection closed before a reply. Check whether the command ran before trying again."), "err");

      if (_console_client != null) {
        console_client.connected.connect (on_console_connected);
        console_client.authenticated.connect (on_console_authenticated);
        console_client.disconnected.connect (on_console_disconnected);
        console_client.response_received.connect (on_console_response_received);
        console_client.error_occurred.connect (on_console_error_occurred);
      }
    }
  }

  private void setup_console_feature () {
    if (!active)
      return;

    var game_id = sinfo.game_id;

    var protocol = (game_id != null && game_id.length > 0)
      ? game_db.get_feature_protocol (game_id, CONSOLE)
      : null;

    if (protocol != console_protocol) {
      console_client = null;
      console_protocol = protocol;
    }

    if (console_protocol == null) {
      is_console_supported = false;
      console_log_buffer = null;
    } else {
      if (console_port <= 1024)
        console_port = endpoint.gport;
      if (console_log_buffer == null)
        console_log_buffer = new Gtk.TextBuffer (console_log_buffer_tag_table);
      is_console_supported = true;
    }
  }

  private void setup_console_client () {
    try {
      var proto = protocol_registry.create (console_protocol) as ConsoleProtocol;
      if (proto == null)
        return;

      var transport = transport_registry.create_net_transport (proto.info.transport, endpoint.host, console_port);

      if (transport == null)
        return;

      console_client = new ConsoleClient (endpoint.host, console_port, console_password, proto, transport);
    } catch (Error err) {
      log (Config.LOG_DOMAIN, LEVEL_ERROR, "failed to create protocol '%s': %s", console_protocol, err.message);
    }
  }

  private void on_console_connected () {
    log_to_console (_("Connected"), "inf");
  }

  private void on_console_disconnected () {
    log_to_console (_("Disconnected"), "inf");
    console_client = null;
  }

  private void on_console_authenticated () {
    log_to_console (_("Authenticated"), "inf");
  }

  private void on_console_response_received (string response) {
    log_to_console (response);
  }

  private void on_console_error_occurred (Error err) {
    if (err is ConsoleError.AUTH_FAILED)
      log_to_console ("Authentication failed.", "err");
    else
      log_to_console (err.message, "err");

    console_client = null;
  }

  private void on_console_options_changed () {
    console_client = null;
  }

  private void log_to_console (string msg, string? text_tag = null) ensures (console_log_buffer != null) {
    Gtk.TextIter iter;
    console_log_buffer.get_end_iter (out iter);
    console_log_buffer.insert_with_tags_by_name (ref iter, msg, -1, text_tag);
    console_log_buffer.insert (ref iter, "\n", -1);
  }

  public void send_console_command (string cmd) {
    if (!active || !is_console_supported)
      return;

    if (console_client == null)
      setup_console_client ();

    if (console_client == null)
      return;

    var client = console_client;
    log_to_console (cmd, "cmd");
    client.exec_command (cmd);

    console_command_history.remove (cmd);
    console_command_history.add (cmd);

    if (console_command_history.size > 50)
      console_command_history.remove_at (0);

    notify_property ("console-command-history");
  }
}

}
