#!/usr/bin/env bash
# usage: ./build.sh [server|client|windows|tests|dist]...
# with no argument it builds server, client, windows and tests.
# METTLE is the compiler (default ../mettle/Mettle/bin/mettle),
# MINGW_CC the linker for the windows client (default x86_64-w64-mingw32-gcc).
set -euo pipefail
cd "$(dirname "$0")"
METTLE="${METTLE:-$(cd .. && pwd)/mettle/Mettle/bin/mettle}"
MINGW_CC="${MINGW_CC:-x86_64-w64-mingw32-gcc}"
ALPH_PORT="${ALPH_PORT:-../mettle/alph/ports/host}"
RT="$(cd "$(dirname "$METTLE")" && pwd)/runtime"
mkdir -p build/win

server() {
  "$METTLE" --build -s --release -I "$ALPH_PORT" server/server.mettle -o build/server
}

client() {
  "$METTLE" --build --release -lc client/client.mettle -o build/chat
}

tests() {
  "$METTLE" --build tests/crypto_test.mettle -o build/crypto_test
  "$METTLE" --build tests/cipher_match.mettle -o build/cipher_match
  "$METTLE" --build tests/bot.mettle -o build/bot
}

# mettle compiles to windows objects; mingw links them
win_link() {
  "$MINGW_CC" "$1" build/win/rt_string.obj build/win/rt_hooks.obj -o "$2" "${@:3}" \
    -lkernel32 -lws2_32 -ladvapi32
}

windows() {
  command -v "$MINGW_CC" >/dev/null || { echo "build.sh: $MINGW_CC not found" >&2; exit 2; }
  "$METTLE" --target x86_64-windows "$RT/string.mettle" -o build/win/rt_string.obj
  "$METTLE" --target x86_64-windows client/windows/rt.mettle -o build/win/rt_hooks.obj
  "$METTLE" --target x86_64-windows --release client/client.mettle -o build/win/chat.obj
  win_link build/win/chat.obj build/chat.exe -mwindows -luser32 -lgdi32
  "$METTLE" --target x86_64-windows tests/crypto_test.mettle -o build/win/crypto_test.obj
  win_link build/win/crypto_test.obj build/win/crypto_test.exe
  echo "Built executable 'build/chat.exe'"
}

# the two clients as they are, and the server with its installer
dist() {
  rm -rf build/dist
  mkdir -p build/dist/chat-server
  cp build/chat build/chat.exe build/dist/
  cp build/server server/install.sh build/dist/chat-server/
  tar -C build/dist -czf build/dist/chat-server.tar.gz chat-server
  rm -rf build/dist/chat-server
  echo "Wrote build/dist/chat, build/dist/chat.exe and build/dist/chat-server.tar.gz"
}

[ $# -eq 0 ] && set -- server client windows tests
for t in "$@"; do "$t"; done
