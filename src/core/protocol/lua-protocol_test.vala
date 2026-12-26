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
  FileUtils.set_contents (path, script +
    """
    protocol = {
      id = "lua-protocol-test",
      name = "Lua Protocol Test",
      transport = "udp",
      feature = "query",
    }
    """
  );

  return path;
}
