# Protocol Details / Game Sinfo Ownership — Design

Date: 2026-07-29
Scope: Query protocols (Lua + Vala bridge), `Querier` / `GameDb` sinfo path,
generic game definitions, docs. Player list path stays as today.

## Goals

- Protocols fetch and parse wire responses into a **single key→value map**
  (`ServerDetails`). They do not build typed `ServerInfo`.
- Game definitions **interpret** that map into display-ready `ServerInfo` via
  `[Info]`, layered generic → specific.
- Keep player rows and default player columns on the protocol; keep game
  `[Player]` as an optional whole-table override.
- Prefer generics as the protocol-level baseline mapper, without turning a
  missing generic into a hard query failure.

## Non-Goals

- Changing match / specificity rules or the expression language.
- Changing UI binding of details / sinfo / plist.
- Making `port` / `qport-diff` consumed by the app.
- Reworking `[Extra]` / icons.
- Console protocols (except where shared Lua helpers are touched).
- Changing who owns player **data** (still protocol).

## Ownership

| Concern | Owner |
|---|---|
| Wire query / parse packets | Protocol |
| Raw key→value map (`ServerDetails`) | Protocol via `gsw.sinfo(map)` |
| Typed display model (`ServerInfo`) | Game definitions (`[Info]`), generic then specific |
| Game identity / match | Game definitions (`[Match]`), unchanged |
| Player rows + default columns | Protocol via `gsw.plist(fields, players)` |
| Column title/type override | Game `[Player]` when present; else protocol fields |

## Data flow

```
Protocol Lua
  gsw.sinfo(details_map)           -- one map only
  gsw.plist(fields, players)       -- unchanged

Lua bridge
  → sinfo_update(details, empty ServerInfo)
  → plist_update(fields, players)

Querier.on_sinfo_updated
  game_db.resolve(protocol_id, sinfo, details)
    match → generic.enhance_sinfo → specific.enhance_sinfo
    set game-id
  emit details_update / sinfo_update

Querier.on_plist_updated
  unchanged: prefer game [Player], else protocol fields
```

Details keys remain **protocol-native** (`name`, `hostname`, `sv_hostname`,
`appid`, …). `[Match]` and `[Info]` already read `inf[...]` from details; that
becomes the only path into `ServerInfo`. Key fallbacks use `coalesce()` in
game definitions. Exception: a protocol may write packet-derived fields that
are not named keys on the wire (e.g. Quake 2/3 `num_players` from player-list
length) into the details map before `gsw.sinfo(map)`.

## API changes

### Lua

- `gsw.sinfo(map)` — single argument. Drop the second “normalized” table.
- Remove protocol-local `normalize_server_info` / shared `extract_server_info`
  (and similar) wherever they exist only to build that second table.
- `gsw.plist(fields, players)` — unchanged.

### Vala bridge / signals

- Bridge builds `ServerDetails` from the Lua map and constructs an empty
  `ServerInfo` for games to fill.
- Keep signal shape `sinfo_update(ServerDetails details, ServerInfo sinfo)` so
  `Querier` wiring stays stable; only the filler of `sinfo` moves.
- `plist_update` unchanged.

## Generics policy

**Intent:** every query protocol has a `generic-<protocol>` whose `[Info]`
owns the baseline mapping formerly done in Lua normalization.

- Expand existing `generic-source` and `generic-quake3` to full baselines
  (server name, map, player counts, flags, game name/version, etc. as
  applicable).
- Add generics for remaining query protocols: quake2, gamespy, gamespy2,
  gamespy3, gamespy4, ase.
- Specific games keep focusing on identity, markup, and modes; they need not
  re-map every common field unless they override it.

**Missing generic is not a runtime error:**

- **Load-time / packaging:** after `GameDb` loads, log a warning for each
  registered query protocol that has no generic. Treat as a packaging/dev gap
  (CI may later fail on it; not required for this change).
- **Runtime:** if resolve finds neither specific nor generic, the query still
  succeeds — details and players show; `ServerInfo` stays empty/minimal;
  server stays unidentified (same soft outcome as today when resolution
  fails).

**Players and generics:** generics are **not** required to define `[Player]`
for this redesign. Protocol fields remain the default; `[Player]` override
behavior is unchanged (specific’s table if present, else generic’s, else
protocol).

## Migration

Clean cut (Approach 1): change the Lua bridge and all query protocol scripts
together with expanded/new generics. Multiple commits are fine; one design.

Suggested order (so sinfo never goes blank mid-migration):

1. Expand/add generics with full baseline `[Info]` while protocols still emit
   normalized sinfo (layering already overlays game `[Info]` on top).
2. Switch the bridge to single-arg `gsw.sinfo` / empty `ServerInfo`, and strip
   normalized second tables from Lua protocols / shared helpers in the same
   change set.
3. Docs, load-time missing-generic warning, and tests.

## Testing

- Protocol unit tests already assert the raw details map from `sinfo_update`’s
  first argument — update Lua call sites to `gsw.sinfo(map)`; expectations for
  the details map should largely stand.
- Add or adjust tests that `GameDb.resolve` + generic `[Info]` produce the typed
  fields formerly filled in Lua (at least Source and Quake3; others as generics
  land).
- Player-list tests unchanged.
- Optional: assert load-time warning when a query protocol lacks a generic.

## Documentation

Update `docs/game-definition-files.md`:

- Protocols emit details only; generics own baseline sinfo mapping.
- Clarify that `[Player]` override behavior is unchanged.

## Error handling

| Situation | Behavior |
|---|---|
| Protocol parse / transport error | Unchanged (existing querier / protocol errors) |
| Successful query, no matching game and no generic | Soft degrade: details + players OK; empty/minimal sinfo; unidentified |
| Query protocol registered, no generic on disk | Warning at GameDb load; runtime soft-degrades as above |
| `[Info]` expression fails for a key | Leave that property alone (existing enhance behavior) |

## Relationship to prior work

Builds on the 2026-07-22 game module rework (`GameDb`, generics, specificity).
That work made generics a thin overlay on protocol-built sinfo. This design
makes generics (and specifics) the **sole** builders of sinfo from details.
