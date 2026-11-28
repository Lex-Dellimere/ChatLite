#!/usr/bin/env bash
# runs the server and headless clients on this machine and checks what they hear.
# usage: tests/e2e.sh   (after ./build.sh and mbuild build -r bot)
set -u
cd "$(dirname "$0")/.." || exit 1
SERVER=build/server
BOT=build/linux/release/bot
T=$(mktemp -d)
PORT=7272
fails=0
pass() { echo "ok   $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
has() { grep -qF -- "$2" "$1" && pass "$3" || fail "$3"; }
hasnt() { grep -qF -- "$2" "$1" && fail "$3" || pass "$3"; }

start_server() { $SERVER --data $T/srv --port $PORT ${SYNC:-} >> $T/server.log 2>&1 & SRV=$!; sleep 0.4; }
stop_server() { kill $SRV 2>/dev/null; wait $SRV 2>/dev/null; }

INV=$($SERVER --data $T/srv --port $PORT --invite 127.0.0.1 | tail -1)
start_server

# two clients talk
$BOT --home $T/ada --invite "$INV" --name ada --say "first from ada" --say "second from ada" --for 3500 > $T/ada1.log &
$BOT --home $T/lin --invite "$INV" --name lin --for 4000 > $T/lin1.log
wait %2 2>/dev/null; sleep 0.2
has $T/lin1.log "<ada> first from ada" "lin hears ada"
has $T/lin1.log "<ada> second from ada" "lin hears ada's second message"
grep -qE "online:.* ada( |$)" $T/lin1.log && pass "lin sees ada online" || fail "lin sees ada online"

# the server restarts while both are connected; they come back by themselves
$BOT --home $T/ada --say "after restart" --for 9000 > $T/ada2.log &
A=$!
$BOT --home $T/lin --for 9000 > $T/lin2.log &
L=$!
sleep 1.5
stop_server
sleep 1
start_server
wait $A $L
has $T/ada2.log "Trying again" "ada notices the server went away"
c=$(grep -c "state 5" $T/lin2.log)
[ "$c" -ge 2 ] && pass "lin connects again after the restart" || fail "lin connects again after the restart ($c)"
has $T/lin2.log "<ada> after restart" "a message sent across the restart arrives"
has $T/ada2.log "pending 0" "nothing is left unsent"

# a newcomer loads the history
$BOT --home $T/rui --invite "$INV" --name rui --for 2000 > $T/rui.log
has $T/rui.log "<ada> first from ada" "a newcomer loads old messages"
has $T/rui.log "<ada> after restart" "a newcomer loads the newest messages"

# the server is a website to anything else that asks
if command -v curl >/dev/null; then
  curl -sk "https://127.0.0.1:$PORT/" > $T/page.txt
  has $T/page.txt "This is a chat server" "a browser gets a page over https"
fi

# refusals
BAD="${INV%/*}/0000000000000000"
$BOT --home $T/eve --invite "$BAD" --name eve --for 1500 > $T/eve.log
has $T/eve.log "join code in this invite is not the server's" "a wrong join code is refused"
$BOT --home $T/mal --invite "$INV" --name ADA --for 1500 > $T/mal.log
has $T/mal.log "already has the name ADA" "a taken name is refused"
WRONG="127.0.0.1:$PORT/$(printf '1%.0s' $(seq 64))/x"
$BOT --home $T/wrk --invite "$WRONG" --name wrk --for 2500 > $T/wrk.log
hasnt $T/wrk.log "state 5" "a wrong server key never connects"

# channels
$BOT --home $T/ada --create ops --for 1500 > $T/ada3.log
has $T/ada3.log "--- #ops" "a new channel reaches its maker"

# a flood is slowed down: 30 messages at once against a burst of 20
args=()
for i in $(seq 1 30); do args+=(--say "count $i"); done
$BOT --home $T/ada --gap 0 "${args[@]}" --for 2000 > $T/ada4.log
has $T/ada4.log "Too many messages" "a flood is slowed down"

# with only 5 messages a channel sent on connect, a newcomer pages back for the rest
stop_server
SYNC="--sync 5"
start_server
$BOT --home $T/new1 --invite "$INV" --name newcomer --for 1500 > $T/new1.log
has $T/new1.log "5 messages, older: true" "a newcomer gets the newest 5 and knows there are older"
$BOT --home $T/new2 --invite "$INV" --name newcomer2 --older --for 2000 > $T/new2.log
has $T/new2.log "<ada> first from ada" "paging back reaches the first message"
SYNC=""

# a record cut short by a crash is dropped, and the rest stays
stop_server
sz=$(stat -c %s $T/srv/rooms/general.log)
printf '\x40\x00\x00\x00\x03abc' >> $T/srv/rooms/general.log
start_server
$BOT --home $T/lin --for 2000 > $T/lin5.log
has $T/server.log "was cut short" "a torn record is noticed"
has $T/lin5.log "<ada> first from ada" "history is still there after a torn record"
[ "$(stat -c %s $T/srv/rooms/general.log)" -eq "$sz" ] && pass "the log is cut back to the last whole record" || fail "the log is cut back"

# a room whose handler crashes is started again by alph with the same pid, from its file
stop_server
SYNC="--test-crash"
start_server
$BOT --home $T/ada --gap 400 --say "/crash" --say "after the crash" --for 3000 > $T/ada6.log
$BOT --home $T/lin --for 1500 > $T/lin6.log
has $T/server.log "#general crashed and starts again" "a crashed room is started again"
has $T/lin6.log "<ada> after the crash" "the room takes lines after its restart"
has $T/lin6.log "<ada> first from ada" "the room still has its history after the restart"
SYNC=""

# the record of the last messages each core ran is there after a kill
kill -9 $SRV; wait $SRV 2>/dev/null
$SERVER --data $T/srv --show-record > $T/record.txt
grep -qE " 20 " $T/record.txt && pass "the record after a kill shows the last lines sent to a room" || fail "the record after a kill"

echo "server log:"; sed 's/^/  /' $T/server.log | tail -12
[ -n "${KEEP:-}" ] && cp $T/record.txt "$KEEP"
rm -rf $T
[ $fails -eq 0 ] && echo "all passed" || echo "$fails failed"
exit $fails
