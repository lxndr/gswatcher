---@meta

---@alias Buffer string Byte array.
---@alias Dictionary table<string, string>

---@alias ProtocolFeature 'query'|'console'
---@alias ProtocolTransport 'udp'|'tcp'

---@class (exact) ProtocolInfo
---@field id string Protocol ID.
---@field name string Protocol name.
---@field feature ProtocolFeature The feature that protocol implements.
---@field transport ProtocolTransport The transport that protocol uses.

---@class (exact) PlayerField
---@field title string
---@field kind "string"|"number"|"duration"
---@field field string

---@alias Player Dictionary

gsw = {
  ---@param data string
  send = function (data) end,

  ---@param details Dictionary
  sinfo = function (details) end,

  ---@param pfields PlayerField[]
  ---@param plist Dictionary[]
  plist = function (pfields, plist) end,
}
