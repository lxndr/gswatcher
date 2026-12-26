# Game Definition Files

## Overview

Game definition files are INI-formatted configuration files that define how Game Server Watcher recognizes and handles different games. These files contain information about game protocols, server matching rules, and data transformation expressions.

Query protocols fetch and parse server responses into a raw key-value **details** map. Game definitions—especially generic definitions per protocol—map those details into typed display fields via `[Info]` expressions. Protocols do not build the final `ServerInfo`; games own that mapping.

## Location

GSW searches for `.ini` files in descending order of priority.

1. The directory named by `GSW_GAMES_DIR`, if set.
2. The user's data directory, normally `~/.local/share/gswatcher/games/`.
3. Each system data directory in order, normally `/usr/local/share/gswatcher/games/` followed by `/usr/share/gswatcher/games/`.

Multiple files may define the same game ID, including files in the same directory. GSW reads filenames in byte order within each directory, uses the first valid definition and silently skips later duplicates. Invalid files leave the ID available.

Protocol scripts follow the same rules by protocol ID using `GSW_PROTOCOLS_DIR` and the `protocols/` subdirectory. Lua `require` searches by relative module path and uses the first file it can read and compile. Runtime errors propagate because the module may already have changed the Lua state.

## File Structure

Game definition files use standard INI format with the following sections:

### [Game] Section

The `[Game]` section contains basic game identification information:

```ini
[Game]
id = cs
protocol = source
port = 27015
qport-diff = 1
```

- `id`: A unique identifier for the game (used internally)
- `protocol`: The protocol used to query the game server (e.g., `source`, `quake3`, `gamespy4`)
- `port`: The default port number for the game server
- `qport-diff`: Optional port offset for query port (if different from game port)

### [Features] Section

The `[Features]` section defines additional features available for the game:

```ini
[Features]
console = source-console
```

- `console`: Specifies the console protocol to use for server administration

### [Match] Section

The `[Match]` section defines rules for identifying game servers:

```ini
[Match]
inf.appid = 730
inf.game = "Counter-Strike 2"
```

These rules match against server response data to determine if a server belongs to this game. The `inf` prefix refers to **protocol-native details keys** from the query response map. Protocols may add a small set of exception keys that are not on the wire as named fields but are still part of parsing that packet (today: Quake 2/3 `num_players` from the player-list length). Key fallbacks and display mapping belong in game definitions, not protocol scripts.

### Generic Game Definitions

A definition **without** a `[Match]` section is a *generic* definition for its protocol. GSW uses the first valid generic definition for each protocol. Shipped generics follow the naming convention `generic-<protocol>.ini`.

Each query protocol should ship a `generic-<protocol>.ini` whose `[Info]` section provides the **baseline sinfo mapping**—the display-field mapping that was formerly done inside protocol scripts. When a server is resolved, that generic mapping applies first. If a specific game also matches, its `[Info]` values override the generic's per key, its `[Player]` table (as a whole) replaces the generic's if present, and its id becomes the server's `game-id`. If no specific game matches, the server is identified as the generic game. Expressions always evaluate against their own file's custom map sections only.

If no generic definition exists for a protocol, the application logs a warning at startup. Queries still succeed, but `ServerInfo` remains empty or minimal until a generic (or matching specific game) provides `[Info]` mappings.

### [Info] Section

The `[Info]` section defines how to transform and display server information:

```ini
[Info]
game-name = "Counter-Strike 2"
game-mode = mapKeyword(inf["keywords"], ",", "Modes", "")
```

Values in this section can be literal strings or expressions that transform server data. Each key maps to a `ServerInfo` property. Expression results are strings that are coerced to the property type (`string`, `int`, or `bool`).

Integer fields use decimal notation, so `010` means 10. An empty, invalid, or out-of-range integer leaves the default or inherited value in place. For booleans, only `1`, `true`, `yes`, and `on` (case-sensitive) are true.

### [Player] Section

The `[Player]` section defines how player list fields are displayed. Player rows and default column definitions still come from the protocol; when a game or generic definition includes `[Player]`, that table **replaces** the protocol's field list as a whole (generic first, then specific override if present).

```ini
[Player]
Player = player,string,main
```

Format: `Display Name = field_name,field_type,optional_main_indicator`

#### Field Types

- `string`: Text field
- `number`: Numeric field
- `duration`: Duration field (time duration in seconds, automatically formatted as HH:MM:SS)

#### Main Indicator

The third field (optional) indicates if this is the main player field for display purposes. Only one player field should be marked as `main`.

### [Extra] Section

The `[Extra]` section contains additional metadata:

```ini
[Extra]
release-year = 2023
icon-source = https://example.com/icon.png
```

### Custom Mapping Sections

Additional sections can be defined to create lookup tables for use with expressions:

```ini
[Modes]
competitive = Competitive
```

## Expression Usage

Game definition files support expressions in the `[Info]` section and certain other contexts. These expressions allow for dynamic data transformation.

### Value Access

Access details keys using the `inf` object:

```
inf["field_name"]
```

For example:
```
game-mode = inf["g_gametype"]
```

Keys in `inf["..."]` are the raw names from the protocol's details map, not `ServerInfo` property names.

### Map Lookup Expression

Use the `Modes[inf["g_gametype"]]` syntax to look up values in custom sections:

```
game-mode = Modes[inf["g_gametype"]]
```

This looks up the value of `inf["g_gametype"]` in the `[Modes]` section and returns the corresponding mapped value.

### Function Expressions

#### regex() Function

The `regex()` function extracts information using regular expressions:

```
game-mode = regex("^L4D - ([a-zA-z-]+)", inf["game"])
```

Syntax: `regex(pattern, input)`
- `pattern`: Regular expression with capturing groups
- `input`: String to apply the regex to
- Returns the content of the first capturing group, or empty string if no match

#### mapKeyword() Function

The `mapKeyword()` function maps keywords to display values:

```
game-mode = mapKeyword(inf["keywords"], ",", "Modes", "")
```

Syntax: `mapKeyword(keywords, delimiter, map_section, default)`
- `keywords`: String containing keywords to check
- `delimiter`: Character used to separate keywords
- `map_section`: Section name to look up values in
- `default`: Default value if no match is found

#### toMarkup() Function

The `toMarkup()` function converts Quake-style color codes to Pango markup. The generic Quake 3 definition saves the original hostname so that text such as `^1` stays literal in unidentified games.

```ini
server-name = coalesce(inf["sv_hostname"], inf["hostname"])
```

Games opt into color formatting in their own `[Info]` section. Call of Duty formats `sv_hostname` directly. Quake III Arena also falls back to `hostname`. GSW displays the formatted name and saves the original.

```ini
server-name-markup = toMarkup(inf["sv_hostname"], "quake-color-code")
```

Syntax: `toMarkup(input, transformation_type)`
- `input`: String to transform
- `transformation_type`: Type of transformation to apply

##### quake-color-code Transformation

The `quake-color-code` transformation converts Quake-style color codes (using `^` followed by a digit 0-8) into Pango markup with colored text:

- `^0` - Black
- `^1` - Red
- `^2` - Green
- `^3` - Yellow
- `^4` - Blue
- `^5` - Cyan
- `^6` - Magenta
- `^7` - White
- `^8` - Orange

This is useful for displaying server names or other text that contains color codes from games that use Quake-style coloring.

#### coalesce() Function

The `coalesce()` function returns the first argument that evaluates to a non-empty string. Missing map keys and empty strings are skipped.

```
server-name = coalesce(inf["hostname"], inf["sv_hostname"])
map = coalesce(inf["mapname"], inf["maptitle"])
```

Syntax: `coalesce(expr1, expr2, ...)`
- At least two arguments
- Returns the first non-empty result, or an empty string if every argument is missing or empty

Use this for protocol-native key fallbacks in `[Info]` instead of inventing unified keys in protocol scripts.

### Or Expression (used only for matching)

Multiple values can be matched using the `or` operator:

```
inf.game = "game1" or "game2" or "game3"
```

This allows matching if the server's game field equals any of the specified values.

## Conflict Resolution

When multiple game definitions could potentially match the same server, Game Server Watcher uses a conflict resolution mechanism:

### Matching Process

1. **Protocol Matching**: First, the system filters games that use the same protocol as the server response
2. **Rule Matching**: For each game definition, all `[Match]` rules are evaluated against the server's response data
3. **Specificity Calculation**: Each game definition gets a specificity tuple based on the kinds of its matching rules
4. **Priority Selection**: The game with the highest specificity is selected

### Specificity System

Each game definition gets a specificity tuple `(exact, alternatives, patterns)` counting its `[Match]` rules by kind:

- **exact** — rules comparing a field to a literal value (`inf.appid = 730`)
- **alternatives** — rules using `or` between literal values
- **patterns** — rules using functions such as `regex()` or non-literal expressions

Tuples are compared left to right: a definition with more exact rules always outranks one with fewer, regardless of the other counts. If two matching definitions have identical specificity, a warning is logged and the definition with the lexicographically smaller id is selected.

## Examples

### Simple Game Definition (Counter-Strike)

```ini
[Game]
id = cs
protocol = source
port = 27015

[Features]
console = source-console

[Match]
inf.folder = "cstrike"
inf.game = "Counter-Strike"

[Info]
game-name = "Counter-Strike"
```

### Complex Game Definition (OpenArena with Mapping)

```ini
[Game]
id = openarena
protocol = quake3
port = 27960

[Match]
inf.gamename = "baseoa"

[Info]
game-name = "OpenArena"
game-mode = Modes[inf["g_gametype"]]

[Modes]
0 = Deathmatch
1 = Tournament
2 = Single Player Deathmatch
3 = Team Deathmatch
4 = Capture The Flag
5 = One Flag Capture
6 = Overload
7 = Harvester
8 = Elimination
9 = CTF Elimination
10 = Last Man Standing
11 = Double Domination
12 = Domination
```

### Game with Regex Expression (Left 4 Dead)

```ini
[Game]
id = l4d
protocol = source
port = 27015

[Features]
console = source-console

[Match]
inf.appid = 500

[Info]
game-name = "Left 4 Dead"
game-mode = regex("^L4D - ([a-zA-z-]+)", inf["game"])
```

### Game with Keyword Mapping (Counter-Strike 2)

```ini
[Game]
id = cs2
protocol = source
port = 27015

[Features]
console = source-console

[Match]
inf.appid = 730
inf.game = "Counter-Strike 2"

[Info]
game-name = "Counter-Strike 2"
game-mode = mapKeyword(inf["keywords"], ",", "Modes", "")

[Modes]
competitive = Competitive
```
