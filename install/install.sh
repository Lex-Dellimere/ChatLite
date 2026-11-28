#!/usr/bin/env bash
# installs the chat server or the chat client on linux.
#
#   sudo ./install.sh server [--port N] [--host ADDRESS] [--cert FILE --key FILE]
#   ./install.sh client [--invite TEXT --name NAME]
#   sudo ./install.sh remove-server [--purge]
#   ./install.sh remove-client
#
# the binaries are looked for next to this script, then in ../build.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

die() { echo "install.sh: $*" >&2; exit 1; }

find_binary() {
  for f in "$here/$1" "$here/../build/$1"; do
    if [ -f "$f" ]; then echo "$f"; return; fi
  done
  die "cannot find '$1' next to this script or in ../build. Build it with ./build.sh first."
}

usage() {
  sed -n '2,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  exit 2
}

# ---- server

azure_public_ip() {
  # the instance metadata service answers only inside an azure vm
  curl -s --max-time 2 -H Metadata:true \
    "http://169.254.169.254/metadata/instance/network/interface/0/ipv4/ipAddress/0/publicIpAddress?api-version=2021-02-01&format=text" \
    2>/dev/null || true
}

install_server() {
  local port=443 host="" cert="" key=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --port) port="${2:?--port needs a number}"; shift ;;
      --host) host="${2:?--host needs an address}"; shift ;;
      --cert) cert="${2:?--cert needs a file}"; shift ;;
      --key) key="${2:?--key needs a file}"; shift ;;
      *) usage ;;
    esac
    shift
  done
  [ "$(id -u)" -eq 0 ] || die "the server installs as root: run it with sudo"
  [ "$(uname -m)" = x86_64 ] || die "the server is built for x86-64, and this machine is $(uname -m)"
  command -v systemctl >/dev/null || die "this needs systemd"
  if [ -n "$cert" ] || [ -n "$key" ]; then
    if [ -z "$cert" ] || [ -z "$key" ]; then die "give --cert and --key together"; fi
    if [ ! -r "$cert" ] || [ ! -r "$key" ]; then die "cannot read $cert or $key"; fi
    cert="$(readlink -f "$cert")"
    key="$(readlink -f "$key")"
  fi
  local bin
  bin="$(find_binary server)"
  # the certificate reaches the service as a systemd credential, readable by it alone
  local tls_lines="" tls_args=""
  if [ -n "$cert" ]; then
    tls_lines="LoadCredential=tls.crt:$cert
LoadCredential=tls.key:$key"
    tls_args=" --cert %d/tls.crt --key %d/tls.key"
  fi

  install -m 755 "$bin" /usr/local/bin/chat-server
  cat > /etc/systemd/system/chat.service <<EOF
[Unit]
Description=chat server
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/local/bin/chat-server --data /var/lib/chat --port $port$tls_args
$tls_lines
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
Restart=always
RestartSec=2
DynamicUser=yes
StateDirectory=chat
StateDirectoryMode=0700
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable chat >/dev/null 2>&1
  systemctl restart chat

  if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
    ufw allow "$port/tcp" >/dev/null
    echo "opened port $port in ufw"
  fi

  # the server makes its key on its first start
  for _ in $(seq 1 50); do
    [ -f /var/lib/chat/server.key ] && break
    sleep 0.2
  done
  [ -f /var/lib/chat/server.key ] || die "the server did not start: see journalctl -u chat"

  [ -n "$host" ] || host="$(azure_public_ip)"
  [ -n "$host" ] || host="HOST"
  echo
  echo "the server runs, and starts again by itself at boot and after any stop."
  echo "send this invite to your team:"
  echo
  /usr/local/bin/chat-server --data /var/lib/chat --port "$port" --invite "$host"
  echo
  if [ "$host" = HOST ]; then
    echo "replace HOST with the address people use to reach this machine, or run again with --host."
  fi
  echo "on azure, the vm's network security group must allow inbound TCP port $port (HTTPS is 443)."
  echo "check it from anywhere: curl -k https://$host:$port/ answers with a line about the chat server."
  echo "logs: journalctl -u chat -f"
}

remove_server() {
  [ "$(id -u)" -eq 0 ] || die "run it with sudo"
  systemctl disable --now chat 2>/dev/null || true
  rm -f /etc/systemd/system/chat.service /usr/local/bin/chat-server
  systemctl daemon-reload
  if [ "${1:-}" = --purge ]; then
    rm -rf /var/lib/private/chat /var/lib/chat
    echo "removed the server and its data"
  else
    echo "removed the server. its data is still in /var/lib/chat; --purge removes it too"
  fi
}

# ---- client

install_client() {
  local invite="" name=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --invite) invite="${2:?--invite needs the invite}"; shift ;;
      --name) name="${2:?--name needs a name}"; shift ;;
      *) usage ;;
    esac
    shift
  done
  [ "$(id -u)" -ne 0 ] || die "install the client as yourself, without sudo"
  [ "$(uname -m)" = x86_64 ] || die "the client is built for x86-64, and this machine is $(uname -m)"
  local bin bindir appdir conf
  bin="$(find_binary chat)"
  bindir="$HOME/.local/bin"
  appdir="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  conf="${XDG_CONFIG_HOME:-$HOME/.config}/chat"

  mkdir -p "$bindir" "$appdir"
  install -m 755 "$bin" "$bindir/chat"
  cat > "$appdir/chat.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Chat
Comment=Talk with your team
Exec=$bindir/chat
Terminal=false
Categories=Network;Chat;
EOF
  echo "installed $bindir/chat and a menu entry"

  if [ -n "$invite" ] || [ -n "$name" ]; then
    if [ -z "$invite" ] || [ -z "$name" ]; then die "give --invite and --name together"; fi
    mkdir -p "$conf"
    chmod 700 "$conf"
    local theme=""
    if [ -f "$conf/settings" ] && grep -q '^theme=dark$' "$conf/settings"; then theme="theme=dark"; fi
    { echo "invite=$invite"; echo "name=$name"; [ -z "$theme" ] || echo "$theme"; } > "$conf/settings"
    echo "the client will join with that invite as $name"
  fi
  case ":$PATH:" in
    *":$bindir:"*) ;;
    *) echo "$bindir is not on your PATH: start it from the menu, or as $bindir/chat" ;;
  esac
}

remove_client() {
  rm -f "$HOME/.local/bin/chat" "${XDG_DATA_HOME:-$HOME/.local/share}/applications/chat.desktop"
  echo "removed the client. your key and settings stay in ${XDG_CONFIG_HOME:-$HOME/.config}/chat"
}

[ $# -ge 1 ] || usage
what="$1"
shift
case "$what" in
  server) install_server "$@" ;;
  client) install_client "$@" ;;
  remove-server) remove_server "$@" ;;
  remove-client) remove_client ;;
  *) usage ;;
esac
