# chat

A chat server and a desktop client for a small team, written in Mettle.

The server runs on one Linux machine and keeps everything that was said. The client is a MythicUI window for Linux and Windows. People talk in channels that anyone can open. The left strip lists the channels, a count of unread lines on each, and who is connected now. A message written while the server is away waits in grey and goes out when the connection comes back. The client finds the server again by itself after a restart or a dropped network, and asks for what it missed.

![The client](docs/client.png)

## Building

You need the Mettle compiler next to this folder (`../Mettle/bin/mettle`, or set `METTLE`), the `alph`, `cryptex` and `mythic_ui` folders next to this one (paths in `mettle.deps`), and `x86_64-w64-mingw32-gcc` for the Windows build.

```bash
./build.sh
```

That builds:

- `build/server`, the server, built on the alph actor library: a static Linux x86-64 binary.
- `build/chat`, the client for Linux. It loads OpenGL at run time and draws on the CPU when there is none.
- `build/chat.exe`, the client for Windows. Mettle compiles it to a Windows object and mingw's linker turns it into an exe.
- the tests in `build/`.

`./build.sh server`, `./build.sh client`, `./build.sh windows` and `./build.sh tests` build one part.

## Trying it on one machine

```bash
build/server --data /tmp/chat-data --invite 127.0.0.1
build/server --data /tmp/chat-data
build/chat --home /tmp/ada
build/chat --home /tmp/lin
```

The first line prints an invite. Paste it into each window with a name. `--home` keeps each window's key and settings apart; without it the client uses `~/.config/chat`, or `%APPDATA%\chat` on Windows.

## Putting the server on an Azure VM

These steps assume an Ubuntu or Debian VM on x86-64 with a public IP address.

1. Open the port. In the Azure portal, go to the VM, then Networking, and add an inbound port rule: TCP, destination port 7070, allow. If `ufw` runs on the VM, also run `sudo ufw allow 7070/tcp`.

2. Copy the server and the service file:

   ```bash
   scp build/server deploy/chat.service azureuser@VM_IP:/tmp/
   ```

3. On the VM, install them and start the service:

   ```bash
   sudo install -m 755 /tmp/server /usr/local/bin/chat-server
   sudo install -m 644 /tmp/chat.service /etc/systemd/system/chat.service
   sudo systemctl daemon-reload
   sudo systemctl enable --now chat
   ```

   systemd starts the server at boot and again two seconds after it stops for any reason. It runs as a user with no other rights and can write only to `/var/lib/chat`.

4. Print the invite, with the address people will use to reach the VM:

   ```bash
   sudo chat-server --data /var/lib/chat --invite VM_IP
   ```

   Send that line to your team. Anyone who has it can join, so share it the way you would share a password.

Useful afterwards:

- `journalctl -u chat -f` shows who connects and leaves.
- `/var/lib/chat` holds all of the server's state: `server.key`, `join.code`, `users.log`, `channels.log` and a file for each channel in `rooms/`. Back up that folder. A new `server.key` means every client has to be given a new invite.
- `sudo chat-server --data /var/lib/chat --show-record` prints the last messages each core of the server ran, read from `/var/lib/chat/record`. The file outlives the process, so after a crash it shows what the server was doing.
- To stop new people from joining with an old invite, run `sudo chat-server --data /var/lib/chat --new-code`, then `sudo systemctl restart chat`, and send the new invite. People who already joined keep working.
- To update the server, copy the new binary over `/usr/local/bin/chat-server` and run `sudo systemctl restart chat`. Clients reconnect within a few seconds.

## How it works

```mermaid
sequenceDiagram
  participant C as client
  participant S as server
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
  core <-- proto: conn, wire, noise --> door
```

## Tests

```bash
./build.sh server tests && tests/e2e.sh
build/crypto_test
build/cipher_match
```

`tests/e2e.sh` runs the server and headless clients (`tests/bot.mettle`, which drives the same client core as the window) and checks 23 things: two clients hear each other, both come back after the server restarts, a line sent across the restart arrives, a newcomer loads the history and pages back through it, a wrong join code, a taken name and a wrong server key are refused, a flood is slowed, a log with a torn last record loads, a room that crashes comes back with its history and takes new lines, and the record can be read after `kill -9`. The crash comes from `--test-crash`, a flag for tests that makes a line saying `/crash` fail its room.

## Limits

- One server holds one team. There are no direct messages, no editing or deleting of messages, no files and no search.
- Message text cannot be selected or copied in the window yet.
- The client looks up the server's host name on the window's thread, so a slow DNS server can hold the window for up to three seconds while it reconnects.
- If the connection drops after the server took a message but before the sender heard back, the client sends it again and it shows twice.
- The server keeps every line in memory, about 100 bytes for a short one. A team that writes ten thousand lines a day needs about 400 MB after a year.
- The server holds 64 channels and 4,096 connections at most.
- There is no way to remove a person yet. A new join code stops new people from joining with an old invite.
