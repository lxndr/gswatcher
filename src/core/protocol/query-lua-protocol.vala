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

public class QueryLuaProtocol : LuaProtocol, QueryProtocol {
  public QueryLuaProtocol (string script_path) throws Error {
    Object (script_path : script_path);
    init ();
  }

  private static int lua_sinfo (LuaEx vm) {
    vm.check_type (1, Lua.Type.TABLE);
    ((QueryLuaProtocol) get_this_pointer (vm)).enqueue_sinfo ();
    return 0;
  }

  private void enqueue_sinfo () {
    var details = new ServerDetails ();
    vm.extract_object_to_map (1, details);

    var sinfo = new ServerInfo ();

    enqueue_callback (() => sinfo_update (details, sinfo));
  }

  private static int lua_plist (LuaEx vm) {
    vm.check_type (1, Lua.Type.TABLE);
    vm.check_type (2, Lua.Type.TABLE);
    ((QueryLuaProtocol) get_this_pointer (vm)).enqueue_plist ();
    return 0;
  }

  private void enqueue_plist () {
    var pfields = new Gee.ArrayList<PlayerField> ();
    var players = new Gee.ArrayList<Player> ();

    vm.extract_array (1, () => {
      var field = new PlayerField ();
      vm.extract_object_to_gobject (-1, field);
      pfields.add (field);
    });

    vm.extract_array (2, () => {
      var player = new Player ();
      vm.extract_object_to_map (-1, player);
      players.add (player);
    });

    enqueue_callback (() => plist_update (pfields, players));
  }

  protected override void register_globals () {
    base.register_globals ();

    Lua.Reg[] funcs = {
      { "sinfo", (Lua.CFunction) lua_sinfo },
      { "plist", (Lua.CFunction) lua_plist },
      { null },
    };

    register_gsw_functions (funcs);
  }

  public void query () throws Error {
    check_active ();
    send_queued = false;
    new GlobalRoutine (vm, "query")
      .exec ();

    // Without an outgoing packet the response timer would never start.
    if (!send_queued)
      throw new LuaError.RUNTIME_ERROR ("query() did not call gsw.send()");
  }

  public override void process_response (uint8[] data) throws Error {
    check_active ();
    try {
      new GlobalRoutine (vm, "process")
        .push_buffer (data)
        .exec ();
    } catch (LuaError err) {
      if (err.code == LuaError.RUNTIME_ERROR && err.message.index_of ("invalid response:") >= 0) {
        throw new ProtocolError.INVALID_RESPONSE (err.message);
      }

      throw err;
    }
  }
}

}
