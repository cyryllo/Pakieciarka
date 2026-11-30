#!/usr/bin/env bash
# Buduje dist/pakieciarka_<wersja>_amd64.deb dla repozytorium deb.cyryllo.pl i wydań na GitHubie.
# Binarka powstaje w kontenerze ubuntu:22.04 (glibc 2.35) → Debian 12, Ubuntu 22.04 i nowsze.
# Każdy build podbija ostatnią cyfrę wersji w Cargo.toml (0.1.4 -> 0.1.5); --no-bump pomija to.
# --native: binarka z tego komputera zamiast kontenera (tylko do testów — wymaga nowszego glibc).
# Instalacja: sudo apt install ./dist/pakieciarka_<wersja>_amd64.deb
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

ARCH="amd64"
VERSION="$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)"
BUMP=1
NATIVE=""
for a in "$@"; do
    case "$a" in
        --no-bump) BUMP="" ;;
        --native) NATIVE="--native" ;;
        *) echo "nieznana opcja: $a" >&2; exit 1 ;;
    esac
done
if [[ -n "$BUMP" ]]; then
    NEW="${VERSION%.*}.$(( ${VERSION##*.} + 1 ))"
    sed -i "0,/^version = \"$VERSION\"/s//version = \"$NEW\"/" Cargo.toml
    echo "==> wersja $VERSION -> $NEW"
    VERSION="$NEW"
fi

BIN="$(scripts/build-linux-binary.sh $NATIVE)"
# minimalna wersja glibc wynikająca z symboli binarki
GLIBC="$(objdump -T "$BIN" | grep -o 'GLIBC_[0-9.]*' | sed 's/GLIBC_//' | sort -Vu | tail -1)"
echo "==> binarka wymaga glibc >= $GLIBC"

PKG="$ROOT/target/deb/pakieciarka_${VERSION}_${ARCH}"
OUT="$ROOT/dist/pakieciarka_${VERSION}_${ARCH}.deb"

echo "==> składam pakiet"
rm -rf "${PKG:?}"
install -Dm755 "$BIN"                                "$PKG/usr/bin/pakieciarka"
install -Dm644 app/assets/pakieciarka.desktop        "$PKG/usr/share/applications/pakieciarka.desktop"
install -Dm644 app/assets/pakieciarka-256.png        "$PKG/usr/share/icons/hicolor/256x256/apps/pakieciarka.png"
for s in 32 48 64 128 512; do
    install -Dm644 "app/assets/icons/pakieciarka-$s.png" "$PKG/usr/share/icons/hicolor/${s}x${s}/apps/pakieciarka.png"
done
install -Dm644 app/assets/pakieciarka.svg            "$PKG/usr/share/icons/hicolor/scalable/apps/pakieciarka.svg"

DOC="$PKG/usr/share/doc/pakieciarka"
install -d "$DOC"
cat > "$DOC/copyright" <<COPY
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: Pakieciarka
Source: https://github.com/cyryllo/Pakieciarka

Files: *
Copyright: 2026 Cyryl Sochacki
License: GPL-3+
 This program is free software: you can redistribute it and/or modify
 it under the terms of the GNU General Public License as published by
 the Free Software Foundation, either version 3 of the License, or
 (at your option) any later version.
 .
 This program is distributed in the hope that it will be useful,
 but WITHOUT ANY WARRANTY; without even the implied warranty of
 MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 GNU General Public License for more details.
 .
 On Debian systems, the full text of the GNU General Public License
 version 3 can be found in /usr/share/common-licenses/GPL-3.
Comment:
 The binary embeds the Ubuntu Light font (Ubuntu Font Licence 1.0) and
 Hack, Noto Emoji fonts (SIL Open Font License 1.1) shipped with egui.
COPY
printf 'pakieciarka (%s) unstable; urgency=medium\n\n  * Wydanie %s — zob. https://github.com/cyryllo/Pakieciarka/releases\n\n -- %s  %s\n' \
    "$VERSION" "$VERSION" "Cyryl Sochacki <cyrylsochacki@gmail.com>" "$(LC_ALL=C date -R)" \
    | gzip -9n > "$DOC/changelog.Debian.gz"

install -d "$PKG/DEBIAN"
cat > "$PKG/DEBIAN/control" <<CTRL
Package: pakieciarka
Version: $VERSION
Section: electronics
Priority: optional
Architecture: $ARCH
Maintainer: Cyryl Sochacki <cyrylsochacki@gmail.com>
Installed-Size: $(du -sk "$PKG/usr" | cut -f1)
Depends: libc6 (>= $GLIBC), libgcc-s1, libgl1, libegl1, libxkbcommon0, libwayland-client0 | libx11-6
Recommends: libwayland-egl1, libx11-xcb1, libxcursor1, libxi6, libxrandr2, libxkbcommon-x11-0, libdbus-1-3, xdg-desktop-portal, xdg-utils
Homepage: https://github.com/cyryllo/Pakieciarka
Description: battery pack designer for 18650/21700 cells
 Pakieciarka designs battery packs from cylindrical cells: pack calculator,
 nickel strip and balance-lead wiring diagrams, strip sizing, current
 distribution heat map, BMS selection and wiring, 1:1 PDF printouts for
 manual spot welding and G-code for a CNC spot welder (FluidNC / GRBL).
 .
 Interfejs po polsku. Konfigurator pakietów akumulatorów z rysunkami
 połączeń, drukiem PDF i generatorem G-code dla zgrzewarki.
CTRL
# stałe uprawnienia niezależnie od umask
find "$PKG" -type d -exec chmod 755 {} +
find "$PKG/usr/share" "$PKG/DEBIAN" -type f -exec chmod 644 {} +
(cd "$PKG" && find usr -type f -print0 | sort -z | xargs -0 md5sum > DEBIAN/md5sums)
chmod 644 "$PKG/DEBIAN/md5sums"

echo "==> dpkg-deb"
mkdir -p dist
dpkg-deb --root-owner-group -Zxz --build "$PKG" "$OUT" >/dev/null
echo "==> gotowe: $OUT"
