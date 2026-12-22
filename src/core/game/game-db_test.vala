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

Game make_game (string id, string protocol, bool generic = false) {
  var game = new Game (id, protocol);
  game.is_generic = generic;
  return game;
}

Game load_game (string ini) {
  try {
    return GameDef.load_from_data (ini);
  } catch (Error err) {
    assert_no_error (err);
    assert_not_reached ();
  }
}

public static int main (string[] args) {
  Test.init (ref args);

  Test.add_func ("/core/GameDb/ensure_loaded/waits_for_finish_loading", () => {
    var db = new GameDb ();
    var loop = new MainLoop ();
    var resumed = false;

    db.ensure_loaded.begin ((obj, res) => {
      db.ensure_loaded.end (res);
      resumed = true;
      loop.quit ();
    });

    assert_false (resumed);
    db.finish_loading ();
    loop.run ();
    assert_true (resumed);
  });

  Test.add_func ("/core/GameDb/ensure_loaded/immediate_when_loaded", () => {
    var db = new GameDb ();
    db.finish_loading ();

    var loop = new MainLoop ();
    var resumed = false;

    db.ensure_loaded.begin ((obj, res) => {
      db.ensure_loaded.end (res);
      resumed = true;
      loop.quit ();
    });

    loop.run ();
    assert_true (resumed);
  });

  Test.add_func ("/core/GameDb/ensure_loaded/multiple_waiters", () => {
    var db = new GameDb ();
    var loop = new MainLoop ();
    var resumed = 0;

    for (var i = 0; i < 3; i++) {
      db.ensure_loaded.begin ((obj, res) => {
        db.ensure_loaded.end (res);
        resumed++;

        if (resumed == 3)
          loop.quit ();
      });
    }

    db.finish_loading ();
    loop.run ();
    assert_cmpint (resumed, EQ, 3);
  });

  Test.add_func ("/core/GameDb/add_game/duplicate_generic_rejected", () => {
    var db = new GameDb ();
    db.add_game (make_game ("generic-source", "source", true));

    Test.expect_message (Config.LOG_DOMAIN, LEVEL_WARNING, "*duplicate generic*");
    db.add_game (make_game ("another-generic", "source", true));
  });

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

  Test.add_func ("/core/GameDb/resolve/layering", () => {
    var db = new GameDb ();

    db.add_game (load_game ("""
[Game]
id = generic-source
protocol = source

[Info]
game-name = inf["game"]
game-mode = inf["mode"]
"""));

    db.add_game (load_game ("""
[Game]
id = cs2
protocol = source

[Match]
inf.appid = 730

[Info]
game-name = "Counter-Strike 2"
"""));

    db.finish_loading ();

    var details = new ServerDetails ();
    details["appid"] = "730";
    details["game"] = "from-generic";
    details["mode"] = "casual";

    var sinfo = new ServerInfo ();
    assert_true (db.resolve ("source", sinfo, details));
    assert_cmpstr (sinfo.game_id, EQ, "cs2");
    assert_cmpstr (sinfo.game_name, EQ, "Counter-Strike 2");
    assert_cmpstr (sinfo.game_mode, EQ, "casual");

    // Second resolve hits the cache; must not use-after-free.
    var sinfo2 = new ServerInfo ();
    assert_true (db.resolve ("source", sinfo2, details));
    assert_cmpstr (sinfo2.game_id, EQ, "cs2");
    assert_cmpstr (sinfo2.game_name, EQ, "Counter-Strike 2");
    assert_cmpstr (sinfo2.game_mode, EQ, "casual");
  });

  Test.add_func ("/core/GameDb/resolve/cache_is_per_protocol", () => {
    var db = new GameDb ();
    db.add_game (make_game ("first", "gamespy"));
    db.add_game (make_game ("second", "gamespy2"));
    db.add_game (make_game ("generic-gamespy3", "gamespy3", true));
    db.finish_loading ();

    var details = new ServerDetails ();
    details["hostname"] = "Shared server";
    var sinfo = new ServerInfo ();
    assert_true (db.resolve ("gamespy", sinfo, details));
    assert_cmpstr (sinfo.game_id, EQ, "first");
    assert_true (db.resolve ("gamespy2", sinfo, details));
    assert_cmpstr (sinfo.game_id, EQ, "second");
    assert_true (db.resolve ("gamespy3", sinfo, details));
    assert_cmpstr (sinfo.game_id, EQ, "generic-gamespy3");
    assert_false (db.resolve ("gamespy4", sinfo, details));
    assert_true (db.resolve ("gamespy", sinfo, details));
    assert_cmpstr (sinfo.game_id, EQ, "first");
  });

  Test.add_func ("/core/GameDb/resolve/generic_only", () => {
    var db = new GameDb ();

    db.add_game (load_game ("""
[Game]
id = generic-source
protocol = source

[Info]
game-name = inf["game"]
"""));

    db.finish_loading ();

    var details = new ServerDetails ();
    details["game"] = "Some Mod";

    var sinfo = new ServerInfo ();
    assert_true (db.resolve ("source", sinfo, details));
    assert_cmpstr (sinfo.game_id, EQ, "generic-source");
    assert_cmpstr (sinfo.game_name, EQ, "Some Mod");
  });

  Test.add_func ("/core/GameDb/resolve/no_match_no_generic", () => {
    var db = new GameDb ();

    db.add_game (load_game ("""
[Game]
id = cs2
protocol = source

[Match]
inf.appid = 730
"""));
    db.finish_loading ();

    var details = new ServerDetails ();
    details["appid"] = "1";

    var sinfo = new ServerInfo ();
    assert_false (db.resolve ("source", sinfo, details));
  });

  Test.add_func ("/core/GameDb/resolve/most_specific_wins", () => {
    var db = new GameDb ();

    db.add_game (load_game ("""
[Game]
id = by-pattern
protocol = source

[Match]
inf.appid = regex("(730)", inf["appid"])
"""));
    db.add_game (load_game ("""
[Game]
id = by-literal
protocol = source

[Match]
inf.appid = 730
"""));
    db.finish_loading ();

    var details = new ServerDetails ();
    details["appid"] = "730";

    var sinfo = new ServerInfo ();
    assert_true (db.resolve ("source", sinfo, details));
    assert_cmpstr (sinfo.game_id, EQ, "by-literal");
  });

  Test.add_func ("/core/GameDb/resolve/ambiguity_warns_and_resolves_by_id", () => {
    var db = new GameDb ();

    db.add_game (load_game ("""
[Game]
id = zebra
protocol = source

[Match]
inf.appid = 730
"""));
    db.add_game (load_game ("""
[Game]
id = aardvark
protocol = source

[Match]
inf.appid = 730
"""));
    db.finish_loading ();

    var details = new ServerDetails ();
    details["appid"] = "730";

    Test.expect_message (null, LEVEL_WARNING, "*ambiguous game match*");

    var sinfo = new ServerInfo ();
    assert_true (db.resolve ("source", sinfo, details));
    assert_cmpstr (sinfo.game_id, EQ, "aardvark");
  });

  Test.add_func ("/core/GameDb/get_plist_fields/generic_fallback", () => {
    var db = new GameDb ();

    db.add_game (load_game ("""
[Game]
id = generic-source
protocol = source

[Player]
Player = player,string,main
"""));

    db.add_game (load_game ("""
[Game]
id = cs2
protocol = source

[Match]
inf.appid = 730
"""));
    db.finish_loading ();

    var fields = db.get_plist_fields ("cs2");
    assert_nonnull (fields);
    assert_cmpint (fields.size, EQ, 1);
    assert_cmpstr (fields[0].title, EQ, "Player");

    assert_null (db.get_plist_fields ("unknown"));
    assert_null (db.get_plist_fields (null));
  });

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
game-version = coalesce(inf["version"], inf["shortversion"])
server-name = coalesce(inf["sv_hostname"], inf["hostname"])
map = inf["mapname"]
num-players = inf["num_players"]
max-players = coalesce(inf["sv_maxclients"], inf["maxclients"])
private = inf["g_needpass"]
"""));
    db.finish_loading ();

    var sinfo = new ServerInfo ();
    var details = new ServerDetails ();
    details["gamename"] = "unknown-mod";
    details["g_gametype"] = "0";
    details["version"] = "Q3 1.32b";
    details["sv_hostname"] = "^1Red ^7Server";
    details["mapname"] = "q3dm17";
    details["num_players"] = "2";
    details["sv_maxclients"] = "16";
    details["g_needpass"] = "0";

    assert_true (db.resolve ("quake3", sinfo, details));
    assert_cmpstr (sinfo.game_id, EQ, "generic-quake3");
    assert_cmpstr (sinfo.game_name, EQ, "unknown-mod");
    assert_cmpstr (sinfo.map, EQ, "q3dm17");
    assert_cmpint (sinfo.num_players, EQ, 2);
    assert_cmpint (sinfo.max_players, EQ, 16);
    assert_false (sinfo.@private);
    assert_cmpstr (sinfo.server_name, EQ, "^1Red ^7Server");
    assert_null (sinfo.server_name_markup);
    assert_cmpstr (sinfo.server_name_clean, EQ, "^1Red ^7Server");
  });

  Test.add_func ("/core/GameDb/resolve/quake2_generic_baseline", () => {
    var db = new GameDb ();
    db.add_game (load_game ("""
[Game]
id = generic-quake2
protocol = quake2
port = 27910

[Info]
server-name = coalesce(inf["hostname"], inf["sv_hostname"])
game-name = inf["gamename"]
game-mode = inf["g_gametype"]
game-version = coalesce(inf["version"], inf["shortversion"])
map = inf["mapname"]
num-players = inf["num_players"]
max-players = coalesce(inf["maxclients"], inf["sv_maxclients"])
private = inf["g_needpass"]
"""));
    db.finish_loading ();

    var sinfo = new ServerInfo ();
    var details = new ServerDetails ();
    details["hostname"] = "Q2 Test Server";
    details["gamename"] = "baseq2";
    details["g_gametype"] = "ffa";
    details["version"] = "3.20";
    details["mapname"] = "q2dm1";
    details["num_players"] = "3";
    details["maxclients"] = "16";
    details["g_needpass"] = "0";

    assert_true (db.resolve ("quake2", sinfo, details));
    assert_cmpstr (sinfo.game_id, EQ, "generic-quake2");
    assert_cmpstr (sinfo.server_name, EQ, "Q2 Test Server");
    assert_cmpstr (sinfo.game_name, EQ, "baseq2");
    assert_cmpstr (sinfo.map, EQ, "q2dm1");
    assert_cmpint (sinfo.num_players, EQ, 3);
    assert_cmpint (sinfo.max_players, EQ, 16);
    assert_false (sinfo.@private);
  });

  Test.add_func ("/core/GameDb/resolve/gamespy_generic_baseline", () => {
    var db = new GameDb ();
    db.add_game (load_game ("""
[Game]
id = generic-gamespy
protocol = gamespy
port = 7777

[Info]
server-name = inf["hostname"]
num-players = inf["numplayers"]
max-players = inf["maxplayers"]
map = coalesce(inf["mapname"], inf["maptitle"])
game-name = coalesce(inf["gamename"], inf["game_id"])
game-version = coalesce(inf["gamever"], inf["version"])
game-mode = coalesce(inf["gametype"], inf["gamemode"])
private = inf["password"]
secure = inf["sv_punkbuster"]
"""));
    db.finish_loading ();

    var sinfo = new ServerInfo ();
    var details = new ServerDetails ();
    details["hostname"] = "UT Server";
    details["numplayers"] = "4";
    details["maxplayers"] = "16";
    details["mapname"] = "Facing Worlds";
    details["gamename"] = "ut";
    details["gamever"] = "436";
    details["gametype"] = "0";
    details["password"] = "1";
    details["sv_punkbuster"] = "0";

    assert_true (db.resolve ("gamespy", sinfo, details));
    assert_cmpstr (sinfo.game_id, EQ, "generic-gamespy");
    assert_cmpstr (sinfo.server_name, EQ, "UT Server");
    assert_cmpstr (sinfo.game_name, EQ, "ut");
    assert_cmpstr (sinfo.map, EQ, "Facing Worlds");
    assert_cmpint (sinfo.num_players, EQ, 4);
    assert_cmpint (sinfo.max_players, EQ, 16);
    assert_true (sinfo.@private);
    assert_false (sinfo.secure);
  });

  Test.add_func ("/core/GameDb/resolve/ase_generic_baseline", () => {
    var db = new GameDb ();
    db.add_game (load_game ("""
[Game]
id = generic-ase
protocol = ase
port = 22003

[Info]
game-name = inf["game_name"]
game-version = inf["version"]
game-mode = inf["game_type"]
server-name = inf["server_name"]
map = inf["map"]
num-players = inf["num_players"]
max-players = inf["max_players"]
private = inf["private"]
"""));
    db.finish_loading ();

    var sinfo = new ServerInfo ();
    var details = new ServerDetails ();
    details["game_name"] = "mta";
    details["version"] = "1.5.8";
    details["game_type"] = "mta";
    details["server_name"] = "MTA Test";
    details["map"] = "San Fierro";
    details["num_players"] = "12";
    details["max_players"] = "32";
    details["private"] = "0";

    assert_true (db.resolve ("ase", sinfo, details));
    assert_cmpstr (sinfo.game_id, EQ, "generic-ase");
    assert_cmpstr (sinfo.game_name, EQ, "mta");
    assert_cmpstr (sinfo.server_name, EQ, "MTA Test");
    assert_cmpstr (sinfo.map, EQ, "San Fierro");
    assert_cmpint (sinfo.num_players, EQ, 12);
    assert_cmpint (sinfo.max_players, EQ, 32);
    assert_false (sinfo.@private);
  });

  Test.add_func ("/core/GameDb/get_feature_protocol/generic_fallback", () => {
    var db = new GameDb ();

    db.add_game (load_game ("""
[Game]
id = generic-source
protocol = source

[Features]
console = source-console
"""));

    db.add_game (load_game ("""
[Game]
id = cs2
protocol = source

[Match]
inf.appid = 730
"""));
    db.finish_loading ();

    assert_cmpstr (db.get_feature_protocol ("cs2", ProtocolFeature.CONSOLE), EQ, "source-console");
    assert_null (db.get_feature_protocol ("unknown", ProtocolFeature.CONSOLE));
    assert_null (db.get_feature_protocol (null, ProtocolFeature.CONSOLE));
  });

  Test.run ();
  return 0;
}
