-- Game Server Watcher
-- Copyright (C) 2010-2026 Alexander Burobin

-- This program is free software: you can redistribute it and/or modify
-- it under the terms of the GNU Affero General Public License as
-- published by the Free Software Foundation, either version 3 of the
-- License, or (at your option) any later version.

-- This program is distributed in the hope that it will be useful,
-- but WITHOUT ANY WARRANTY; without even the implied warranty of
-- MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
-- GNU Affero General Public License for more details.

-- You should have received a copy of the GNU Affero General Public License
-- along with this program.  If not, see <https://www.gnu.org/licenses/>.

local DataReader = require("lib/DataReader")
local concat_tables = require("lib/concat_tables")

---@type ProtocolInfo
protocol = {
  id = "ase",
  name = "All-Seeing Eye",
  feature = "query",
  transport = "udp",
}

function query()
  gsw.send("s")
end

---@param r DataReader
---@return Dictionary
local function read_general_info(r)
  return {
    game_name = r:lstring(),
    port = r:lstring(),
    server_name = r:lstring(),
    game_type = r:lstring(),
    map = r:lstring(),
    version = r:lstring(),
    private = r:lstring(),
    num_players = r:lstring(),
    max_players = r:lstring(),
  }
end

---@param r DataReader
---@return Dictionary
local function read_key_values(r)
  local info = {}

  while not r:is_end() do
    local key = r:lstring()

    if key == "" then
      break
    end

    info[key] = r:lstring()
  end

  return info
end

-- Each flag bit selects one string in this order.
---@type PlayerField[]
local pfields = {
  { title = "Name",  field = "name",  kind = "string", main = true },
  { title = "Team",  field = "team",  kind = "string" },
  { title = "Skin",  field = "skin",  kind = "string" },
  { title = "Score", field = "score", kind = "number" },
  { title = "Ping",  field = "ping",  kind = "number" },
  { title = "Time",  field = "time",  kind = "duration" },
}

---@param r DataReader
---@return Dictionary[]
local function read_player_list(r)
  local players = {}

  while not r:is_end() do
    local player = {}
    local flags = r:u8()

    for i, column in ipairs(pfields) do
      if (flags & (1 << (i - 1))) ~= 0 then
        player[column.field] = r:lstring()
      end
    end

    table.insert(players, player)
  end

  return players
end

---@param data Buffer
function process(data)
  local r = DataReader(data)
  r.lstring_includes_prefix = true
  local sig = r:string(4)

  if sig ~= "EYE1" then
    error("invalid response: not All-Seeing Eye")
  end

  -- Also accept payload-only lengths supported by the original reader.
  local ok, general_info = pcall(read_general_info, r)
  if not ok or not general_info.port:match("^%d+$") then
    r = DataReader(data)
    r:skip(4)
    general_info = read_general_info(r)
  end

  local values = read_key_values(r)
  local details = concat_tables(general_info, values)
  local players = read_player_list(r)

  gsw.sinfo(details)
  gsw.plist(pfields, players)
end
