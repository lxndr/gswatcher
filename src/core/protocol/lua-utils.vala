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

public errordomain LuaError {
  SCRIPT,
  MISSING_GLOBAL,
  RUNTIME_ERROR,
}

public delegate void Callback ();

public class LuaEx : Lua {
  public LuaEx () {
    base ();
  }

  public void load_script (string filepath) throws GLib.Error {
    var initial_top = get_top ();
    push_error_handler ();

    var status = l_load_file (filepath);

    if (status != Status.OK) {
      var message = to_string (-1).make_valid ();
      set_top (initial_top);
      throw new LuaError.SCRIPT ("failed to load script '%s': %s", filepath, message);
    }

    status = pcall (0, 0, initial_top + 1);

    if (status != Status.OK) {
      var message = to_string (-1).make_valid ();
      set_top (initial_top);
      throw new LuaError.SCRIPT ("failed to load script '%s': %s", filepath, message);
    }

    set_top (initial_top);
  }

  public void unset_global (string name) {
    push_nil ();
    set_global (name);
  }

  public void unset_field_global_table (string table_name, string field_name) {
    var type = get_global (table_name);

    if (type == Lua.Type.TABLE) {
      push_nil ();
      set_field (-2, field_name);
    }

    pop (1);
  }

  public void print_stack () {
    var len = get_top ();
    print ("Lua stack (size = %d):\n", len);
  
    for (int idx = len; idx > 0; idx--) {
      print ("| %d: %s = %s\n", idx, l_type_name (idx), l_to_lstring (idx, null));
      pop (1);
    }
  }

  public void print_globals () {
    print ("Lua globals:\n");
    push_globaltable ();
    push_nil ();

    while (next (-2) != 0) {
      print ("  %s = %s\n", to_string (-2), l_to_lstring (-1, null));
      pop (2);
    }

    pop (1);
  }

  public string get_runtime_version () throws GLib.Error {
    return version ().to_string ();
  }

  public static string get_buildtime_version () {
    return VERSION;
  }

  public void extract_array (int idx, Callback cb) {
    var table_idx = absindex (idx);
    push_nil ();

    while (next (table_idx) != 0) {
      cb ();
      pop (1);
    }
  }

  public void extract_object_to_map (int idx, Gee.Map<string, string> map) {
    var table_idx = absindex (idx);
    push_nil ();

    while (next (table_idx) != 0) {
      var type_id = type (-1);
      var key = to_string (-2).make_valid ();

      switch (type_id) {
        case NUMBER:
          if (is_integer (-1)) {
            var val = to_integer (-1);
            map.set (key, val.to_string ());
          } else {
            var val = to_number (-1);
            map.set (key, val.to_string ());
          }
          break;
        case BOOLEAN:
        case STRING:
          var val = to_string (-1).make_valid ();
          map.set (key, val);
          break;
        case NONE:
        case NIL:
          break;
        default:
          log (Config.LOG_DOMAIN, LEVEL_WARNING, _("failed to retrieve value from Lua table under key '%s': unsupported type '%s'"), key, l_type_name (type_id));
          break;
      }

      pop (1);
    }
  }

  public void extract_object_to_gobject (int idx, Object object) {
    unowned ObjectClass object_class = object.get_class ();
    var table_idx = absindex (idx);

    push_nil ();

    while (next (table_idx) != 0) {
      var type = type (-1);
      var key = to_string (-2);

      if (type == Type.STRING) {
        var str = to_string (-1).make_valid ();
        var pspec = object_class.find_property (key);

        if (pspec == null) {
          log (Config.LOG_DOMAIN, LEVEL_WARNING, _("failed to set property '%s': property not found on %s"), key, object.get_type ().name ());
          pop (1);
          continue;
        }

        if (pspec.value_type.is_enum ()) {
          var enumc = (EnumClass) pspec.value_type.class_ref ();
          var val = enumc.get_value_by_nick (str);

          if (val == null) {
            log (Config.LOG_DOMAIN, LEVEL_WARNING, _("failed to set property '%s': invalid enum value '%s'"), key, str);
            pop (1);
            continue;
          }

          object.set (key, val.value);
        } else {
          object.set (key, str);
        }
      } else if (type == Type.NUMBER) {
        object.set (key, (int) to_number (-1));
      } else if (type == Type.BOOLEAN) {
        object.set (key, to_boolean (-1));
      }

      pop (1);
    }
  }

  public bool is_stack_empty {
    get {
      return get_top () == 0;
    }
  }

  public void push_error_handler () {
    push_cfunction (lua_error);
  }

  private static int lua_error (Lua vm) {
    var msg = vm.to_string (1);
    vm.l_traceback (vm, msg, 0);
    return 1;
  }
}

[Compact (opaque = true)]
public class GlobalRoutine {
  private unowned LuaEx vm;
  private string routine;
  private int initial_top;
  private int nargs;

  public GlobalRoutine (LuaEx vm, string routine) throws Error {
    this.vm = vm;
    this.routine = routine;
    initial_top = this.vm.get_top ();
    vm.push_error_handler ();
    push_routine ();
  }

  ~GlobalRoutine () {
    vm.set_top (this.initial_top);
  }

  public void exec () throws Error {
    call_routine ();
  }

  private void push_routine () throws Error {
    var type = vm.get_global (routine);

    if (type != FUNCTION)
      throw new LuaError.MISSING_GLOBAL ("routine '%s' does not exist", routine);
  }

  private void call_routine () throws Error {
    if (vm.pcall (nargs, 0, initial_top + 1) != OK)
      throw new LuaError.RUNTIME_ERROR ("failed to call function: %s", vm.to_string (-1));
  }

  public unowned GlobalRoutine push_string (string str) {
    vm.push_string (str);
    nargs++;
    return this;
  }

  public unowned GlobalRoutine push_buffer (uint8[] data) {
    vm.push_buffer (data);
    nargs++;
    return this;
  }

  public unowned GlobalRoutine push_object (Gee.Map<string, string> options) {
    vm.new_table ();

    foreach (var entry in options) {
      vm.push_string (entry.value);
      vm.set_field (-2, entry.key);
    }

    nargs++;
    return this;
  }
}

[Compact (opaque = true)]
public class GlobalObject {
  private unowned LuaEx vm;
  private string path;
  private int initial_top;
  private void* object_pointer;

  public GlobalObject (LuaEx vm, string path) throws Error {
    this.vm = vm;
    this.path = path;
    initial_top = vm.get_top ();

    vm.push_globaltable ();

    foreach (var part in path.split (".")) {
      if (part == "" || push_field (part) != Lua.Type.TABLE)
        throw new LuaError.MISSING_GLOBAL ("global '%s' must be a table", path);
      vm.remove (-2);
    }

    object_pointer = vm.to_pointer (-1);
  }

  ~GlobalObject () {
    vm.set_top (initial_top);
  }

  // A field lookup can run an __index metamethod that raises a Lua error.
  private static int lua_get_field (Lua vm) {
    vm.get_table (1);
    return 1;
  }

  private Lua.Type push_field (string name) throws LuaError {
    vm.push_cfunction (lua_get_field);
    vm.push_value (-2);
    vm.push_string (name);

    if (vm.pcall (2, 1, 0) != OK) {
      var message = vm.to_string (-1)?.make_valid () ?? "unknown Lua error";
      vm.pop (1);
      throw new LuaError.RUNTIME_ERROR ("failed to read '%s': %s", name, message);
    }

    return vm.type (-1);
  }

  private bool is_valid_object {
    get {
      return object_pointer == vm.to_pointer (-1);
    }
  }

  private void require_prop (string name) throws Error requires (is_valid_object) {
    var type = push_field (name);

    if (type == Lua.Type.NIL || type == Lua.Type.NONE) {
      vm.pop (1);
      throw new LuaError.MISSING_GLOBAL ("could not find global '%s.%s'", path, name);
    }
  }

  public string require_string (string name) throws Error {
    require_prop (name);
    try {
      if (vm.type (-1) != Lua.Type.STRING)
        throw new LuaError.RUNTIME_ERROR ("'%s.%s' must be a string", path, name);

      size_t length;
      unowned string value = vm.to_lstring (-1, out length);
      if (!value.validate_len (length) || value.strip () == "")
        throw new LuaError.RUNTIME_ERROR ("'%s.%s' must be a non-empty UTF-8 string", path, name);

      return value;
    } finally {
      vm.pop (1);
    }
  }

  public uint32 require_uint32 (string name) throws Error {
    require_prop (name);
    try {
      if (!vm.is_integer (-1))
        throw new LuaError.RUNTIME_ERROR ("'%s.%s' must be an integer", path, name);

      var value = vm.to_integer (-1);
      if (value < 0 || value > uint32.MAX)
        throw new LuaError.RUNTIME_ERROR ("'%s.%s' is out of range for uint32", path, name);

      return (uint32) value;
    } finally {
      vm.pop (1);
    }
  }
}

}
