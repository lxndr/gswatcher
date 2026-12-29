#!/bin/sh
set -eu

url=https://dbip.mirror.framasoft.org/files/dbip-city-lite-2026-12.mmdb.gz
sha256=9d04994aff5295a26485012de9ef78510b62d2855f23b770f6934235afc12ae4

archive=$(mktemp)
trap 'rm -f "$archive"' EXIT
curl -fsSL --retry 3 "$url" -o "$archive"
echo "$sha256  $archive" | sha256sum -c -

mkdir -p "$1"
gzip -dc "$archive" > "$1/dbip-city-lite.mmdb"
