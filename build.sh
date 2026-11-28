#!/usr/bin/env bash
# builds the server. the client builds with mbuild (see mbuild.mettle).
# usage: ./build.sh [server|dist]...   (no argument: server)
#   server  build/server
#   dist    build/chat-server.tar.gz: the server and install.sh, for the machine that runs it
# METTLE is the compiler (default ../mettle/Mettle/bin/mettle),
# ALPH_PORT alph's linux port (default ../mettle/alph/ports/host).
set -euo pipefail
cd "$(dirname "$0")"
METTLE="${METTLE:-$(cd .. && pwd)/mettle/Mettle/bin/mettle}"
ALPH_PORT="${ALPH_PORT:-../mettle/alph/ports/host}"
mkdir -p build

server() {
  "$METTLE" --build -s --release -I "$ALPH_PORT" server/server.mettle -o build/server
}

dist() {
  rm -rf build/chat-server
  mkdir -p build/chat-server
  cp build/server server/install.sh build/chat-server/
  tar -C build -czf build/chat-server.tar.gz chat-server
  rm -rf build/chat-server
  echo "Wrote build/chat-server.tar.gz"
}

[ $# -eq 0 ] && set -- server
for t in "$@"; do "$t"; done
