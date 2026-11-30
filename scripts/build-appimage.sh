#!/usr/bin/env bash
# Buduje dist/Pakieciarka-<wersja>-x86_64.AppImage
# Binarka powstaje w kontenerze ubuntu:22.04 (glibc 2.35) → działa na Debianie 12, Ubuntu 22.04 i nowszych.
# Każdy build podbija ostatnią cyfrę wersji w Cargo.toml (0.1.4 -> 0.1.5); --no-bump pomija to.
# --native: binarka z tego komputera zamiast kontenera (szybciej, ale wymaga nowszego glibc).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

ARCH="x86_64"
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
TOOLS="$ROOT/target/tools"
APPIMAGETOOL="$TOOLS/appimagetool-$ARCH.AppImage"
APPDIR="$ROOT/target/AppDir"
OUT="$ROOT/dist/Pakieciarka-$VERSION-$ARCH.AppImage"

BIN="$(scripts/build-linux-binary.sh $NATIVE)"

if [[ ! -x "$APPIMAGETOOL" ]]; then
    echo "==> pobieram appimagetool"
    mkdir -p "$TOOLS"
    curl -fsSL -o "$APPIMAGETOOL" \
        "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-$ARCH.AppImage"
    chmod +x "$APPIMAGETOOL"
fi

echo "==> składam AppDir"
rm -rf "$APPDIR"
install -Dm755 "$BIN"                                "$APPDIR/usr/bin/pakieciarka"
install -Dm644 app/assets/pakieciarka.desktop        "$APPDIR/usr/share/applications/pakieciarka.desktop"
install -Dm644 app/assets/pakieciarka-256.png        "$APPDIR/usr/share/icons/hicolor/256x256/apps/pakieciarka.png"
install -Dm644 app/assets/pakieciarka.svg            "$APPDIR/usr/share/icons/hicolor/scalable/apps/pakieciarka.svg"
cp app/assets/pakieciarka.desktop "$APPDIR/pakieciarka.desktop"
cp app/assets/pakieciarka-256.png "$APPDIR/pakieciarka.png"
ln -s pakieciarka.png "$APPDIR/.DirIcon"
cat > "$APPDIR/AppRun" <<'RUN'
#!/bin/sh
HERE="$(dirname "$(readlink -f "$0")")"
exec "$HERE/usr/bin/pakieciarka" "$@"
RUN
chmod +x "$APPDIR/AppRun"

echo "==> appimagetool"
mkdir -p dist
rm -f "$OUT"
# --appimage-extract-and-run: działa także bez FUSE (np. w kontenerze)
ARCH="$ARCH" VERSION="$VERSION" "$APPIMAGETOOL" --appimage-extract-and-run --no-appstream "$APPDIR" "$OUT"

echo "==> gotowe: $OUT"
