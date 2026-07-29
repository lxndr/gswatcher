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

struct CorrectTableItem {
  unowned string name;
  unowned string pattern;
  unowned string? result;
  Error? error;
}

public static int main (string[] args) {
  Test.init (ref args);

  CorrectTableItem[] CORRECT_TABLE = {
    { name: "string",           pattern: "\"plain string\"",                                        result: "plain string", error: null                                                                                                                                                              },
    { name: "string_malformed", pattern: "\"invalid string",                                        result: null,           error: new GameDef.ExpressionParserError.INVALID_TOKEN ("invalid token at position 16, expected string, integer, float or identifier")                                   },
    { name: "integer",          pattern: "12345",                                                   result: "12345",        error: null                                                                                                                                                              },
    { name: "float",            pattern: "123.45",                                                  result: "123.45",       error: null                                                                                                                                                              },
    { name: "map",              pattern: "map[\"key\"]",                                            result: "map value",    error: null                                                                                                                                                              },
    { name: "map_malformed",    pattern: "map[\"key\"",                                             result: null,           error: new GameDef.ExpressionParserError.INVALID_TOKEN ("failed to parse value: invalid token at position 9, expected ']'")                                              },
    { name: "map_unknown_name", pattern: "unknownMap[\"key\"]",                                     result: null,           error: new GameDef.ExpressionError.INVALID_MAP ("map 'unknownMap' does not exist")                                                                                       },
    { name: "map_unknown_key",  pattern: "map[\"unknownKey\"]",                                     result: null,           error: new GameDef.ExpressionError.INVALID_MAP ("key 'unknownKey' does not exist in map 'map'")                                                                          },
    { name: "regexp_fn",        pattern: "regex(\"user (\\\\d)\", \"user 1\")",                     result: "1",            error: null                                                                                                                                                              },
    { name: "mapKeyword_fn",    pattern: "mapKeyword(\"key,two,three\", \",\", \"map\", \"Four\")", result: "map value",    error: null                                                                                                                                                              },
    { name: "fn_unknown",       pattern: "unknownFn()",                                             result: null,           error: new GameDef.ExpressionParserError.INVALID_FUNCTION ("failed to parse function: unknown function 'unknownFn' at position 11, supported functions: regex, mapKeyword, toMarkup, coalesce") },
    { name: "fn_malformed",     pattern: "regex(\"user (\\\\d)\",",                                 result: null,           error: new GameDef.ExpressionParserError.INVALID_TOKEN ("invalid token at position 19, expected string, integer, float or identifier")                                   },
    { name: "fn_missing_arg",   pattern: "regex(\"user\")",                                         result: null,           error: new GameDef.ExpressionParserError.INVALID_FUNCTION ("regex() expects 2 arguments, got 1")                                                                         },
    { name: "fn_no_args",       pattern: "regex()",                                                 result: null,           error: new GameDef.ExpressionParserError.INVALID_FUNCTION ("regex() expects 2 arguments, got 0")                                                                         },
    { name: "coalesce_first",   pattern: "coalesce(\"one\", \"two\")",                              result: "one",          error: null                                                                                                                                                              },
    { name: "coalesce_skip_empty", pattern: "coalesce(\"\", \"two\")",                              result: "two",          error: null                                                                                                                                                              },
    { name: "coalesce_missing_key", pattern: "coalesce(map[\"missing\"], map[\"key\"])",            result: "map value",    error: null                                                                                                                                                              },
    { name: "coalesce_all_empty", pattern: "coalesce(\"\", map[\"missing\"])",                      result: "",             error: null                                                                                                                                                              },
    { name: "coalesce_one_arg", pattern: "coalesce(\"one\")",                                       result: null,           error: new GameDef.ExpressionParserError.INVALID_FUNCTION ("coalesce() expects at least 2 arguments, got 1")                                                             },
    { name: "coalesce_no_args", pattern: "coalesce()",                                              result: null,           error: new GameDef.ExpressionParserError.INVALID_FUNCTION ("coalesce() expects at least 2 arguments, got 0")                                                             },
    { name: "or_expr_one",      pattern: "\"one\" or \"two\"",                                      result: "one",          error: null                                                                                                                                                              },
    { name: "or_expr_two",      pattern: "\"one\" or \"two\"",                                      result: "two",          error: null                                                                                                                                                              },
    { name: "or_expr_three",    pattern: "\"one\" or \"two\" or 3",                                 result: "3",            error: null                                                                                                                                                              },
  };

  var ctx = new GameDef.ExpressionContext ();
  ctx["map"] = new Gee.HashMap<string, string> ();
  ctx["map"]["key"] = "map value";

  foreach (unowned var row in CORRECT_TABLE) {
    Test.add_data_func (@"/core/game/expression/$(row.name)", () => {
      try {
        var parser = new GameDef.ExpressionParser (row.pattern);
        var expression = parser.parse ();

        if (expression is GameDef.EvaluatableExpression) {
          var value = expression.eval (ctx);
          assert_cmpstr (value, EQ, row.result);
        }

        if (expression is GameDef.MatchExpression) {
          var result = ((GameDef.MatchExpression) expression).matches (ctx, row.result);
          assert_true (result);
        }
      } catch (Error error) {
        if (row.error == null) {
          assert_no_error (error);
        } else {
          assert_error (error, row.error.domain, row.error.code);
          assert_cmpstr (error.message, EQ, row.error.message);
        }
      }
    });
  }

  Test.add_func ("/core/game/expression/regex_invalid_literal_pattern", () => {
    try {
      GameDef.parse ("regex(\"[\", \"input\")");
      assert_not_reached ();
    } catch (GameDef.ExpressionParserError error) {
      assert_cmpint (error.code, EQ, GameDef.ExpressionParserError.INVALID_FUNCTION);
    } catch (Error error) {
      assert_no_error (error);
    }
  });

  Test.run ();
  return 0;
}
