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

local Object = require("lib/classic")

---@class (exact) DataReader: Object
---@field buf Buffer
---@field pos integer
---@field lstring_includes_prefix? boolean Whether string lengths count the length byte. Defaults to false.
---@overload fun(buf: Buffer): DataReader
local DataReader = Object:extend()

---@package
---@param buf Buffer
function DataReader:new(buf)
  self.buf = buf
  self.pos = 1
end

function DataReader:__tostring()
  return "DataReader"
end

function DataReader:is_end()
  return self.pos > #self.buf
end

---@param length integer
function DataReader:skip(length)
  self.pos = self.pos + length
end

---@return integer
function DataReader:u8()
  local val, pos = string.unpack("I1", self.buf, self.pos)
  self.pos = pos
  return val
end

---@return integer
function DataReader:u16le()
  local val, pos = string.unpack("<I2", self.buf, self.pos)
  self.pos = pos
  return val
end

---@return integer
function DataReader:u16be()
  local val, pos = string.unpack(">I2", self.buf, self.pos)
  self.pos = pos
  return val
end

---@return integer
function DataReader:u32le()
  local val, pos = string.unpack("<I4", self.buf, self.pos)
  self.pos = pos
  return val
end

---@return integer
function DataReader:u32be()
  local val, pos = string.unpack(">I4", self.buf, self.pos)
  self.pos = pos
  return val
end

---@return integer
function DataReader:u64le()
  local val, pos = string.unpack("<I8", self.buf, self.pos)
  self.pos = pos
  return val
end

---@return integer
function DataReader:u64be()
  local val, pos = string.unpack(">I8", self.buf, self.pos)
  self.pos = pos
  return val
end

---@return integer
function DataReader:i8()
  local val, pos = string.unpack("i1", self.buf, self.pos)
  self.pos = pos
  return val
end

---@return integer
function DataReader:i16le()
  local val, pos = string.unpack("<i2", self.buf, self.pos)
  self.pos = pos
  return val
end

---@return integer
function DataReader:i16be()
  local val, pos = string.unpack(">i2", self.buf, self.pos)
  self.pos = pos
  return val
end

---@return integer
function DataReader:i32le()
  local val, pos = string.unpack("<i4", self.buf, self.pos)
  self.pos = pos
  return val
end

---@return integer
function DataReader:i32be()
  local val, pos = string.unpack(">i4", self.buf, self.pos)
  self.pos = pos
  return val
end

---@return integer
function DataReader:i64le()
  local val, pos = string.unpack("<i8", self.buf, self.pos)
  self.pos = pos
  return val
end

---@return integer
function DataReader:i64be()
  local val, pos = string.unpack(">i8", self.buf, self.pos)
  self.pos = pos
  return val
end

---@return number
function DataReader:f32le()
  local val, pos = string.unpack("<f", self.buf, self.pos)
  self.pos = pos
  return val
end

---@return number
function DataReader:f32be()
  local val, pos = string.unpack(">f", self.buf, self.pos)
  self.pos = pos
  return val
end

---@return number
function DataReader:f64le()
  local val, pos = string.unpack("<d", self.buf, self.pos)
  self.pos = pos
  return val
end

---@return number
function DataReader:f64be()
  local val, pos = string.unpack(">d", self.buf, self.pos)
  self.pos = pos
  return val
end

---@param length integer
---@return string
function DataReader:string(length)
  local val, pos = string.unpack("c" .. length, self.buf, self.pos)
  self.pos = pos
  return val
end

---@param includes_prefix? boolean Override the reader's length convention for this string.
---@return string
function DataReader:lstring(includes_prefix)
  if includes_prefix == nil then
    includes_prefix = self.lstring_includes_prefix
  end

  if includes_prefix then
    local size = self:u8()
    if size == 0 then
      error("invalid response: string length cannot be zero when it includes the prefix")
    end

    return self:string(size - 1)
  end

  local val, pos = string.unpack("s1", self.buf, self.pos)
  self.pos = pos
  return val
end

---@param delimiter? string
---@return string
function DataReader:zstring(delimiter)
  delimiter = delimiter or "\0"
  local pos = self.buf:find(delimiter, self.pos, true)

  if pos == nil then
    pos = #self.buf + 1
  end

  local val = self.buf:sub(self.pos, pos - #delimiter)
  self.pos = pos + #delimiter
  return val
end

---@return Buffer
function DataReader:data()
  local data = self.buf:sub(self.pos)
  self.pos = #self.buf
  return data
end

return DataReader
