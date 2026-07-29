# Protocol Details / Game-Owned Sinfo Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Protocols emit only a raw details map; game definitions (generic → specific `[Info]`) are the sole builders of typed `ServerInfo`. Player list path stays unchanged.

**Architecture:** Expand/add per-protocol generics with full baseline `[Info]` first (while Lua still normalizes). Fix `Game.enhance_sinfo` to coerce expression strings into `int`/`bool`/`string` property types. Then switch the Lua bridge to single-arg `gsw.sinfo(map)` (empty `ServerInfo`) and strip all Lua normalization in the same change set. Warn at load when a query protocol has no generic.

**Tech Stack:** Vala, GLib/GObject, Gee, Lua protocols, Meson, GLib Test.

**Spec:** `docs/superpowers/specs/2026-07-29-protocol-details-game-sinfo-design.md`

## Global Constraints

- **The agent never commits.** Every task ends with a STOP step: the user reviews, tests, and commits.
- Indentation: 2 spaces; space before `(` in calls/declarations (match existing style).
- Build dir: `build`. If missing: `meson setup build`. Compile: `meson compile -C build`. Tests: `meson test -C build <name> --print-errorlogs`.
- Each task must leave the whole project compiling and all tests passing.
- Unit tests live next to the unit (`src/.../<unit>_test.vala`); `tests/` is for protocol/integration tests only.
- Do not change match/specificity, expression language syntax, UI, console protocols (except shared helpers touched by query protocols), or the `gsw.plist(fields, players)` API.
- `[Info]` expressions always evaluate to strings; typed `ServerInfo` fields (`num-players`, `max-players`, `private`, `secure`) require coercion in `enhance_sinfo` (Task 1).
- When a baseline field is not a single wire key (e.g. Quake2 player count from plist length; `hostname` vs `sv_hostname`), the protocol may **write derived keys into the details map** before `gsw.sinfo(map)`. That is still one map, not a parallel normalized sinfo.
- Boolean truthiness for coercion must match `data/protocols/lib/to_boolean.lua`: truthy = `"1"`, `"true"`, `"yes"`, `"on"` (case-sensitive as in Lua today for those strings); everything else false (including `"0"`, empty, unset handled by failed/missing eval).

## File Structure

| File | Role |
|---|---|
| `src/core/game/game.vala` | `enhance_sinfo` coerces string → property type |
| `src/core/game/game_test.vala` | Coercion tests |
| `src/core/game/game-db.vala` | `warn_missing_generics` |
| `src/core/game/game-db_test.vala` | Missing-generic warning test |
| `src/application.vala` | Call warn after protocols registered + GameDb loaded |
| `src/core/protocol/query-lua-protocol.vala` | Single-arg `gsw.sinfo` |
| `data/protocols/lib/globals.lua` | Lua annotations for single-arg `sinfo` |
| `data/protocols/*.lua` + `lib/gamespy.lua` | Drop normalization; `gsw.sinfo(details)` only; derived keys where needed |
| `data/games/generic-*.ini` | Full baseline `[Info]` per query protocol |
| `docs/game-definition-files.md` | Document details-only protocols + generic baselines |

---

### Task 1: Coerce `[Info]` values onto typed `ServerInfo` properties

**Files:**

- Modify: `src/core/game/game.vala` (`enhance_sinfo`)
- Test: `src/core/game/game_test.vala`

**Interfaces:**

- Consumes: existing `Game.enhance_sinfo (ServerInfo sinfo, ServerDetails details)`
- Produces: same method; sets `string` / `int` / `bool` properties correctly from expression string results. Unknown property names: log warning, skip. Failed `int` parse: log warning, leave property unchanged.

- [ ] **Step 1: Write the failing tests**

Append to `src/core/game/game_test.vala` (before `Test.run ()`):

```vala
  Test.add_func ("/core/Game/enhance_sinfo()/int_property", () => {
    var game = new Game ("example", "source");
    add_inf_rule (game, "num-players", "inf[\"num_players\"]");
    add_inf_rule (game, "max-players", "inf[\"max_players\"]");

    var sinfo = new ServerInfo ();
    var details = new ServerDetails ();
    details["num_players"] = "5";
    details["max_players"] = "16";

    game.enhance_sinfo (sinfo, details);

    assert_cmpint (sinfo.num_players, EQ, 5);
    assert_cmpint (sinfo.max_players, EQ, 16);
  });

  Test.add_func ("/core/Game/enhance_sinfo()/bool_property_truthy", () => {
    var game = new Game ("example", "source");
    add_inf_rule (game, "private", "inf[\"visibility\"]");
    add_inf_rule (game, "secure", "inf[\"vac\"]");

    var sinfo = new ServerInfo ();
    var details = new ServerDetails ();
    details["visibility"] = "1";
    details["vac"] = "true";

    game.enhance_sinfo (sinfo, details);

    assert_true (sinfo.@private);
    assert_true (sinfo.secure);
  });

  Test.add_func ("/core/Game/enhance_sinfo()/bool_property_falsey", () => {
    var game = new Game ("example", "source");
    add_inf_rule (game, "private", "inf[\"visibility\"]");

    var sinfo = new ServerInfo () {
      @private = true,
    };
    var details = new ServerDetails ();
    details["visibility"] = "0";

    game.enhance_sinfo (sinfo, details);

    assert_false (sinfo.@private);
  });

  Test.add_func ("/core/Game/enhance_sinfo()/invalid_int_leaves_property", () => {
    var game = new Game ("example", "source");
    add_inf_rule (game, "num-players", "inf[\"num_players\"]");

    var sinfo = new ServerInfo () {
      num_players = 3,
    };
    var details = new ServerDetails ();
    details["num_players"] = "nope";

    Test.expect_message (null, LEVEL_WARNING, "*failed to set*num-players*");
    game.enhance_sinfo (sinfo, details);

    assert_cmpint (sinfo.num_players, EQ, 3);
  });
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `meson test -C build core/game --print-errorlogs`

Expected: FAIL on the new cases (string `set_property` does not populate `num_players` / bools correctly today).

- [ ] **Step 3: Implement coercion in `enhance_sinfo`**

Replace the body of `Game.enhance_sinfo` in `src/core/game/game.vala` with:

```vala
  public void enhance_sinfo (ServerInfo sinfo, ServerDetails details) {
    var ctx = new GameDef.ExpressionContext ();
    ctx.set ("inf", details);
    ctx.set_all (maps);

    unowned ObjectClass klass = sinfo.get_class ();

    foreach (var item in inf) {
      try {
        var sinfo_key = item.key;
        var evaluated = item.value.eval (ctx);
        var pspec = klass.find_property (sinfo_key);

        if (pspec == null) {
          warning ("failed to set '%s' for '%s': property not found on ServerInfo", sinfo_key, id);
          continue;
        }

        if (pspec.value_type == typeof (string)) {
          sinfo.set (sinfo_key, evaluated);
        } else if (pspec.value_type == typeof (int)) {
          int64 parsed64;
          if (!int64.try_parse (evaluated, out parsed64)) {
            warning ("failed to set '%s' for '%s': invalid integer '%s'", sinfo_key, id, evaluated);
            continue;
          }
          sinfo.set (sinfo_key, (int) parsed64);
        } else if (pspec.value_type == typeof (bool)) {
          sinfo.set (sinfo_key, is_truthy_string (evaluated));
        } else {
          warning ("failed to set '%s' for '%s': unsupported property type %s",
                   sinfo_key, id, pspec.value_type.name ());
        }
      } catch (GameDef.ExpressionError err) {
        warning ("failed to evaluate value of '%s' for '%s': %s", item.key, id, err.message);
      }
    }

    sinfo.set ("game-id", id);
  }

  private static bool is_truthy_string (string val) {
    return val == "1" || val == "true" || val == "yes" || val == "on";
  }
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `meson test -C build core/game --print-errorlogs`

Expected: PASS (all Game tests including new ones).

- [ ] **Step 5: STOP — user reviews, tests, and commits**

Suggested message: `fix: coerce game [Info] strings onto typed ServerInfo properties`

---

### Task 2: Expand `generic-source` and `generic-quake3` baselines

**Files:**

- Modify: `data/games/generic-source.ini`
- Modify: `data/games/generic-quake3.ini`
- Test: `src/core/game/game-db_test.vala` (add resolve cases that load these INI strings)

**Interfaces:**

- Consumes: Task 1 coercion; existing `load_game` helper / `GameDb.resolve`
- Produces: generics that map protocol-native details keys → full baseline `ServerInfo` (what Lua `info_map` / quake normalize do today)

- [ ] **Step 1: Write failing resolve tests for Source and Quake3 baselines**

Append to `src/core/game/game-db_test.vala`:

```vala
  Test.add_func ("/core/GameDb/resolve/source_generic_baseline", () => {
    var db = new GameDb ();
    db.add_game (load_game ("""
[Game]
id = generic-source
protocol = source
port = 27015

[Features]
console = source-console

[Info]
game-name = inf["game"]
game-version = inf["version"]
server-name = inf["name"]
server-type = inf["server_type"]
server-os = inf["environment"]
map = inf["map"]
num-players = inf["num_players"]
max-players = inf["max_players"]
private = inf["visibility"]
secure = inf["vac"]
"""));
    db.finish_loading ();

    var sinfo = new ServerInfo ();
    var details = new ServerDetails ();
    details["game"] = "Counter-Strike: Source";
    details["version"] = "1.0.0.24";
    details["name"] = "Test Server";
    details["server_type"] = "d";
    details["environment"] = "l";
    details["map"] = "de_dust";
    details["num_players"] = "5";
    details["max_players"] = "16";
    details["visibility"] = "0";
    details["vac"] = "1";

    assert_true (db.resolve ("source", sinfo, details));
    assert_cmpstr (sinfo.game_id, EQ, "generic-source");
    assert_cmpstr (sinfo.game_name, EQ, "Counter-Strike: Source");
    assert_cmpstr (sinfo.game_version, EQ, "1.0.0.24");
    assert_cmpstr (sinfo.server_name, EQ, "Test Server");
    assert_cmpstr (sinfo.server_type, EQ, "d");
    assert_cmpstr (sinfo.server_os, EQ, "l");
    assert_cmpstr (sinfo.map, EQ, "de_dust");
    assert_cmpint (sinfo.num_players, EQ, 5);
    assert_cmpint (sinfo.max_players, EQ, 16);
    assert_false (sinfo.@private);
    assert_true (sinfo.secure);
  });

  Test.add_func ("/core/GameDb/resolve/quake3_generic_baseline", () => {
    var db = new GameDb ();
    db.add_game (load_game ("""
[Game]
id = generic-quake3
protocol = quake3
port = 27960

[Info]
game-name = inf["gamename"]
game-mode = inf["g_gametype"]
game-version = inf["version"]
server-name-markup = toMarkup(inf["sv_hostname"], "quake-color-code")
map = inf["mapname"]
num-players = inf["num_players"]
max-players = inf["max_players"]
private = inf["g_needpass"]
"""));
    db.finish_loading ();

    var sinfo = new ServerInfo ();
    var details = new ServerDetails ();
    details["gamename"] = "baseq3";
    details["g_gametype"] = "0";
    details["version"] = "Q3 1.32b";
    details["sv_hostname"] = "^1Red ^7Server";
    details["mapname"] = "q3dm17";
    details["num_players"] = "2";
    details["max_players"] = "16";
    details["g_needpass"] = "0";

    assert_true (db.resolve ("quake3", sinfo, details));
    assert_cmpstr (sinfo.game_id, EQ, "generic-quake3");
    assert_cmpstr (sinfo.game_name, EQ, "baseq3");
    assert_cmpstr (sinfo.map, EQ, "q3dm17");
    assert_cmpint (sinfo.num_players, EQ, 2);
    assert_cmpint (sinfo.max_players, EQ, 16);
    assert_false (sinfo.@private);
    assert_true (sinfo.server_name_markup != null && sinfo.server_name_markup.length > 0);
  });
```

Note: Quake3/Quake2 baselines expect derived details keys `num_players` and `max_players`. Task 5 writes those in `quake2.process_response`. Tests document that contract now.

- [ ] **Step 2: Run the new tests**

Run: `meson test -C build core/game/db --print-errorlogs`

Expected: PASS (INI is embedded in the test; requires Task 1 coercion). Confirm test name with `meson test -C build --list | grep game-db` if needed.

- [ ] **Step 3: Write the shipped generic INI files**

Replace `data/games/generic-source.ini` with the same content as the Source test string in Step 1 (include `[Features]` / `[Extra]` as in the test).

Replace `data/games/generic-quake3.ini` with the same content as the Quake3 test string in Step 1 (keep `server-name-markup`; use `inf["max_players"]` and `inf["num_players"]`).

- [ ] **Step 4: Re-run game-db tests**

Run: `meson test -C build core/game/db --print-errorlogs`

Expected: PASS.

- [ ] **Step 5: STOP — user reviews, tests, and commits**

Suggested message: `feat: expand source and quake3 generic [Info] baselines`

---

### Task 3: Add generics for remaining query protocols

**Files:**

- Create: `data/games/generic-quake2.ini`
- Create: `data/games/generic-gamespy.ini`
- Create: `data/games/generic-gamespy2.ini`
- Create: `data/games/generic-gamespy3.ini`
- Create: `data/games/generic-gamespy4.ini`
- Create: `data/games/generic-ase.ini`
- Test: `src/core/game/game-db_test.vala` (one representative resolve test per family is enough: quake2, gamespy, ase)

**Interfaces:**

- Produces: one generic per remaining query protocol id, with `[Info]` matching today’s Lua `extract_server_info` / normalize maps (see below).

**Mapping reference (from current Lua):**

Gamespy family (`lib/gamespy.lua` `extract_server_info`):

| ServerInfo | details key(s) |
|---|---|
| server-name | `hostname` |
| num-players | `numplayers` |
| max-players | `maxplayers` |
| map | `mapname` (fallback `maptitle` → derived `map` in Task 5) |
| game-name | `gamename` (fallback `game_id` → derived) |
| game-version | `gamever` (fallback `version` → derived) |
| game-mode | `gametype` (fallback `gamemode` → derived) |
| private | `password` |
| secure | `sv_punkbuster` |

ASE (`ase.lua` `read_general_info` keys — **not** the broken `info_map` lookups):

| ServerInfo | details key |
|---|---|
| game-name | `game_name` |
| game-version | `version` |
| game-mode | `game_type` |
| server-name | `server_name` |
| map | `map` |
| num-players | `num_players` |
| max-players | `max_players` |
| private | `private` |

Quake2 (after Task 5 derived keys):

| ServerInfo | details key |
|---|---|
| server-name | `server_name` (derived: hostname or sv_hostname) |
| game-name | `gamename` |
| game-mode | `g_gametype` |
| game-version | `version` or derived from `shortversion` |
| map | `mapname` |
| num-players | `num_players` (derived from `#players`) |
| max-players | `max_players` (derived) |
| private | `g_needpass` |

- [ ] **Step 1: Write one failing/embedded resolve test for gamespy and ase**

Add tests similar to Task 2 that use the existing `load_game ("""...""")` helper with the intended generic INI and assert key fields. Include quake2 with derived-key details.

- [ ] **Step 2: Create the six generic INI files**

`data/games/generic-quake2.ini`:

```ini
[Game]
id = generic-quake2
protocol = quake2
port = 27910

[Info]
server-name = inf["server_name"]
game-name = inf["gamename"]
game-mode = inf["g_gametype"]
game-version = inf["game_version"]
map = inf["mapname"]
num-players = inf["num_players"]
max-players = inf["max_players"]
private = inf["g_needpass"]

[Extra]
```

`data/games/generic-gamespy.ini` (and gamespy2/3/4 — same `[Info]`, different `id` / `protocol`):

```ini
[Game]
id = generic-gamespy
protocol = gamespy
port = 7777

[Info]
server-name = inf["hostname"]
num-players = inf["numplayers"]
max-players = inf["maxplayers"]
map = inf["map"]
game-name = inf["game_name"]
game-version = inf["game_version"]
game-mode = inf["game_mode"]
private = inf["password"]
secure = inf["sv_punkbuster"]

[Extra]
```

For `generic-gamespy2.ini` / `3` / `4`: copy and change `id` + `protocol` to `gamespy2` / `gamespy3` / `gamespy4`. Use a sensible default `port` from an existing game INI for that protocol if one exists; otherwise omit `port` or use `7777`.

`data/games/generic-ase.ini`:

```ini
[Game]
id = generic-ase
protocol = ase
port = 27777

[Info]
game-name = inf["game_name"]
game-version = inf["version"]
game-mode = inf["game_type"]
server-name = inf["server_name"]
map = inf["map"]
num-players = inf["num_players"]
max-players = inf["max_players"]
private = inf["private"]

[Extra]
```

Gamespy `[Info]` relies on Task 5 writing unified derived keys `map`, `game_name`, `game_version`, `game_mode` into details (same as today’s extract fallbacks).

- [ ] **Step 3: Run game-db tests**

Run: `meson test -C build core/game/db --print-errorlogs`

Expected: PASS.

- [ ] **Step 4: STOP — user reviews, tests, and commits**

Suggested message: `feat: add generic game baselines for quake2, gamespy*, ase`

---

### Task 4: Load-time warning for missing query-protocol generics

**Files:**

- Modify: `src/core/game/game-db.vala`
- Modify: `src/core/game/game-db_test.vala`
- Modify: `src/application.vala` (after protocols are registered)

**Interfaces:**

- Produces: `GameDb.warn_missing_generics (Gee.Collection<string> query_protocol_ids)` — logs `LEVEL_WARNING` for each id with no generic. Does not throw. Safe to call when not yet loaded (warns based on whatever generics are registered so far); Application must call after `ensure_loaded`.

- [ ] **Step 1: Write the failing test**

```vala
  Test.add_func ("/core/GameDb/warn_missing_generics", () => {
    var db = new GameDb ();
    db.add_game (make_game ("generic-source", "source", true));
    db.finish_loading ();

    var protocols = new Gee.ArrayList<string> ();
    protocols.add ("source");
    protocols.add ("quake3");

    Test.expect_message (Config.LOG_DOMAIN, LEVEL_WARNING, "*no generic game definition for query protocol 'quake3'*");
    db.warn_missing_generics (protocols);
  });
```

- [ ] **Step 2: Run test (expect FAIL — method missing)**

Run: `meson test -C build core/game/db --print-errorlogs`

Expected: compile failure or FAIL until Step 3.

- [ ] **Step 3: Implement `warn_missing_generics`**

In `src/core/game/game-db.vala`:

```vala
  /**
   * Logs a warning for each query protocol id that has no generic definition.
   * Packaging/dev gap only — does not affect resolve() behavior.
   */
  public void warn_missing_generics (Gee.Collection<string> query_protocol_ids) {
    foreach (var protocol_id in query_protocol_ids) {
      if (!generics.has_key (protocol_id)) {
        log (Config.LOG_DOMAIN, LEVEL_WARNING,
             "no generic game definition for query protocol '%s'", protocol_id);
      }
    }
  }
```

- [ ] **Step 4: Wire Application**

In `src/application.vala`, change the `register_protocols.begin` callback so that after protocols register, it awaits `game_db.ensure_loaded`, then warns, then reloads servers:

```vala
    register_protocols.begin ((obj, res) => {
      register_protocols.end (res);

      game_db.ensure_loaded.begin ((obj2, res2) => {
        game_db.ensure_loaded.end (res2);

        var query_ids = new Gee.ArrayList<string> ();
        foreach (var desc in protocol_registry.list_by_feature (ProtocolFeature.QUERY))
          query_ids.add (desc.id);
        game_db.warn_missing_generics (query_ids);

        server_list.reload ();
      });
    });
```

Confirm `ProtocolFeature.QUERY` nick/name matches existing enum in `src/core/protocol/protocol.vala`.

- [ ] **Step 5: Run tests + compile**

Run:

```bash
meson compile -C build
meson test -C build core/game/db --print-errorlogs
```

Expected: PASS; app compiles.

- [ ] **Step 6: STOP — user reviews, tests, and commits**

Suggested message: `feat: warn when a query protocol has no generic game definition`

---

### Task 5: Single-arg `gsw.sinfo` + strip Lua normalization

**Files:**

- Modify: `src/core/protocol/query-lua-protocol.vala` (`lua_sinfo`)
- Modify: `data/protocols/lib/globals.lua`
- Modify: `data/protocols/source.lua`
- Modify: `data/protocols/quake2.lua` (shared by quake3)
- Modify: `data/protocols/ase.lua`
- Modify: `data/protocols/gamespy.lua`
- Modify: `data/protocols/gamespy2.lua`
- Modify: `data/protocols/gamespy3.lua`
- Modify: `data/protocols/gamespy4.lua`
- Modify: `data/protocols/lib/gamespy.lua` (remove or stop exporting `extract_server_info`; add a small `enrich_details` helper for derived keys if useful)
- Test: `tests/protocols/test-source_protocol.vala` (should keep passing — asserts details map)
- Manual/compile check: all protocol scripts load

**Interfaces:**

- Consumes: Task 2–3 generics on disk
- Produces: `gsw.sinfo(details)` only; Vala emits `sinfo_update(details, new ServerInfo())`; Querier unchanged

- [ ] **Step 1: Change the Vala bridge**

In `src/core/protocol/query-lua-protocol.vala`, replace `lua_sinfo` with:

```vala
  private static int lua_sinfo (LuaEx vm) {
    var proto = (QueryLuaProtocol) LuaProtocol.get_this_pointer (vm);
    vm.check_type (1, Lua.Type.TABLE);

    var details = new ServerDetails ();
    vm.extract_object_to_map (1, details);

    var sinfo = new ServerInfo ();

    proto.enqueue_callback (() => proto.sinfo_update (details, sinfo));
    return 0;
  }
```

Update `data/protocols/lib/globals.lua`:

```lua
  ---@param details Dictionary
  sinfo = function (details) end,
```

Remove the `ServerInfo` class annotation from globals if nothing else references it, or leave it for documentation of the Vala type — prefer deleting the obsolete two-arg docs to avoid confusion.

- [ ] **Step 2: Update `source.lua`**

- Delete `info_map` and `normalize_server_info`.
- Replace both `gsw.sinfo(got_server_info, normalized_server_info)` call sites with `gsw.sinfo(got_server_info)`.

- [ ] **Step 3: Update `quake2.lua` (affects quake3)**

In `process_response`, before `gsw.sinfo`:

```lua
  details.num_players = tostring(#players)
  details.max_players = details.maxclients or details.sv_maxclients
  details.server_name = details.hostname or details.sv_hostname
  details.game_version = details.version or details.shortversion
```

Remove `normalize_server_info` and `to_boolean` require if unused.

Replace:

```lua
  gsw.sinfo(details, inf)
```

with:

```lua
  gsw.sinfo(details)
```

Ensure `generic-quake3.ini` / `generic-quake2.ini` use `inf["max_players"]`, `inf["num_players"]`, etc. (align Task 2–3 if not already).

- [ ] **Step 4: Update ASE**

Remove `info_map` / `normalize_server_info`. Call `gsw.sinfo(details)` with the concatenated details table (keep showing full details in UI).

- [ ] **Step 5: Update GameSpy family**

In `lib/gamespy.lua`, replace `extract_server_info` with something like:

```lua
local function enrich_details(d)
  d.map = d.mapname or d.maptitle or d.map
  d.game_name = d.gamename or d.game_id or d.game_name
  d.game_version = d.gamever or d.version or d.game_version
  d.game_mode = d.gametype or d.gamemode or d.game_mode
  return d
end
```

Export `enrich_details` instead of `extract_server_info`. Call it on the details table before `gsw.sinfo(details)` in `gamespy.lua`, `gamespy2.lua`, and in `parse_v3_stats_response` completion path for gamespy3/4.

Remove all second-arg normalized tables and `gsw.sinfo(details, sinfo)` → `gsw.sinfo(details)`.

- [ ] **Step 6: Run protocol + unit tests**

```bash
meson compile -C build
meson test -C build protocols/source --print-errorlogs
meson test -C build core/game --print-errorlogs
meson test -C build core/game/db --print-errorlogs
```

Expected: PASS. Source protocol tests still compare the **details** map (first signal argument).

- [ ] **Step 7: STOP — user reviews, tests, and commits**

Suggested message: `refactor: protocols emit details only; games own ServerInfo`

---

### Task 6: Documentation

**Files:**

- Modify: `docs/game-definition-files.md`

- [ ] **Step 1: Update Overview / Generic / Info sections**

In `docs/game-definition-files.md`:

1. In **Overview**, add that query protocols provide a raw key-value details map; game definitions (especially generics) map that into display fields via `[Info]`.

2. In **Generic Game Definitions**, state that each query protocol should ship a `generic-<protocol>.ini` whose `[Info]` provides the baseline mapping formerly done inside protocol scripts. Missing generics log a warning at startup; queries still succeed with empty/minimal sinfo.

3. In **[Info] Section**, note that expression results are strings coerced to the `ServerInfo` property type (`string`, `int`, or `bool`). Boolean truthy values: `1`, `true`, `yes`, `on`.

4. In **[Player] Section**, keep current override semantics (game/generic `[Player]` replaces protocol fields when present).

5. Clarify that `inf["..."]` keys are **protocol-native details keys** (and any derived keys the protocol adds to that same map).

- [ ] **Step 2: Skim for contradictions** with the 2026-07-22 rework wording (generics as “thin overlay”) and rephrase to “baseline sinfo mapping + specific overrides”.

- [ ] **Step 3: STOP — user reviews and commits**

Suggested message: `docs: describe protocol details vs game-owned sinfo`

---

## Spec coverage checklist

| Spec requirement | Task |
|---|---|
| Protocol `gsw.sinfo(map)` only | 5 |
| Empty `ServerInfo` filled by games | 5 + existing Querier/`GameDb.resolve` |
| Players / `gsw.plist` unchanged | (no task — explicitly untouched) |
| `[Player]` override unchanged | (no task) |
| Expand source/quake3 generics | 2 |
| Add quake2/gamesSpy*/ase generics | 3 |
| Load-time missing-generic warning | 4 |
| Runtime soft-degrade without generic | already `resolve` → false; Task 5 empty sinfo |
| Docs update | 6 |
| Tests for resolve + generics | 2, 3 |
| Protocol tests still pass | 5 |
| Typed int/bool via `[Info]` | 1 (enabling) |
| Derived details keys | 5 |

## Plan self-review notes

- No TBD/placeholder steps; INI contents and Vala snippets are explicit.
- Migration order matches the spec: generics first (Tasks 2–3), then bridge+Lua cut (Task 5). Task 1 must precede 2 so overlays of int/bool during the dual-fill window are safe.
- Quake3 `max-players` / `num_players` contract is unified on derived details keys written in `quake2.lua` (Task 5); Tasks 2–3 INIs must use those key names.
