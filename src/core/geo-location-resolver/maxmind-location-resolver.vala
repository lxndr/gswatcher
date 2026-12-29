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

public class MaxMindLocationResolver : Object, GeoLocationResolver {
  private const string[] DATABASES = {
    "GeoIP/GeoIP2-City.mmdb",
    "GeoIP/GeoLite2-City.mmdb",
    "GeoIP/dbip-city-lite.mmdb",
    "GeoIP/GeoIP2-Country.mmdb",
    "GeoIP/GeoLite2-Country.mmdb",
    "GeoIP/dbip-country-lite.mmdb",
  };

  private MMDB.Database db;
  private bool is_open;

  public Error? init_error;

  construct {
    bool found = false;
    foreach (var name in DATABASES) {
      var filename = find_file_in_data_dirs (name);
      if (filename == null)
        continue;

      found = true;
      if (MMDB.open (filename, MMDB.MODE_MMAP, out db) == MMDB.SUCCESS) {
        is_open = true;
        return;
      }
    }

    init_error = new IOError.FAILED (found
      ? _("failed to load GeoIP database")
      : _("failed to find GeoIP database"));
    log (Config.LOG_DOMAIN, LEVEL_WARNING, "%s", init_error.message);
  }

  ~MaxMindLocationResolver () {
    if (is_open)
      db.close ();
  }

  private bool lookup (string addr, out MMDB.Entry entry) {
    entry = {};
    if (!is_open)
      return false;

    int gai_error, mmdb_error;
    var result = db.lookup_string (addr, out gai_error, out mmdb_error);
    if (gai_error != 0 || mmdb_error != MMDB.SUCCESS || !result.found_entry)
      return false;

    entry = result.entry;
    return true;
  }

  private static string? get_string (MMDB.Entry entry, string section, string field, string? language = null) {
    MMDB.EntryData data;
    if (entry.get_value (out data, section, field, language) != MMDB.SUCCESS ||
        !data.has_data || data.type != MMDB.DATA_TYPE_UTF8_STRING || data.data_size == 0)
      return null;

    // MMDB strings point into the mapped file and have no trailing NUL.
    return data.utf8_string.substring (0, (long) data.data_size);
  }

  public string? country_code_by_ip (string addr) {
    MMDB.Entry entry;
    if (!lookup (addr, out entry))
      return "";

    return get_string (entry, "country", "iso_code") ?? "";
  }

  public string? location_by_ip (string addr) {
    MMDB.Entry entry;
    if (!lookup (addr, out entry))
      return "";

    var country = get_string (entry, "country", "names", "en");
    var city = get_string (entry, "city", "names", "en");
    if (country == null)
      return city ?? "";

    return city == null ? country : "%s, %s".printf (country, city);
  }
}

}
