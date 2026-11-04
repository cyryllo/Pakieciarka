#!/usr/bin/env bash
# Odtwarza zrzuty ekranu do docs/img na przykładowych danych (nie rusza Twoich projektów).
# Wymaga: sesji graficznej, ImageMagick (magick), poppler-utils (pdftoppm).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
cargo build -q -p pakieciarka
BIN="$ROOT/target/debug/pakieciarka"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP:?}"' EXIT
scripts/docs-sample-data.sh "$TMP/home" >/dev/null
OK='"disclaimer_ok":1'

shot() { # nazwa [przewinięcie] -- argumenty programu
    local name=$1 scroll=$2; shift 2
    env -u XDG_DATA_HOME HOME="$TMP/home" PAKIECIARKA_SCROLL="$scroll" PAKIECIARKA_SCREENSHOT="$TMP/$name.ppm" \
        timeout 25 "$BIN" --rozmiar 1500x940 "$@" >/dev/null 2>&1 || true
    magick "$TMP/$name.ppm" -strip "PNG24:docs/img/$name.png"
    echo "  $name"
}

echo "==> zrzuty programu"
shot 01-kalkulator 0 --tab kalk --projekt ebike --widok "{$OK}"
shot 02-uklad-gora 0 --tab uklad --projekt ebike --widok "{$OK,\"sides\":\"Top\"}"
shot 03-uklad-dol 0 --tab uklad --projekt ebike --widok "{$OK,\"sides\":\"Bottom\"}"
shot 04-uklad-plaster 0 --tab uklad --projekt hulajnoga --widok "{$OK,\"sides\":\"Top\",\"show_spots\":true}"
shot 05-moduly 0 --tab moduly --projekt moduly --widok "{$OK}"
shot 06-gcode 0 --tab gcode --projekt wkretarka --widok "{$OK}"
shot 07-baza 0 --tab baza --projekt ebike --widok "{$OK}"
shot 08-projekty 0 --tab projekty --projekt ebike --widok "{$OK}"
shot 09-nowe-ogniwo 0 --tab ogniwo --projekt ebike --widok "{$OK}"
shot 12-zastrzezenia 0 --tab kalk --projekt ebike
shot 13-bms-lista 0 --tab bms --projekt ebike --widok "{$OK}"
shot 14-bms-schemat 450 --tab bms --projekt narzedzie --widok "{$OK}"
shot 15-mapa-ciepla 0 --tab uklad --projekt magazyn --widok "{$OK,\"sides\":\"Bottom\",\"heatmap\":true}"
shot 16-mapa-ciepla-wyniki 1240 --tab uklad --projekt magazyn --widok "{$OK,\"sides\":\"Bottom\",\"heatmap\":true}"

echo "==> podgląd PDF"
PAKIECIARKA_PDF_OUT="$TMP" cargo test -q -p pakieciarka pdf >/dev/null
pdftoppm -r 90 -f 1 -l 1 -png "$TMP/10s4p.pdf" "$TMP/p1"
pdftoppm -r 90 -f 3 -l 3 -png "$TMP/10s4p.pdf" "$TMP/p3"
magick "$TMP"/p1-1.png -bordercolor '#888' -border 1 -strip docs/img/10-pdf-gora.png
magick "$TMP"/p3-3.png -bordercolor '#888' -border 1 -strip docs/img/11-pdf-lista.png
echo "==> gotowe: docs/img"
