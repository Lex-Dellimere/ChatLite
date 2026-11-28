# chat

A chat server and a desktop client for a small team, written in Mettle.

The server runs on one Linux machine and keeps everything that was said. Everything goes over HTTPS on port 443, so the chat works on networks that let only web traffic out, and through an HTTPS proxy. The client is a MythicUI window for Linux and Windows. People talk in channels that anyone can open. The left strip lists the channels, a count of unread lines on each, and who is connected now. A message written while the server is away waits in grey and goes out when the connection comes back. The client finds the server again by itself after a restart or a dropped network, and asks for what it missed.

![The client](docs/client.png)

![The client with the dark theme](docs/client-dark.png)

The window has a light and a dark theme. The button at the bottom of the left strip switches between them, and the choice is kept with the client's settings.

## Building

You need the Mettle tree at `../mettle`: the compiler (`../mettle/Mettle/bin/mettle`, or set `METTLE`) and the `alph`, `cryptex`, `mtls` and `mythic_ui` libraries (paths in `mettle.deps`). The Windows build also needs `x86_64-w64-mingw32-gcc`.

```bash
./build.sh
```

That builds:

- `build/server`, the server, built on the alph actor library: a static Linux x86-64 binary.
- `build/chat`, the client for Linux. It loads OpenGL at run time and draws on the CPU when there is none.
- `build/chat.exe`, the client for Windows. Mettle compiles it to a Windows object and mingw's linker turns it into an exe.
- the tests in `build/`.

`./build.sh server`, `./build.sh client`, `./build.sh windows` and `./build.sh tests` build one part. `./build.sh dist` packs what is built into `build/dist/chat-linux-x86_64.tar.gz` (server, Linux client, `install.sh`) and `build/dist/chat-windows-x64.zip` (`chat.exe`, `install.ps1`), for people who install without building.

## Installing the client

On Linux, from the unpacked tarball (in this folder the scripts are in `install/`):

```bash
./install.sh client --invite "HOST/KEY/CODE" --name ada
```

On Windows, from the unpacked zip, in PowerShell:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Invite "HOST/KEY/CODE" -Name ada
```

Both install for the current user only, with no administrator rights: `~/.local/bin/chat` and a menu entry on Linux, `%LOCALAPPDATA%\Programs\Chat\chat.exe` and a Start menu entry on Windows (`-Desktop` adds a desktop shortcut). `-Invite` and `-Name` are optional; without them the window asks on its first start. `./install.sh remove-client` and `.\install.ps1 -Remove` take the client away and leave the key and settings. Windows may warn about the exe the first time, because it is not signed.

## Trying it on one machine

```bash
build/server --data /tmp/chat-data --port 8443 --invite 127.0.0.1
build/server --data /tmp/chat-data --port 8443
build/chat --home /tmp/ada
build/chat --home /tmp/lin
```

Port 443 needs root or the `CAP_NET_BIND_SERVICE` capability, so a test on your own machine uses a higher port. The first line prints an invite. Paste it into each window with a name. `--home` keeps each window's key and settings apart; without it the client uses `~/.config/chat`, or `%APPDATA%\chat` on Windows.

## Putting the server on an Azure VM

These steps assume an Ubuntu or Debian VM on x86-64 (not an Arm size such as B2pts) with a public IP address.

1. Allow HTTPS in. The VM's network security group needs an inbound rule for TCP port 443. A VM made with "HTTPS (443)" ticked under inbound ports has it already; otherwise add it under Networking.

2. Copy the package to the VM and unpack it:

   ```bash
   scp build/dist/chat-linux-x86_64.tar.gz azureuser@VM_IP:
   ssh azureuser@VM_IP
   tar xzf chat-linux-x86_64.tar.gz && cd chat-linux-x86_64
   ```

3. Install and start the server:

   ```bash
   sudo ./install.sh server
   ```

   This installs `/usr/local/bin/chat-server` and a systemd service named `chat` on port 443, opens the port in `ufw` if it runs, and prints the invite. On Azure it finds the VM's public address itself; elsewhere give it with `--host`. `--port` picks another port. The service may bind port 443 and nothing more. systemd starts the server at boot and again two seconds after it stops for any reason. It runs as a user with no other rights and can write only to `/var/lib/chat`.

4. Check it from your own machine: `curl -k https://VM_IP/` answers with a line saying it is a chat server.

5. Send the invite to your team. Anyone who has it can join, so share it the way you would share a password. `sudo chat-server --data /var/lib/chat --invite VM_IP` prints it again.

Useful afterwards:

- `journalctl -u chat -f` shows who connects and leaves.
- `/var/lib/chat` holds all of the server's state: `server.key`, `join.code`, the TLS certificate `tls.crt` and its key `tls.key`, `users.log`, `channels.log` and a file for each channel in `rooms/`. Back up that folder. A new `server.key` means every client has to be given a new invite.
- `sudo chat-server --data /var/lib/chat --show-record` prints the last messages each core of the server ran, read from `/var/lib/chat/record`. The file outlives the process, so after a crash it shows what the server was doing.
- To stop new people from joining with an old invite, run `sudo chat-server --data /var/lib/chat --new-code`, then `sudo systemctl restart chat`, and send the new invite. People who already joined keep working.
- To update the server, run `sudo ./install.sh server` again from the new package. Clients reconnect within a few seconds.
- `sudo ./install.sh remove-server` takes the server away and keeps its data; `--purge` removes the data too.

## HTTPS

The server listens for TLS on port 443 and speaks HTTP/1.1. A request for `/chat` that asks for a WebSocket is upgraded, and the chat's own frames then travel inside binary WebSocket messages. Any other request gets a one-line page, so the server looks like a small website to anything on the way.

The server makes its own TLS certificate on its first start (Ed25519, signed by itself, in `tls.crt` and `tls.key`), the way it makes its own key. The client does not check that certificate. Inside the WebSocket the chat is sealed with Noise to the server key in the invite, so a wrong server, or a proxy that opens the TLS, still learns nothing and cannot pass for the server. A certificate from a public authority can be used instead: `sudo ./install.sh server --cert fullchain.pem --key privkey.pem` hands it to the service.

When `HTTPS_PROXY` (or `https_proxy`) is set, as `http://host:port`, the client asks that proxy for a tunnel with `CONNECT`. Proxies that want a password are not supported.

The client's TLS is its own, in `src/proto/tls.mettle`: TLS 1.3 with X25519 and ChaCha20-Poly1305, from the same portable code as the Noise layer, so the Linux and Windows clients run the same code. The server's TLS is mtls. The cryptex code under mtls crashes or gives wrong answers on Windows, as described under the Noise handshake below, which is why the client does not use it. `tests/tls_test.mettle` connects the client's TLS to any TLS 1.3 server; it was checked against mtls and OpenSSL, on Linux and as a Windows build under Wine.

## How it works

```mermaid
sequenceDiagram
  participant C as client
  participant S as server
  C->>S: TLS 1.3 handshake on port 443
  C->>S: GET /chat, Upgrade: websocket
  S->>C: 101 Switching Protocols
  Note over C,S: from here on, websocket messages inside TLS
  C->>S: Noise IK message 1: ephemeral key, client key sealed
  S->>C: Noise IK message 2: ephemeral key
  Note over C,S: every later frame is sealed with ChaCha20-Poly1305
  C->>S: hello: name, join code, the last id seen in each channel
  S->>C: welcome: your name, channels
  S->>C: who is here, then what was missed in each channel
  C->>S: send, make a channel, ask for older lines, ping
  S->>C: each new line to everyone, presence, notices
```

Each client makes an X25519 key the first time it runs and keeps it in its home folder. That key is the person's identity. The first time a key connects it must bring the server's join code, and the name it asks for becomes bound to that key. Later connections need only the key. The invite carries the server's public key, so the client knows it is talking to the right server before it sends anything, and nobody on the way can read or change the traffic.

The handshake is `Noise_IK_25519_ChaChaPoly_BLAKE2b`. X25519 and the hash come from cryptex. The cipher is built from cryptex's portable ChaCha20 and Poly1305 parts, because its x86-64 assembly takes arguments in Linux registers and crashes on Windows. `tests/cipher_match.mettle` checks the result against cryptex's own ChaCha20-Poly1305.

The protocol lives in `src/proto`, which both programs import. `src/proto/wire.mettle` lists every message and its fields.

The server runs on alph. Each core has a door actor that holds the connections given to it: the core waits on their sockets itself, and the door reads, opens and seals every frame. A hall actor knows the users, the channels and who is connected. Each channel is a room actor that keeps its lines in memory and appends each one to its own file, synced to disk before anyone hears of it. The hall and the rooms are kept actors: when a handler crashes, alph reads their state back from their files and they go on with the same pid, so no other actor has to learn a new one. A line that crashed its room is lost, and its sender sees it as unsent until it reconnects.

A record that a crash cut short is dropped when its file is read, and the file is cut back to the last whole record. A client that falls far behind on reading or stays silent for 90 seconds is dropped, and one that sends more than 20 lines at once is slowed down.

```mermaid
flowchart LR
  subgraph client
    window[client.mettle: the window] --> core[core.mettle: settings, connection, model]
  end
  subgraph server on alph
    door[a door on each core] -- hello --> hall[hall: users, channels, who is here]
    door -- lines, history --> room[a room for each channel]
    hall -- posts --> door
    room -- posts --> door
    room --> files[(rooms/*.log)]
    hall --> ufiles[(users.log, channels.log)]
  end
  core <-- https, websocket, noise --> door
```

## Tests

```bash
./build.sh server tests && tests/e2e.sh
build/crypto_test
build/cipher_match
```

`tests/e2e.sh` runs the server and headless clients (`tests/bot.mettle`, which drives the same client core as the window) and checks 24 things: two clients hear each other, both come back after the server restarts, a line sent across the restart arrives, a newcomer loads the history and pages back through it, a wrong join code, a taken name and a wrong server key are refused, a flood is slowed, a log with a torn last record loads, a room that crashes comes back with its history and takes new lines, the record can be read after `kill -9`, and a browser gets a page. All of it runs over HTTPS. The crash comes from `--test-crash`, a flag for tests that makes a line saying `/crash` fail its room.

## Limits

- One server holds one team. There are no direct messages, no editing or deleting of messages, no files and no search.
- Message text cannot be selected or copied in the window yet.
- The client looks up the server's host name on the window's thread, so a slow DNS server can hold the window for up to three seconds while it reconnects.
- If the connection drops after the server took a message but before the sender heard back, the client sends it again and it shows twice.
- The server keeps every line in memory, about 100 bytes for a short one. A team that writes ten thousand lines a day needs about 400 MB after a year.
- The server holds 64 channels and 4,096 connections at most.
- The client checks no TLS certificate, by design (see HTTPS above). A network that blocks every certificate it does not trust also blocks the server's own; give the server a public certificate there.
- There is no way to remove a person yet. A new join code stops new people from joining with an old invite.
