#!/usr/bin/env bash
set -euo pipefail

probe_dir="$(cd "$(dirname "$0")" && pwd)"
temporary_dir="$(mktemp -d)"
server_pid=""
proxy_pid=""

cleanup() {
	if [[ -n "$proxy_pid" ]]; then
		kill "$proxy_pid" 2>/dev/null || true
		wait "$proxy_pid" 2>/dev/null || true
	fi
	if [[ -n "$server_pid" ]]; then
		kill "$server_pid" 2>/dev/null || true
		wait "$server_pid" 2>/dev/null || true
	fi
	if [[ -n "${temporary_dir:-}" ]]; then
		if [[ "${KEEP_PROBE_OUTPUT:-0}" == "1" ]]; then
			printf 'Probe output retained at %s\n' "$temporary_dir"
		else
			rm -rf "$temporary_dir"
		fi
	fi
}
trap cleanup EXIT INT TERM

for executable in godot4 node openssl python3; do
	if ! command -v "$executable" >/dev/null 2>&1; then
		printf 'Missing required executable: %s\n' "$executable" >&2
		exit 2
	fi
done

firefox_bin="${FIREFOX_BIN:-$(command -v firefox || true)}"
if [[ -z "$firefox_bin" ]]; then
	printf 'Firefox is required; set FIREFOX_BIN to its executable path.\n' >&2
	exit 2
fi
export FIREFOX_BIN="$firefox_bin"

mkdir -p "$temporary_dir/site"
godot4 --headless --path "$probe_dir" --export-debug "Web" "$temporary_dir/site/index.html"
openssl req -x509 -newkey rsa:2048 -sha256 -days 1 -nodes \
	-keyout "$temporary_dir/key.pem" -out "$temporary_dir/cert.pem" \
	-subj "/CN=localhost" \
	-addext "subjectAltName=DNS:localhost,IP:127.0.0.1" >/dev/null 2>&1

godot4 --headless --path "$probe_dir" -- --role=server \
	>"$temporary_dir/server.log" 2>&1 &
server_pid=$!
for _ in {1..100}; do
	if rg -q '^WEBSOCKET_SERVER_LISTENING:' "$temporary_dir/server.log"; then break; fi
	if ! kill -0 "$server_pid" 2>/dev/null; then
		cat "$temporary_dir/server.log" >&2
		exit 1
	fi
	sleep 0.1
done
if ! rg -q '^WEBSOCKET_SERVER_LISTENING:' "$temporary_dir/server.log"; then
	cat "$temporary_dir/server.log" >&2
	printf 'Timed out waiting for the Godot WebSocket server.\n' >&2
	exit 1
fi

node "$probe_dir/proxy.js" \
	--static-root "$temporary_dir/site" \
	--tls-key "$temporary_dir/key.pem" \
	--tls-cert "$temporary_dir/cert.pem" \
	>"$temporary_dir/proxy.log" 2>&1 &
proxy_pid=$!
for _ in {1..100}; do
	if rg -q '^HTTPS_PROXY_LISTENING:' "$temporary_dir/proxy.log"; then break; fi
	if ! kill -0 "$proxy_pid" 2>/dev/null; then
		cat "$temporary_dir/proxy.log" >&2
		exit 1
	fi
	sleep 0.1
done
if ! rg -q '^HTTPS_PROXY_LISTENING:' "$temporary_dir/proxy.log"; then
	cat "$temporary_dir/proxy.log" >&2
	printf 'Timed out waiting for the HTTPS reverse proxy.\n' >&2
	exit 1
fi

set +e
python3 "$probe_dir/browser_driver.py" \
	--url "https://localhost:8443/" \
	--timeout "${PROBE_TIMEOUT:-40}"
status=$?
set -e
if [[ "$status" == "0" ]]; then
	for pattern in \
		'^SERVER_PEER_CONNECTED:1:' \
		'^SERVER_PEER_CONNECTED:2:' \
		'^SERVER_RECEIVED_CLIENT_RPC:attempt=1 ' \
		'^SERVER_RECEIVED_CLIENT_RPC:attempt=2 '; do
		if ! rg -q "$pattern" "$temporary_dir/server.log"; then
			printf 'Expected server evidence was missing: %s\n' "$pattern" >&2
			cat "$temporary_dir/server.log" >&2
			exit 1
		fi
	done
	if [[ "$(rg -c '^SERVER_PEER_DISCONNECTED:' "$temporary_dir/server.log" || true)" -lt 2 ]]; then
		printf 'Expected disconnect and final client-close events were not both observed.\n' >&2
		cat "$temporary_dir/server.log" >&2
		exit 1
	fi
	first_disconnect_line="$(rg -n '^SERVER_PEER_DISCONNECTED:' "$temporary_dir/server.log" | head -n 1 | cut -d: -f1)"
	second_connect_line="$(rg -n '^SERVER_PEER_CONNECTED:2:' "$temporary_dir/server.log" | head -n 1 | cut -d: -f1)"
	if (( first_disconnect_line >= second_connect_line )); then
		printf 'The client reconnected before the server observed its first disconnect.\n' >&2
		cat "$temporary_dir/server.log" >&2
		exit 1
	fi
	if ! rg -q '^BROWSER_RESULT:PASS$' "$temporary_dir/proxy.log"; then
		printf 'The browser did not report a passing result through the HTTPS origin.\n' >&2
		cat "$temporary_dir/proxy.log" >&2
		exit 1
	fi
	cat "$temporary_dir/server.log"
	cat "$temporary_dir/proxy.log"
	exit 0
fi
cat "$temporary_dir/server.log" >&2
cat "$temporary_dir/proxy.log" >&2
exit "$status"
