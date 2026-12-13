#!/usr/bin/env bash
# End-to-end tests: start the real echo-server binary on a free loopback port
# and drive it from the outside with curl and nc.
#
# Usage: scripts/e2e.sh [path/to/echo-server]   (default: build/echo-server)
# Requirements: curl, nc, cmp, and standard POSIX tools.
set -u

root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
binary=${1:-$root/build/echo-server}
[ -x "$binary" ] || { echo "e2e: $binary is missing; run 'make build' first" >&2; exit 2; }
scratch=$(mktemp -d "${TMPDIR:-/tmp}/echo-e2e.XXXXXX")
log=$scratch/server.log
server_pid=
passed=0
failed=0

cleanup() {
    [ -n "$server_pid" ] && kill -KILL "$server_pid" 2>/dev/null
    rm -rf "$scratch"
}
trap cleanup EXIT

ok() { passed=$((passed + 1)); printf 'ok   - %s\n' "$1"; }
not_ok() {
    failed=$((failed + 1))
    printf 'FAIL - %s\n' "$1"
    shift
    [ $# -gt 0 ] && printf '       %s\n' "$@"
}

# check NAME EXPECTED ACTUAL
check() {
    if [ "$2" = "$3" ]; then ok "$1"; else not_ok "$1" "expected: $2" "actual:   $3"; fi
}

# contains NAME NEEDLE FILE  (fixed string, case-insensitive)
contains() {
    if grep -qiF -- "$2" "$3"; then ok "$1"; else not_ok "$1" "missing: $2" "in: $(head -c 400 "$3" | tr '\r' ' ')"; fi
}

lacks() {
    if grep -qiF -- "$2" "$3"; then not_ok "$1" "unexpected: $2"; else ok "$1"; fi
}

# Proxies are bypassed so that the requests reach the loopback listener.
request() { curl --noproxy '*' --silent --show-error --max-time 10 "$@"; }

# status ARGS...: the response status only.
status() { request --output /dev/null --write-out '%{http_code}' "$@"; }

# raw BYTES [HOLD_SECONDS]: send bytes on a fresh connection, keep it open for
# a while, and print everything the server sends back.
raw() {
    { printf '%b' "$1"; sleep "${2:-0}"; } | nc -w 5 127.0.0.1 "$port"
}

# start_server ENV...: start the binary and wait for its listening record.
start_server() {
    : > "$log"
    env PORT=0 "$@" "$binary" >> "$log" 2>&1 &
    server_pid=$!
    port=
    for _ in $(seq 1 100); do
        port=$(sed -n 's/.*"msg":"listening".*\["port",\([0-9][0-9]*\)\].*/\1/p' "$log" | head -n 1)
        [ -n "$port" ] && break
        kill -0 "$server_pid" 2>/dev/null || break
        sleep 0.05
    done
    if [ -z "$port" ]; then
        echo "e2e: the server did not start" >&2
        cat "$log" >&2
        exit 1
    fi
    base=http://127.0.0.1:$port
}

# wait_for_log NEEDLE: wait until the server log contains a fixed string.
wait_for_log() {
    for _ in $(seq 1 100); do
        grep -qF -- "$1" "$log" && return 0
        sleep 0.05
    done
    return 1
}

# stop_server: send SIGTERM and report the exit status.
stop_server() {
    kill -TERM "$server_pid"
    wait "$server_pid"
    server_status=$?
    server_pid=
}

echo "# echo round trips"
start_server ECHO_REQUEST_TIMEOUT_MS=500 ECHO_SHUTDOWN_TIMEOUT_MS=3000

request --dump-header "$scratch/head" --output "$scratch/body" \
    --header 'Content-Type: text/plain; charset=utf-8' --data-binary 'hello, world' "$base/echo"
check "POST /echo returns the body" 'hello, world' "$(cat "$scratch/body")"
contains "POST /echo answers 200" 'HTTP/1.1 200 OK' "$scratch/head"
contains "POST /echo keeps the request media type" 'Content-Type: text/plain; charset=utf-8' "$scratch/head"
contains "POST /echo sets Content-Length" 'Content-Length: 12' "$scratch/head"
contains "responses forbid MIME sniffing" 'X-Content-Type-Options: nosniff' "$scratch/head"
contains "responses are not cacheable" 'Cache-Control: no-store' "$scratch/head"
contains "echoed content is sandboxed" "Content-Security-Policy: default-src 'none'; sandbox" "$scratch/head"
if grep -qE '^Date: (Mon|Tue|Wed|Thu|Fri|Sat|Sun), [0-9]{2} (Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) [0-9]{4} [0-9]{2}:[0-9]{2}:[0-9]{2} GMT' "$scratch/head"; then
    ok "responses carry an HTTP date"
else
    not_ok "responses carry an HTTP date" "$(grep -i '^date' "$scratch/head")"
fi
# The header was written within the last few seconds, so it names this hour
# or, right after the hour turned, the next one.
if grep -qF "Date: $(LC_ALL=C date -u '+%a, %d %b %Y %H:')" "$scratch/head" \
    || grep -qF "Date: $(LC_ALL=C date -u -v-1M '+%a, %d %b %Y %H:' 2>/dev/null || LC_ALL=C date -u -d '1 minute ago' '+%a, %d %b %Y %H:')" "$scratch/head"; then
    ok "the HTTP date is the current UTC time"
else
    not_ok "the HTTP date is the current UTC time" "$(grep -i '^date' "$scratch/head")"
fi

head -c 65536 /dev/urandom > "$scratch/binary"
request --output "$scratch/binary.out" --header 'Content-Type: application/octet-stream' --header 'Expect:' \
    --data-binary "@$scratch/binary" "$base/echo"
if cmp -s "$scratch/binary" "$scratch/binary.out"; then
    ok "a 64 KiB binary body survives byte for byte"
else
    not_ok "a 64 KiB binary body survives byte for byte"
fi

request --dump-header "$scratch/head" --output "$scratch/body" --request POST "$base/echo"
contains "an empty body is echoed" 'Content-Length: 0' "$scratch/head"
check "an empty body stays empty" 0 "$(wc -c < "$scratch/body" | tr -d ' ')"

request --dump-header "$scratch/head" --output /dev/null --header 'Content-Type:' --data-binary 'x' "$base/echo"
contains "a missing media type falls back to octet-stream" 'Content-Type: application/octet-stream' "$scratch/head"

check "the query does not affect routing" 200 "$(status --data-binary 'q' "$base/echo?secret=token")"

echo "# health and errors"
request --dump-header "$scratch/head" --output "$scratch/body" "$base/healthz"
check "GET /healthz reports ok" '{"status":"ok"}' "$(cat "$scratch/body")"
contains "GET /healthz is JSON" 'Content-Type: application/json' "$scratch/head"

request --head --output "$scratch/head" "$base/healthz"
contains "HEAD /healthz answers 200" 'HTTP/1.1 200 OK' "$scratch/head"
contains "HEAD /healthz has the GET length" 'Content-Length: 16' "$scratch/head"

request --dump-header "$scratch/head" --output "$scratch/body" "$base/missing"
contains "an unknown path answers 404" 'HTTP/1.1 404 Not Found' "$scratch/head"
contains "errors are problem documents" 'Content-Type: application/problem+json' "$scratch/head"
check "the 404 body is a problem document" '{"type":"about:blank","title":"Not Found","status":404}' "$(cat "$scratch/body")"

request --dump-header "$scratch/head" --output /dev/null "$base/echo"
contains "GET /echo answers 405" 'HTTP/1.1 405 Method Not Allowed' "$scratch/head"
contains "GET /echo names the allowed method" 'Allow: POST' "$scratch/head"

request --dump-header "$scratch/head" --output /dev/null --request DELETE "$base/healthz"
contains "DELETE /healthz answers 405" 'HTTP/1.1 405 Method Not Allowed' "$scratch/head"
contains "DELETE /healthz names the allowed methods" 'Allow: GET, HEAD' "$scratch/head"

check "path matching is exact" 404 "$(status --data-binary 'x' "$base/echo/")"

echo "# protocol limits"
head -c 65537 /dev/urandom > "$scratch/large"
check "a body over 64 KiB answers 413" 413 \
    "$(status --header 'Expect:' --data-binary "@$scratch/large" "$base/echo")"
check "a head over 8 KiB answers 431" 431 \
    "$(status --header "X-Padding: $(head -c 9000 /dev/zero | tr '\0' 'a')" "$base/healthz")"
check "a chunked body answers 501" 501 \
    "$(status --header 'Transfer-Encoding: chunked' --data-binary 'x' "$base/echo")"

check "an Expect header answers 417" 417 \
    "$(status --header 'Expect: 100-continue' --data-binary 'x' "$base/echo")"

raw 'BROKEN\r\n\r\n' > "$scratch/raw"
contains "a malformed request answers 400" 'HTTP/1.1 400 Bad Request' "$scratch/raw"
contains "a refused request closes the connection" 'Connection: close' "$scratch/raw"

raw 'GET /healthz HTTP/1.1\r\n' 2 > "$scratch/raw"
contains "a stalled request answers 408" 'HTTP/1.1 408 Request Timeout' "$scratch/raw"

echo "# connections"
check "a connection is reused for a second request" '1 0' \
    "$(request --output /dev/null --output /dev/null --write-out '%{num_connects} ' "$base/healthz" "$base/healthz" | sed 's/ $//')"

raw 'POST /echo HTTP/1.1\r\nHost: e2e\r\nContent-Length: 5\r\n\r\nfirstPOST /echo HTTP/1.1\r\nHost: e2e\r\nContent-Length: 6\r\nConnection: close\r\n\r\nsecond' > "$scratch/raw"
check "pipelined requests are both answered" 2 "$(grep -c 'HTTP/1.1 200 OK' "$scratch/raw")"
if tr -d '\r\n' < "$scratch/raw" | grep -q 'first.*second$'; then
    ok "pipelined replies arrive in request order"
else
    not_ok "pipelined replies arrive in request order"
fi

raw 'GET /healthz HTTP/1.0\r\n\r\n' > "$scratch/raw"
contains "an HTTP/1.0 request is answered" ' 200 OK' "$scratch/raw"

pids=
for index in 1 2 3 4 5 6 7 8; do
    request --output "$scratch/parallel.$index" --data-binary "client $index" "$base/echo" &
    pids="$pids $!"
done
for pid in $pids; do wait "$pid"; done
echoed=0
for index in 1 2 3 4 5 6 7 8; do
    [ "$(cat "$scratch/parallel.$index" 2>/dev/null)" = "client $index" ] && echoed=$((echoed + 1))
done
check "eight simultaneous clients are all served" 8 "$echoed"

echo "# logs"
contains "the access log records the request" '"msg":"request","fields":[["status",200],["request_bytes",12],["response_bytes",12],["method","POST"],["path","/echo"]]' "$log"
lacks "the access log leaves out the query" 'secret' "$log"
if command -v python3 >/dev/null 2>&1; then
    if python3 -c 'import json, sys; [json.loads(line) for line in open(sys.argv[1])]' "$log" 2>/dev/null; then
        ok "every log line is a JSON object"
    else
        not_ok "every log line is a JSON object"
    fi
fi

echo "# graceful shutdown"
stop_server
check "SIGTERM on an idle server exits with status 0" 0 "$server_status"
contains "the drain is logged" '"msg":"drained"' "$log"
if request --output /dev/null "$base/healthz" 2>/dev/null; then
    not_ok "the listener is closed after shutdown"
else
    ok "the listener is closed after shutdown"
fi

# A request is half received when SIGTERM arrives. It still gets its answer.
# The second half is sent only after the server has logged the drain, so the
# order of events does not depend on timing.
start_server ECHO_SHUTDOWN_TIMEOUT_MS=5000
mkfifo "$scratch/pipe"
nc -w 10 127.0.0.1 "$port" < "$scratch/pipe" > "$scratch/raw" &
client_pid=$!
exec 3> "$scratch/pipe"
printf 'POST /echo HTTP/1.1\r\nHost: e2e\r\nContent-Length: 9\r\n\r\nin-f' >&3
sleep 0.5
kill -TERM "$server_pid"
wait_for_log '"msg":"shutdown requested'
printf 'light' >&3
wait "$server_pid"
server_status=$?
server_pid=
exec 3>&-
wait "$client_pid"
contains "a request in flight at SIGTERM is answered" 'in-flight' "$scratch/raw"
contains "a draining server closes the connection" 'Connection: close' "$scratch/raw"
check "the server exits with status 0 after the last response" 0 "$server_status"

# SIGINT takes the same path as SIGTERM, but it cannot be exercised here: a
# shell without job control starts background commands with SIGINT ignored.

# A client that never finishes its request cannot hold the process open.
start_server ECHO_REQUEST_TIMEOUT_MS=60000 ECHO_SHUTDOWN_TIMEOUT_MS=300
{ printf 'POST /echo HTTP/1.1\r\nHost: e2e\r\nContent-Length: 8\r\n\r\nhalf'; sleep 3; } \
    | nc -w 5 127.0.0.1 "$port" > /dev/null 2>&1 &
client_pid=$!
sleep 0.2
stop_server
check "a stuck client is cut off after the drain timeout" 1 "$server_status"
contains "the drain timeout is logged" '"msg":"drain timed out' "$log"
kill "$client_pid" 2>/dev/null
wait "$client_pid" 2>/dev/null

echo "# configuration"
# configure ENV...: run the binary to completion with extra settings.
configure() { env "$@" "$binary" > "$scratch/config.log" 2>&1; }

configure PORT=http
check "an invalid PORT exits with status 2" 2 $?
contains "an invalid PORT is explained" 'PORT must be a number' "$scratch/config.log"

configure ECHO_HOST=256.0.0.1
check "an invalid ECHO_HOST exits with status 2" 2 $?

configure ECHO_REQUEST_TIMEOUT_MS=0
check "a zero request timeout exits with status 2" 2 $?

start_server
configure PORT="$port"
check "a busy port exits with status 1" 1 $?
contains "a busy port is explained" '"msg":"cannot listen' "$scratch/config.log"
stop_server

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
