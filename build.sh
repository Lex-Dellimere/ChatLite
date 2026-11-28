#!/usr/bin/env bash
# builds the server and the client for linux, and the client for windows.
# usage: ./build.sh [server|client|windows|tests|dist]...   (no argument: all but dist)
# the server is built on alph (../mettle/alph). needs the mettle compiler (METTLE, default ../mettle/Mettle/bin/mettle) and, for windows,
# x86_64-w64-mingw32-gcc (MINGW_CC).
set -euo pipefail
cd "$(dirname "$0")"
METTLE="${METTLE:-$(cd .. && pwd)/mettle/Mettle/bin/mettle}"
MINGW_CC="${MINGW_CC:-x86_64-w64-mingw32-gcc}"
RT="$(cd "$(dirname "$METTLE")" && pwd)/runtime"
mkdir -p build/win

server()  { "$METTLE" --build -s --release -I ../mettle/alph/ports/host src/server/server.mettle -o build/server; }
client()  { "$METTLE" --build --release -lc src/client/client.mettle -o build/chat; }
tests()   {
  "$METTLE" --build tests/crypto_test.mettle -o build/crypto_test
  "$METTLE" --build tests/cipher_match.mettle -o build/cipher_match
  "$METTLE" --build tests/bot.mettle -o build/bot
  "$METTLE" --build tests/tls_test.mettle -o build/tls_test
}
windows() {
  command -v "$MINGW_CC" >/dev/null || { echo "build.sh: $MINGW_CC not found" >&2; exit 2; }
  "$METTLE" --target x86_64-windows "$RT/string.mettle" -o build/win/rt_string.obj
  "$METTLE" --target x86_64-windows src/win/rt.mettle -o build/win/rt_hooks.obj
  "$METTLE" --target x86_64-windows --release src/client/client.mettle -o build/win/chat.obj
  "$MINGW_CC" build/win/chat.obj build/win/rt_string.obj build/win/rt_hooks.obj -o build/chat.exe \
    -mwindows -luser32 -lgdi32 -lkernel32 -lws2_32 -ladvapi32
  "$METTLE" --target x86_64-windows tests/crypto_test.mettle -o build/win/crypto_test.obj
  "$MINGW_CC" build/win/crypto_test.obj build/win/rt_string.obj build/win/rt_hooks.obj -o build/win/crypto_test.exe \
    -lkernel32 -lws2_32 -ladvapi32
  rm -f build/win/*.obj.tmp
  echo "Built executable 'build/chat.exe'"
}

# what to hand out: the two clients as they are, and the server with its installer for the vm
dist() {
  rm -rf build/dist
  mkdir -p build/dist/chat-server
  cp build/chat build/chat.exe build/dist/
  cp build/server install/install.sh build/dist/chat-server/
  tar -C build/dist -czf build/dist/chat-server.tar.gz chat-server
  rm -rf build/dist/chat-server
  echo "Wrote build/dist/chat, build/dist/chat.exe and build/dist/chat-server.tar.gz"
}

[ $# -eq 0 ] && set -- server client windows tests
for t in "$@"; do "$t"; done
