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

void add_match_rule (Game game, string key, string pattern) {
  try {
    var parser = new GameDef.ExpressionParser (pattern);
    var expr = parser.parse ();

    if (expr is GameDef.MatchExpression)
      game.inf_matches[key] = expr as GameDef.MatchExpression;
    else
      game.inf_matches[key] = new GameDef.EqualsExpression (expr as GameDef.EvaluatableExpression);
  } catch (Error err) {
    assert_no_error (err);
  }
}

void add_inf_rule (Game game, string sinfo_key, string pattern) {
  try {
    var parser = new GameDef.ExpressionParser (pattern);
    var expr = parser.parse ();
    assert_true (expr is GameDef.EvaluatableExpression);
    game.inf[sinfo_key] = (GameDef.EvaluatableExpression) expr;
  } catch (Error err) {
    assert_no_error (err);
  }
}

public static int main (string[] args) {
  Test.init (ref args);

  Test.add_func ("/core/Game/matches()/protocol_mismatch", () => {
    var game = new Game ("cs2", "source");
    add_match_rule (game, "appid", "730");

    var details = new ServerDetails ();
    details["appid"] = "730";

    assert_false (game.matches ("quake3", details));
  });

  Test.add_func ("/core/Game/matches()/no_rules", () => {
    var game = new Game ("generic", "source");
    var details = new ServerDetails ();

    assert_true (game.matches ("source", details));
  });

  Test.add_func ("/core/Game/matches()/single_literal_match", () => {
    var game = new Game ("cs2", "source");
    add_match_rule (game, "appid", "730");

    var details = new ServerDetails ();
    details["appid"] = "730";

    assert_true (game.matches ("source", details));
  });

  Test.add_func ("/core/Game/matches()/single_literal_no_match", () => {
    var game = new Game ("cs2", "source");
    add_match_rule (game, "appid", "730");

    var details = new ServerDetails ();
    details["appid"] = "240";

    assert_false (game.matches ("source", details));
  });

  Test.add_func ("/core/Game/matches()/all_rules_must_match", () => {
    var game = new Game ("cs2", "source");
    add_match_rule (game, "appid", "730");
    add_match_rule (game, "game", "\"Counter-Strike 2\"");

    var matching = new ServerDetails ();
    matching["appid"] = "730";
    matching["game"] = "Counter-Strike 2";

    assert_true (game.matches ("source", matching));

    var wrong_appid = new ServerDetails ();
    wrong_appid["appid"] = "240";
    wrong_appid["game"] = "Counter-Strike 2";

    assert_false (game.matches ("source", wrong_appid));

    var wrong_game = new ServerDetails ();
    wrong_game["appid"] = "730";
    wrong_game["game"] = "Counter-Strike";

    assert_false (game.matches ("source", wrong_game));
  });

  Test.add_func ("/core/Game/matches()/logical_or_rule", () => {
    var game = new Game ("example", "source");
    add_match_rule (game, "mode", "\"competitive\" or \"casual\"");

    var competitive = new ServerDetails ();
    competitive["mode"] = "competitive";

    assert_true (game.matches ("source", competitive));

    var casual = new ServerDetails ();
    casual["mode"] = "casual";

    assert_true (game.matches ("source", casual));

    var other = new ServerDetails ();
    other["mode"] = "deathmatch";

    assert_false (game.matches ("source", other));
  });

  Test.add_func ("/core/Game/matches()/missing_detail_key", () => {
    var game = new Game ("cs2", "source");
    add_match_rule (game, "appid", "730");

    var details = new ServerDetails ();

    assert_false (game.matches ("source", details));
  });

  Test.add_func ("/core/Game/matches()/expression_error_returns_false", () => {
    var game = new Game ("cs2", "source");
    add_match_rule (game, "appid", "inf[\"missing\"]");

    var details = new ServerDetails ();
    details["appid"] = "730";

    Test.expect_message (null, LEVEL_WARNING, "*failed to evaluate value of 'appid'*");
    assert_false (game.matches ("source", details));
  });

  Test.add_func ("/core/Game/enhance_sinfo()/sets_game_id", () => {
    var game = new Game ("cs2", "source");
    var sinfo = new ServerInfo ();
    var details = new ServerDetails ();

    game.enhance_sinfo (sinfo, details);

    assert_cmpstr (sinfo.game_id, EQ, "cs2");
  });

  Test.add_func ("/core/Game/enhance_sinfo()/literal_property", () => {
    var game = new Game ("cod", "quake3");
    add_inf_rule (game, "game-name", "\"Call of Duty\"");

    var sinfo = new ServerInfo ();
    var details = new ServerDetails ();

    game.enhance_sinfo (sinfo, details);

    assert_cmpstr (sinfo.game_id, EQ, "cod");
    assert_cmpstr (sinfo.game_name, EQ, "Call of Duty");
  });

  Test.add_func ("/core/Game/enhance_sinfo()/reads_inf_details", () => {
    var game = new Game ("example", "source");
    add_inf_rule (game, "map", "inf[\"mapname\"]");

    var sinfo = new ServerInfo ();
    var details = new ServerDetails ();
    details["mapname"] = "de_dust2";

    game.enhance_sinfo (sinfo, details);

    assert_cmpstr (sinfo.map, EQ, "de_dust2");
  });

  Test.add_func ("/core/Game/enhance_sinfo()/failed_expression_leaves_property", () => {
    var game = new Game ("cs2", "source");
    add_inf_rule (game, "game-name", "map[\"missing\"]");
    add_inf_rule (game, "map", "\"de_dust2\"");

    var sinfo = new ServerInfo () {
      game_name = "unchanged",
    };
    var details = new ServerDetails ();

    Test.expect_message (null, LEVEL_WARNING, "*failed to evaluate value of 'game-name'*");
    game.enhance_sinfo (sinfo, details);

    assert_cmpstr (sinfo.game_name, EQ, "unchanged");
    assert_cmpstr (sinfo.map, EQ, "de_dust2");
    assert_cmpstr (sinfo.game_id, EQ, "cs2");
  });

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

  Test.add_func ("/core/Game/enhance_sinfo()/decimal_player_counts", () => {
    var game = new Game ("example", "quake2");
    add_inf_rule (game, "num-players", "inf[\"num_players\"]");
    add_inf_rule (game, "max-players", "coalesce(inf[\"maxclients\"], inf[\"sv_maxclients\"])");

    var sinfo = new ServerInfo ();
    var details = new ServerDetails ();
    details["num_players"] = "08";
    game.enhance_sinfo (sinfo, details);
    assert_cmpint (sinfo.num_players, EQ, 8);
    assert_cmpint (sinfo.max_players, EQ, -1);

    details["maxclients"] = "010";
    game.enhance_sinfo (sinfo, details);
    assert_cmpint (sinfo.max_players, EQ, 10);

    details["maxclients"] = "";
    details["num_players"] = "0";
    game.enhance_sinfo (sinfo, details);
    assert_cmpint (sinfo.max_players, EQ, 10);
    assert_cmpint (sinfo.num_players, EQ, 0);
  });

  Test.add_func ("/core/Game/enhance_sinfo()/int_out_of_range_leaves_property", () => {
    var game = new Game ("example", "gamespy");
    add_inf_rule (game, "max-players", "inf[\"maxplayers\"]");
    var sinfo = new ServerInfo () { max_players = 16 };
    var details = new ServerDetails ();

    foreach (var value in new string[] { "2147483648", "4294967297", "-2147483649" }) {
      details["maxplayers"] = value;
      Test.expect_message (null, LEVEL_WARNING, "*invalid integer*");
      game.enhance_sinfo (sinfo, details);
      Test.assert_expected_messages ();
      assert_cmpint (sinfo.max_players, EQ, 16);
    }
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

  Test.run ();
  return 0;
}
