[![Organic - Made by Humans](https://img.shields.io/static/v1?label=Organic&message=Made+by+Humans&color=brightgreen)](https://github.com/lxndr/gswatcher)

Game Server Watcher is a simple application that helps you to monitor
the state of your favorite game servers and control remotely the servers of
your own. It also has a buddy list and can notify you if a buddy joins any of
servers.

![Game Server Watcher](https://raw.githubusercontent.com/lxndr/gswatcher/v1.7.5/docs/screenshots/01.png)

## Features

* Server list
* Buddy list
* Notifications when your buddy is on a server
* Multiple query protocols
* Remote console (Source Engine only)

## For users

This project isn't actively developed. If you have interest adding or updating support
for specific game, please, write a ticket. Also, feel free to fork and create a MR.

## Installation

### ArchLinux

https://aur.archlinux.org/packages/gswatcher

```
yay -S gswatcher
```

### FlatHub

https://flathub.org/apps/io.github.lxndr.gswatcher

```
flatpak install flathub io.github.lxndr.gswatcher
```

### Snap

https://snapcraft.io/gswatcher

```
sudo snap install gswatcher
```

### Windows

There are Windows portable builds available in Release section. Be warned that some features don't work like notifications.

### Server locations

Game Server Watcher looks up IPv4 and IPv6 addresses locally. Snap and Windows
portable builds include a city database. For other installations, put an
uncompressed `.mmdb` file in `~/.local/share/GeoIP/` or `/usr/share/GeoIP/`
and restart the app. Legacy `.dat` files are no longer supported.

The app tries city databases first, then country databases.

- `GeoIP2-City.mmdb`, `GeoLite2-City.mmdb`, `dbip-city-lite.mmdb`
- `GeoIP2-Country.mmdb`, `GeoLite2-Country.mmdb`, `dbip-country-lite.mmdb`

For the free [DB-IP City Lite](https://db-ip.com/db/download/ip-to-city-lite)
download, choose MMDB, decompress it and rename it to `dbip-city-lite.mmdb`.

## Development

Building requires `libmaxminddb` and ImageMagick 6 or later. Meson uses
`magick` or `convert` to generate icons. On Debian and Ubuntu, install
`libmaxminddb-dev` and `imagemagick`.

```sh
meson setup builddir
meson compile -C builddir
```

### Compile POT file

In build directory

```
meson compile gswatcher-pot
```

### Update PO file

In build directory

```
meson compile gswatcher-update-po
```

## Acknowledgements

Server locations use [MaxMind's libmaxminddb](https://maxmind.github.io/libmaxminddb/).
The bundled IP to City Lite database is provided by [DB-IP](https://db-ip.com/)
under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
