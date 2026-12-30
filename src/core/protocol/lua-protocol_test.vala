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

private int script_count = 0;

public static int main (string[] args) {
  Environment.set_variable ("GSW_PROTOCOLS_DIR", "../data/protocols", true);

  Test.init (ref args, "isolate_dirs");

  Test.add_func ("/core/protocol/query/cancel_pending_callbacks", () => {
    string? path = null;
    try {
      path = write_protocol_script ("""
        function query()
          gsw.send("first")
          gsw.sinfo({})
          gsw.send("second")
        end
      """);
      var protocol = new QueryLuaProtocol (path);
      uint sends = 0;
      protocol.data_send.connect ((sender, data) => {
        sends++;
        sender.cancel ();
      });
      protocol.sinfo_update.connect (() => assert_not_reached ());
      protocol.query ();
      while (MainContext.default ().iteration (false)) {}
      assert_cmpuint (sends, EQ, 1);
      protocol.cancel ();
      assert_released ((owned) protocol);
    } catch (Error err) {
      assert_no_error (err);
    } finally {
      if (path != null)
        FileUtils.remove (path);
    }
  });

  Test.add_func ("/core/protocol/query/no_packet", () => {
    string? path = null;
    try {
      path = write_protocol_script ("function query() end\n");
      var protocol = new QueryLuaProtocol (path);
      protocol.query ();
      assert_not_reached ();
    } catch (Error err) {
      assert_true (err is LuaError.RUNTIME_ERROR);
    } finally {
      if (path != null)
        FileUtils.remove (path);
    }
  });

  Test.add_func ("/core/protocol/lua_protocol/invalid_metadata", () => {
    assert_invalid_protocol_info ("protocol.id = false", "protocol.id");
    assert_invalid_protocol_info ("protocol.name = {}", "protocol.name");
    assert_invalid_protocol_info ("protocol.transport = function() end", "protocol.transport");
    assert_invalid_protocol_info ("protocol.feature = 1", "protocol.feature");
    assert_invalid_protocol_info ("protocol.id = nil", "protocol.id");
    assert_invalid_protocol_info ("protocol.id = '   '", "protocol.id");
    assert_invalid_protocol_info ("protocol.name = ''", "protocol.name");
    assert_invalid_protocol_info ("protocol.transport = 'udp' .. string.char(0)", "protocol.transport");
    assert_invalid_protocol_info ("protocol.id = string.char(255)", "protocol.id");
    assert_invalid_protocol_info ("protocol.feature = 'unknown'", "feature");
    assert_invalid_protocol_info ("protocol = false", "protocol");
    assert_invalid_protocol_info ("protocol = nil", "protocol");
  });

  Test.add_func ("/core/protocol/lua_protocol/metadata_lookup", () => {
    assert_invalid_protocol_info (
      """
      protocol = setmetatable({}, { __index = function() error("bad field") end })
      """, "bad field"
    );
    assert_invalid_protocol_info (
      """
      protocol = nil
      setmetatable(_G, { __index = function() error("bad global") end })
      """, "bad global"
    );
    assert_invalid_protocol_info (
      """
      protocol = setmetatable({}, { __index = function() error({}) end })
      """, "unknown Lua error"
    );
    assert_loads_protocol ("protocol = setmetatable({}, { __index = protocol })");
  });

  Test.add_func ("/core/protocol/global_object/stack_after_errors", () => {
    var vm = new LuaEx ();
    assert_true (vm.l_do_string ("data = { bad = false, negative = -1, large = 4294967296, max = 4294967295 }") == Lua.Status.OK);
    vm.push_string ("sentinel");

    try {
      new GlobalObject (vm, "missing.nested");
      assert_not_reached ();
    } catch (Error err) {
      assert_true (err is LuaError.MISSING_GLOBAL);
    }

    try {
      var obj = new GlobalObject (vm, "data");
      string[] invalid = { "bad", "negative", "large" };
      foreach (var name in invalid) {
        try {
          obj.require_uint32 (name);
          assert_not_reached ();
        } catch (Error err) {
          assert_true (err is LuaError.RUNTIME_ERROR);
        }
      }
      assert_true (obj.require_uint32 ("max") == uint32.MAX);
    } catch (Error err) {
      assert_no_error (err);
    }

    assert_cmpint (vm.get_top (), EQ, 1);
    assert_cmpstr (vm.to_string (-1), EQ, "sentinel");
  });

  Test.add_func ("/core/protocol/lua_protocol/base_loaders_are_unavailable", () => {
    assert_loads_protocol (
      """
      assert(dofile == nil)
      assert(loadfile == nil)
      assert(load == nil)
      """
    );
  });

  Test.add_func ("/core/protocol/lua_protocol/debug_library_is_unavailable", () => {
    assert_loads_protocol (
      """
      assert(debug == nil)
      """
    );
  });

  Test.add_func ("/core/protocol/lua_protocol/package_loaders_are_unavailable", () => {
    assert_loads_protocol (
      """
      assert(package == nil)
      """
    );
  });

  Test.add_func ("/core/protocol/lua_protocol/unsafe_library_functions_are_unavailable", () => {
    assert_loads_protocol (
      """
      assert(collectgarbage == nil)
      assert(string.dump == nil)
      """
    );
  });

  Test.add_func ("/core/protocol/lua_protocol/require_loads_to_boolean", () => {
    assert_loads_protocol (
      """
      local to_boolean = require("lib/to_boolean")
      assert(to_boolean("true") == true)
      assert(to_boolean("no") == false)
      """
    );
  });

  Test.add_func ("/core/protocol/data_reader/length_prefixed_strings", () => {
    assert_loads_protocol (
      """
      local DataReader = require("lib/DataReader")
      local r = DataReader(string.char(3) .. "abc" .. string.char(4) .. "xyz" .. string.char(0, 1))
      assert(r:lstring() == "abc")
      assert(r:lstring(true) == "xyz")
      r.lstring_includes_prefix = true
      assert(r:lstring(false) == "")
      assert(r:lstring() == "")
      assert(r:is_end())

      local invalid = DataReader(string.char(0))
      assert(not pcall(invalid.lstring, invalid, true))
      """
    );
  });

  Test.add_func ("/core/protocol/lua_protocol/require_caches_lua_modules", () => {
    assert_loads_protocol (
      """
      local to_boolean = require("lib/to_boolean")
      assert(require("lib/to_boolean") == to_boolean)
      """
    );
  });

  Test.add_func ("/core/protocol/lua_protocol/require_directory_priority", () => {
    var user = Path.build_filename (Environment.get_user_data_dir (), Environment.get_prgname (), "protocols", "lib");
    var system = Path.build_filename (Environment.get_system_data_dirs ()[0], Environment.get_prgname (), "protocols", "lib");
    assert_cmpint (DirUtils.create_with_parents (user, 0700), EQ, 0);
    assert_cmpint (DirUtils.create_with_parents (system, 0700), EQ, 0);

    try {
      FileUtils.set_contents (Path.build_filename (user, "origin.lua"), "return 'user'");
      FileUtils.set_contents (Path.build_filename (system, "origin.lua"), "return 'system'");
      FileUtils.set_contents (Path.build_filename (user, "fallback.lua"), "return (");
      FileUtils.set_contents (Path.build_filename (system, "fallback.lua"), "return 'system'");
      assert_loads_protocol (
        """
        assert(require("lib/origin") == "user")
        assert(require("lib/fallback") == "system")
        """
      );
    } catch (FileError err) {
      assert_no_error (err);
    }
  });

  Test.add_func ("/core/protocol/lua_protocol/failed_require_releases_protocol", () => {
    string? path = null;
    try {
      var dir = Path.build_filename (Environment.get_user_data_dir (), Environment.get_prgname (), "protocols");
      assert_cmpint (DirUtils.create_with_parents (dir, 0700), EQ, 0);
      FileUtils.set_contents (Path.build_filename (dir, "syntax.lua"), "return (");
      FileUtils.set_contents (Path.build_filename (dir, "runtime.lua"), "error('module failed')");
      FileUtils.set_contents (Path.build_filename (dir, "nonstring.lua"), "error({})");
      path = write_protocol_script (
        """
        assert(not pcall(require, {}))
        local function check_failure(name, expected)
          -- A failed load must not leave a cached module behind.
          for i = 1, 2 do
            local ok, message = pcall(require, name)
            assert(not ok and message:find(expected, 1, true), message)
          end
        end
        check_failure("../outside", "invalid module name")
        check_failure("missing", "not found")
        check_failure("syntax", "failed to load module 'syntax'")
        check_failure("runtime", "module failed")
        check_failure("nonstring", "unknown Lua error")
        """
      );
      assert_released (new DummyLuaProtocol (path));
    } catch (Error err) {
      assert_no_error (err);
    } finally {
      if (path != null)
        FileUtils.remove (path);
    }
  });

  Test.add_func ("/core/protocol/lua_protocol/invalid_arguments_release_protocol", () => {
    string? path = null;
    try {
      path = write_protocol_script (
        """
        assert(not pcall(gsw.send, {}))
        if gsw.sinfo then
          assert(not pcall(gsw.sinfo, false))
          assert(not pcall(gsw.plist, false, {}))
          assert(not pcall(gsw.plist, {}, false))
        else
          assert(not pcall(gsw.response, {}))
        end
        """
      );
      assert_released (new QueryLuaProtocol (path));
      assert_released (new ConsoleLuaProtocol (path));
    } catch (Error err) {
      assert_no_error (err);
    } finally {
      if (path != null)
        FileUtils.remove (path);
    }
  });

  Test.add_func ("/core/protocol/lua_protocol/require_rejects_traversal", () => {
    assert_loads_protocol (
      """
      assert(not pcall(require, "../outside"))
      assert(not pcall(require, "lib/../to_boolean"))
      """
    );
  });

  Test.add_func ("/core/protocol/lua_protocol/require_rejects_absolute_paths", () => {
    assert_loads_protocol (
      """
      assert(not pcall(require, "/outside"))
      """
    );
  });

  Test.add_func ("/core/protocol/lua_protocol/require_rejects_backslashes", () => {
    assert_loads_protocol (
      """
      assert(not pcall(require, "lib\\to_boolean"))
      """
    );
  });

  Test.run ();
  return 0;
}

private void assert_released (owned LuaProtocol protocol) {
  var weak_protocol = WeakRef (protocol);
  protocol = null;
  assert_null (weak_protocol.get ());
}

private void assert_invalid_protocol_info (string script, string expected) {
  string? path = null;
  try {
    path = write_protocol_script (script);
    new DummyLuaProtocol (path);
    assert_not_reached ();
  } catch (Error err) {
    assert_true (err is LuaProtocolError.INVALID_PROTOCOL_INFO);
    assert_true (err.message.contains (expected));
  } finally {
    if (path != null)
      FileUtils.remove (path);
  }
}

private void assert_loads_protocol (string script) {
  string? path = null;

  try {
    path = write_protocol_script (script);
    var protocol = new DummyLuaProtocol (path);

    assert_true (protocol.info.id == "lua-protocol-test");
    assert_true (protocol.info.name == "Lua Protocol Test");
    assert_true (protocol.info.transport == "udp");
    assert_true (protocol.info.feature == ProtocolFeature.QUERY);
  } catch (Error err) {
    assert_no_error (err);
  } finally {
    if (path != null)
      FileUtils.remove (path);
  }
}

private string write_protocol_script (string script) throws FileError {
  var path = "lua-protocol-test-%d.lua".printf (script_count++);
  FileUtils.set_contents (path,
    """
    protocol = {
      id = "lua-protocol-test",
      name = "Lua Protocol Test",
      transport = "udp",
      feature = "query",
    }
    """ + script
  );

  return path;
}
