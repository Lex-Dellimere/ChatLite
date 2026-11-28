# ChatLite

A chat server and desktop client for a small team, written in Mettle. The client runs on Linux and Windows. The server runs on Linux and keeps the history. All traffic goes over HTTPS on port 443.

![The client](docs/client-dark.png)

## Layout

- `client/`: the desktop client. `client.mettle` is the window, `core.mettle` the connection and state, `link.mettle` and `tls.mettle` the way to the server. `windows/rt.mettle` fills gaps in the Windows link.
- `server/`: the server, on the alph actor library. `install.sh` sets it up as a systemd service.
- `shared/`: what both sides speak: messages (`wire`), encryption (`noise`), framing (`conn`) and the WebSocket (`ws`).
- `tests/`: crypto tests and an end to end test with a headless client.

## Building

The Mettle tree is expected at `../mettle`: the compiler and the `alph`, `cryptex`, `mtls` and `mythic_ui` libraries.

The client builds with mbuild:

```bash
mbuild client-linux
mbuild client-windows
```

These write `build/linux/release/chat` and `build/windows/release/chat.exe`. The Windows build needs `x86_64-w64-mingw32-gcc`: the Linux compiler writes Windows objects and mingw links them, until there is a Windows build of the current compiler for `mbuild build -t windows`.

The server builds with its own script, since it uses alph's Linux port:

```bash
./build.sh
./build.sh dist
```

The first writes `build/server`. `dist` adds `build/chat-server.tar.gz`, the server and its installer, to copy to the machine that runs it. The server's library paths are in `server/mettle.deps`.

## Running the client

Start `chat` or `chat.exe` and paste the invite and a name into the form. Nothing needs to be installed. The client keeps its key and settings in `~/.config/chat` on Linux and `%APPDATA%\chat` on Windows. If `HTTPS_PROXY` is set, it connects through that proxy.

## Running the server

On a Linux x86-64 machine with port 443 open:

```bash
tar xzf chat-server.tar.gz && cd chat-server
sudo ./install.sh server --host PUBLIC_ADDRESS
```

This installs `/usr/local/bin/chat-server` as the `chat` service, which starts at boot and after any crash. It prints the invite to send to your team. The service keeps its data in `/var/lib/chat`; back that up.

- `journalctl -u chat -f` shows who connects.
- `sudo chat-server --data /var/lib/chat --invite PUBLIC_ADDRESS` prints the invite again.
- `sudo chat-server --data /var/lib/chat --new-code`, then `sudo systemctl restart chat`, stops old invites from letting new people in.
- `sudo chat-server --data /var/lib/chat --show-record` prints what the server was doing before it last stopped.
- `sudo ./install.sh server --cert fullchain.pem --key privkey.pem` uses a public TLS certificate instead of the server's own.

To try it on one machine, use a port above 1024:

```bash
build/server --data /tmp/chat-data --port 8443 --invite 127.0.0.1
build/server --data /tmp/chat-data --port 8443
```

## How it works

```mermaid
sequenceDiagram
  participant C as client
  participant S as server
  C->>S: TLS 1.3 on port 443
  C->>S: GET /chat, upgrade to a websocket
  C->>S: Noise IK handshake, sealed to the server key in the invite
  C->>S: hello: name, join code, last line seen in each channel
  S->>C: channels, who is here, missed lines
  C->>S: lines, new channels, requests for older lines
  S->>C: new lines, presence
```

An invite is `address/server key/join code`. The first time a computer connects it makes its own key and sends the join code and a name; the server binds the name to that key. After that the key alone signs it in.

The client does not check the server's TLS certificate. The Noise layer inside is sealed to the server key in the invite, so a wrong server or a proxy that opens the TLS can neither read nor pass as the server.

The server has one door actor per core for the connections, a hall actor for users and channels, and one room actor per channel. The hall and rooms are kept actors: if one crashes, alph reloads it from its files under the same pid.

## Tests

```bash
mbuild test
./build.sh && mbuild build -r bot && tests/e2e.sh
```

`mbuild test` runs the crypto tests. `tests/e2e.sh` runs the server with headless clients and checks messages, reconnects, history, refusals, rate limits, torn log files, a crashing room and the HTTPS page. `mbuild client-windows` also writes `crypto_test.exe` for Wine.

## Limits

- No direct messages, editing, files or search.
- No way to remove a person yet.
- Message text cannot be copied from the window.
- 64 channels and 4,096 connections per server.
