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

private void install_database (string fixture, string filename) {
  var dir = File.new_build_filename (Environment.get_user_data_dir (), "GeoIP");
  try {
    if (!dir.query_exists ())
      dir.make_directory_with_parents ();

    var source = File.new_for_path (Test.build_filename (DIST, fixture));
    source.copy (dir.get_child (filename), FileCopyFlags.NONE);
  } catch (Error err) {
    assert_no_error (err);
  }
}

public static int main (string[] args) {
  Test.init (ref args, "isolate_dirs");

  Test.add_func ("/core/MaxMindLocationResolver/city", () => {
    install_database ("GeoLite2-Country-Test.mmdb", "GeoLite2-Country.mmdb");
    install_database ("GeoLite2-City-Test.mmdb", "GeoLite2-City.mmdb");
    var resolver = new MaxMindLocationResolver ();
    assert_no_error (resolver.init_error);

    assert_cmpstr (resolver.country_code_by_ip ("2.125.160.217"), EQ, "GB");
    assert_cmpstr (resolver.location_by_ip ("2.125.160.217"), EQ, "United Kingdom, Boxford");
    assert_cmpstr (resolver.location_by_ip ("89.160.20.112"), EQ, "Sweden, Linköping");
    assert_cmpstr (resolver.country_code_by_ip ("2001:480::1"), EQ, "US");
    assert_cmpstr (resolver.location_by_ip ("2001:480::1"), EQ, "United States, San Diego");
    assert_cmpstr (resolver.location_by_ip ("67.43.156.1"), EQ, "Bhutan");
  });

  Test.add_func ("/core/MaxMindLocationResolver/country_fallback", () => {
    install_database ("LICENSE", "GeoIP2-City.mmdb");
    install_database ("GeoLite2-Country-Test.mmdb", "GeoLite2-Country.mmdb");
    var resolver = new MaxMindLocationResolver ();
    assert_no_error (resolver.init_error);

    assert_cmpstr (resolver.country_code_by_ip ("2.125.160.217"), EQ, "GB");
    assert_cmpstr (resolver.location_by_ip ("2.125.160.217"), EQ, "United Kingdom");
  });

  Test.add_func ("/core/MaxMindLocationResolver/unknown", () => {
    install_database ("GeoLite2-City-Test.mmdb", "GeoIP2-City.mmdb");
    var resolver = new MaxMindLocationResolver ();
    assert_no_error (resolver.init_error);

    string[] addresses = { "invalid", "127.0.0.1", "2a02:d500::1" };
    foreach (var address in addresses) {
      assert_cmpstr (resolver.country_code_by_ip (address), EQ, "");
      assert_cmpstr (resolver.location_by_ip (address), EQ, "");
    }
  });

  Test.add_func ("/core/MaxMindLocationResolver/missing_database", () => {
    Test.expect_message (Config.LOG_DOMAIN, LEVEL_WARNING, "*failed to find GeoIP database*");
    var resolver = new MaxMindLocationResolver ();
    Test.assert_expected_messages ();
    assert_true (resolver.init_error != null);
    assert_cmpstr (resolver.country_code_by_ip ("2.125.160.217"), EQ, "");
    assert_cmpstr (resolver.location_by_ip ("2.125.160.217"), EQ, "");
  });

  Test.add_func ("/core/MaxMindLocationResolver/invalid_database", () => {
    install_database ("LICENSE", "dbip-city-lite.mmdb");
    Test.expect_message (Config.LOG_DOMAIN, LEVEL_WARNING, "*failed to load GeoIP database*");
    var resolver = new MaxMindLocationResolver ();
    Test.assert_expected_messages ();
    assert_true (resolver.init_error != null);
    assert_cmpstr (resolver.location_by_ip ("2.125.160.217"), EQ, "");
  });

  return Test.run ();
}
