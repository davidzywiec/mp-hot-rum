#!/usr/bin/env bash
set -euo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
godot_bin="${GODOT_BIN:-godot4}"
server_port="${HOTRUM_TEST_SERVER_PORT:-17000}"
tls_port="${HOTRUM_TEST_TLS_PORT:-18443}"
temporary_dir="$(mktemp -d)"
server_pid=""
proxy_pid=""

cleanup() {
  if [[ -n "$proxy_pid" ]]; then kill "$proxy_pid" 2>/dev/null || true; fi
  if [[ -n "$server_pid" ]]; then kill "$server_pid" 2>/dev/null || true; fi
  if [[ "${KEEP_SMOKE_LOGS:-0}" == "1" ]]; then
    echo "Logs: $temporary_dir"
  else
    rm -rf "$temporary_dir"
  fi
}
trap cleanup EXIT

openssl req -x509 -newkey rsa:2048 -sha256 -days 1 -nodes \
  -keyout "$temporary_dir/key.pem" -out "$temporary_dir/cert.pem" \
  -subj "/CN=localhost" -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" >/dev/null 2>&1

HOTRUM_TRANSPORT=websocket HOTRUM_PORT="$server_port" \
  "$godot_bin" --headless --path "$root_dir" --server --short-countdown \
  >"$temporary_dir/server.log" 2>&1 &
server_pid="$!"
node "$root_dir/scripts/qa/websocket_tls_proxy.js" "$temporary_dir/key.pem" \
  "$temporary_dir/cert.pem" "$tls_port" "$server_port" >"$temporary_dir/proxy.log" 2>&1 &
proxy_pid="$!"

for _ in {1..100}; do
  if rg -q "Server successfully started" "$temporary_dir/server.log" && rg -q TLS_PROXY_READY "$temporary_dir/proxy.log"; then break; fi
  if ! kill -0 "$server_pid" 2>/dev/null || ! kill -0 "$proxy_pid" 2>/dev/null; then
    cat "$temporary_dir/server.log" "$temporary_dir/proxy.log" >&2
    exit 1
  fi
  sleep 0.1
done
if ! rg -q "Server successfully started" "$temporary_dir/server.log" || ! rg -q TLS_PROXY_READY "$temporary_dir/proxy.log"; then
  cat "$temporary_dir/server.log" "$temporary_dir/proxy.log" >&2
  exit 1
fi

for mode in invalid valid; do
  args=(--headless-smoke "--endpoint=wss://localhost:$tls_port/game")
  if [[ "$mode" == "invalid" ]]; then args+=(--invalid-name); fi
  if ! HOTRUM_TLS_CA_FILE="$temporary_dir/cert.pem" "$godot_bin" --headless --path "$root_dir" \
    res://scenes/test/WebSocketFlowClient.tscn -- "${args[@]}" >"$temporary_dir/$mode.log" 2>&1; then
    cat "$temporary_dir/$mode.log" "$temporary_dir/server.log" "$temporary_dir/proxy.log" >&2
    exit 1
  fi
  rg '\[WEBSOCKET_FLOW\]\[PASS\]' "$temporary_dir/$mode.log"
done
