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
 * Match specificity of a game definition, counted by rule kind.
 * Compared lexicographically: exact literal rules always outrank
 * or-alternative rules, which always outrank pattern rules.
 */
public struct Specificity {
  public int exact;
  public int alternatives;
  public int patterns;

  public int compare (Specificity other) {
    if (exact != other.exact)
      return exact - other.exact;

    if (alternatives != other.alternatives)
      return alternatives - other.alternatives;

    return patterns - other.patterns;
  }

  public string to_string () {
    return "(%d,%d,%d)".printf (exact, alternatives, patterns);
  }
}

public class Game {
  public string id;
  public string protocol;
  public bool is_generic;
  public uint16 port;
  public int16 qport_diff;
  public Specificity specificity;
  public Gee.Map<string, GameDef.MatchExpression> inf_matches = new Gee.HashMap<string, GameDef.MatchExpression> ();
  public Gee.Map<string, GameDef.EvaluatableExpression> inf = new Gee.HashMap<string, GameDef.EvaluatableExpression> ();
  public Gee.List<PlayerField> pfields = new Gee.ArrayList<PlayerField> ();
  public Gee.Map<ProtocolFeature, string> features = new Gee.HashMap<ProtocolFeature, string> ();
  public GameDef.ExpressionContext maps = new GameDef.ExpressionContext ();

  public Game (string id, string protocol) {
    this.id = id;
    this.protocol = protocol;
  }

  public bool matches (string protocol_id, ServerDetails details) {
    if (protocol != protocol_id)
      return false;

    var ctx = new GameDef.ExpressionContext ();
    ctx.set ("inf", details);

    foreach (var entry in inf_matches.entries) {
      try {
        var value = details.get (entry.key);

        if (value == null)
          return false;

        if (!entry.value.matches (ctx, value))
          return false;
      } catch (GameDef.ExpressionError err) {
        warning ("failed to evaluate value of '%s' for '%s': %s", entry.key, id, err.message);
        return false;
      }
    }

    return true;
  }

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
          // An exhausted coalesce() leaves the default or inherited value intact.
          if (evaluated.length == 0)
            continue;

          int64 parsed64;
          if (!int64.try_parse (evaluated, out parsed64, null, 10) ||
              parsed64 < int.MIN || parsed64 > int.MAX) {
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
}

}
