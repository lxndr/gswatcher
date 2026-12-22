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

namespace Gsw.GameDef {

public errordomain ExpressionError {
  INVALID_MAP,
  INVALID_FUNCTION,
}

public class ExpressionContext : HashMap<string, Map<string, string>> {}

public abstract class Expression : Object {}

public interface EvaluatableExpression : Expression {
  public abstract string eval (ExpressionContext ctx) throws ExpressionError;
}

/**
 * An expression that evaluates to a literal string value.
 *
 * Example: "hello world"
 */
class LiteralExpression : Expression, EvaluatableExpression {
  private string value = "";

  public LiteralExpression (string value) {
    this.value = value;
  }

  public string eval (ExpressionContext ctx) throws ExpressionError {
    return value;
  }
}

/**
 * An expression that evaluates to a value from a map in the context.
 *
 * Example: map["key"]
 */
class ValueExpression : Expression, EvaluatableExpression {
  private string map_name;
  private EvaluatableExpression key_expr;

  public ValueExpression (string map, EvaluatableExpression key_expr) {
    this.map_name = map;
    this.key_expr = key_expr;
  }

  public string eval (ExpressionContext ctx) throws ExpressionError {
    if (!ctx.has_key (map_name))
      throw new ExpressionError.INVALID_MAP ("map '%s' does not exist", map_name);

    var map = ctx[map_name];
    var key = key_expr.eval (ctx);

    if (!map.has_key (key))
      throw new ExpressionError.INVALID_MAP ("key '%s' does not exist in map '%s'", key, map_name);

    return map[key];
  }
}

/**
 * An abstract base class for function expressions.
 *
 * Example: fn(<expr1>, <expr2>, ...)
 */
abstract class FunctionExpression : Expression, EvaluatableExpression {
  private string name;
  private Gee.List<EvaluatableExpression> args;

  protected FunctionExpression (string name, Gee.List<EvaluatableExpression> args) {
    this.name = name;
    this.args = args;
  }

  public abstract string eval (ExpressionContext ctx) throws ExpressionError;

  protected EvaluatableExpression get_arg (int arg_index) throws ExpressionError {
    if (arg_index >= args.size)
      throw new ExpressionError.INVALID_FUNCTION ("missing argument %d", arg_index);

    return args[arg_index];
  }

  protected string eval_arg (ExpressionContext ctx, int arg_index) throws ExpressionError {
    try {
      var expression = get_arg (arg_index);
      return expression.eval (ctx);
    } catch (ExpressionError err) {
      throw new ExpressionError.INVALID_FUNCTION ("failed to evaluate argument %d of '%s()': %s", arg_index, name, err.message);
    }
  }
}

/**
 * An expression that evaluates to the result of applying a regular expression to an input string.
 *
 * The result is the first capture group of the match, or an empty string if there is no match.
 *
 * Example: regex(<pattern>, <input>)
 */
class RegexExpression : FunctionExpression {
  private Regex? compiled_regex;

  public RegexExpression (Gee.List<EvaluatableExpression> args) throws ExpressionParserError {
    base ("regex", args);

    if (args.size != 2) {
      throw new ExpressionParserError.INVALID_FUNCTION (
        "regex() expects 2 arguments, got %d", args.size
      );
    }

    if (args[0] is LiteralExpression) {
      string pattern;

      try {
        pattern = args[0].eval (new ExpressionContext ());
      } catch (ExpressionError err) {
        throw new ExpressionParserError.INVALID_FUNCTION ("failed to evaluate regex pattern: %s", err.message);
      }

      try {
        compiled_regex = new Regex (pattern);
      } catch (RegexError err) {
        throw new ExpressionParserError.INVALID_FUNCTION ("invalid regex pattern /%s/: %s", pattern, err.message);
      }
    }
  }

  public override string eval (ExpressionContext ctx) throws ExpressionError {
    var input = eval_arg (ctx, 1);
    var regex = compiled_regex ?? create_regex (eval_arg (ctx, 0));
    return match_regex (regex, input);
  }

  private Regex create_regex (string pattern) throws ExpressionError {
    try {
      return new Regex (pattern);
    } catch (RegexError err) {
      throw new ExpressionError.INVALID_FUNCTION ("failed to create regex for /%s/: %s", pattern, err.message);
    }
  }

  private string? match_regex (Regex regex, string input) {
    MatchInfo match_info;

    if (!regex.match (input, 0, out match_info))
      return "";

    return match_info.fetch (1);
  }
}

/**
 * An expression that evaluates to a value from a map in the context, based on a list of keywords.
 *
 * The keywords are split by a delimiter and looked up in the map in order. The first match is returned.
 * If there are no matches, a default value is returned.
 *
 * Example: mapKeyword("key1,key2,key3", ",", "map_name", "default_value")
 */
class MapKeywordExpression : FunctionExpression {
  public MapKeywordExpression (Gee.List<EvaluatableExpression> args) {
    base ("mapKeyword", args);
  }

  public override string eval (ExpressionContext ctx) throws ExpressionError {
    var keywords_str = eval_arg (ctx, 0);
    var delimiter = eval_arg (ctx, 1);
    var map_name = eval_arg (ctx, 2);
    var def = eval_arg (ctx, 3);

    if (keywords_str.length == 0)
      return def;

    if (map_name.length == 0)
      return def;

    if (!ctx.has_key (map_name))
      return def;

    var keywords = keywords_str.split (delimiter);
    var map = ctx[map_name];

    foreach (var keyword in keywords)
      if (map.has_key (keyword))
        return map[keyword];

    return def;
  }
}

/**
 * An expression that evaluates to a transformed version of an input string, based on a specified transformation type.
 *
 * Example: toMarkup(<input>, "quake-color-code")
 */
class ToMarkupExpression : FunctionExpression {
  public ToMarkupExpression (Gee.List<EvaluatableExpression> args) {
    base ("toMarkup", args);
  }

  public override string eval (ExpressionContext ctx) throws ExpressionError {
    var input = eval_arg (ctx, 0);
    var transformation_type = eval_arg (ctx, 1);

    switch (transformation_type) {
      case "quake-color-code":
        return parse_quake_color_codes (input);
      default:
        throw new ExpressionError.INVALID_FUNCTION ("unknown transformation type `%s`", transformation_type);
    }
  }
}

/**
 * Returns the first argument that evaluates to a non-empty string.
 * Arguments that throw (e.g. missing map keys) or evaluate to "" are skipped.
 * If every argument is empty or fails, returns "".
 *
 * Example: coalesce(inf["hostname"], inf["sv_hostname"])
 */
class CoalesceExpression : FunctionExpression {
  private int arg_count;

  public CoalesceExpression (Gee.List<EvaluatableExpression> args) throws ExpressionParserError {
    base ("coalesce", args);
    arg_count = args.size;

    if (arg_count < 2) {
      throw new ExpressionParserError.INVALID_FUNCTION (
        "coalesce() expects at least 2 arguments, got %d", arg_count
      );
    }
  }

  public override string eval (ExpressionContext ctx) throws ExpressionError {
    for (var i = 0; i < arg_count; i++) {
      try {
        var result = get_arg (i).eval (ctx);

        if (result.length > 0)
          return result;
      } catch (ExpressionError err) {
        // try next candidate
      }
    }

    return "";
  }
}

/**
 * The single source of truth for expression functions available in game
 * definitions.
 */
namespace Functions {

  public const string[] NAMES = { "regex", "mapKeyword", "toMarkup", "coalesce" };

  /**
   * Creates a function expression by name, or returns null if the name
   * is not a registered function.
   */
  public EvaluatableExpression? create (string name, Gee.List<EvaluatableExpression> args) throws ExpressionParserError {
    switch (name) {
      case "regex":
        return new RegexExpression (args);
      case "mapKeyword":
        return new MapKeywordExpression (args);
      case "toMarkup":
        return new ToMarkupExpression (args);
      case "coalesce":
        return new CoalesceExpression (args);
      default:
        return null;
    }
  }

}

}
