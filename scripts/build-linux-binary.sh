#!/usr/bin/env bash
# Buduje binarkę release dla Linuksa w kontenerze ubuntu:22.04 (glibc 2.35) i wypisuje jej ścieżkę.
# Dzięki temu .deb i AppImage działają na Debianie 12 / Ubuntu 22.04 i nowszych.
# --native: zwykły build na tym komputerze (binarka wymaga wtedy glibc tego systemu).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [[ "${1:-}" == "--native" ]]; then
    cargo build --release -p pakieciarka >&2
    echo "$ROOT/target/release/pakieciarka"
    exit 0
fi

IMAGE="pakieciarka-linux-builder:22.04"
if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
    echo "==> obraz $IMAGE (jednorazowo)" >&2
    docker build -q -t "$IMAGE" -f docker/linux-builder.Dockerfile docker >&2
fi
echo "==> cargo build --release w ubuntu:22.04" >&2
mkdir -p target/u2204-cargo
docker run --rm --user "$(id -u):$(id -g)" \
    -e CARGO_HOME=/src/target/u2204-cargo -e CARGO_TARGET_DIR=/src/target/u2204 \
    -v "$ROOT":/src -w /src "$IMAGE" \
    cargo build --release -p pakieciarka >&2
echo "$ROOT/target/u2204/release/pakieciarka"
