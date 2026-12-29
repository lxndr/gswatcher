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

[CCode (cheader_filename = "maxminddb.h", cprefix = "MMDB_", lower_case_cprefix = "MMDB_")]
namespace MMDB {
  public const int SUCCESS;
  public const uint32 MODE_MMAP;
  public const uint32 DATA_TYPE_UTF8_STRING;

  [CCode (cname = "MMDB_s", has_type_id = false, cprefix = "MMDB_")]
  public struct Database {
    public LookupResult lookup_string (string addr, out int gai_error, out int mmdb_error);
    public void close ();
  }

  [SimpleType]
  [CCode (cname = "MMDB_lookup_result_s", has_type_id = false)]
  public struct LookupResult {
    public bool found_entry;
    public Entry entry;
  }

  [CCode (cname = "MMDB_entry_s", has_type_id = false, cprefix = "MMDB_")]
  public struct Entry {
    public int get_value (out EntryData data, ...);
  }

  [CCode (cname = "MMDB_entry_data_s", has_type_id = false)]
  public struct EntryData {
    public bool has_data;
    public uint32 type;
    public uint32 data_size;
    public unowned string utf8_string;
  }

  public static int open (string filename, uint32 flags, out Database db);
}
