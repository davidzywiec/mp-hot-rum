# WebSocket multiplayer browser probe

This isolated Godot project is the proof of concept for [issue #46](https://github.com/davidzywiec/mp-hot-rum/issues/46). It exports a minimal Godot Web client, connects it to a headless Godot WebSocket server through a local HTTPS reverse proxy, exchanges reliable RPCs in both directions, deliberately disconnects, then reconnects and repeats the exchange.

## Run the probe

Requirements:

- Godot 4.4.1 with the matching Web export template installed
- Node.js, Python 3, OpenSSL, ripgrep, and Firefox

From the repository root:

```bash
spikes/websocket_probe/run.sh
```

The Firefox automation uses a temporary profile and accepts the probe's short-lived, self-signed local certificate only for that test session. It does not add a certificate exception to the user's normal browser profile. Set `KEEP_PROBE_OUTPUT=1` to retain the server and proxy logs. Set `PROBE_TIMEOUT=60` to change the browser result timeout.

## What the probe runs

```text
Godot Web client in Firefox
  wss://localhost:8443/game
        │ HTTPS/TLS + WebSocket upgrade
        ▼
Local Node HTTPS reverse proxy and static export server
  TLS ends here; upgrade headers are passed through
        │ ws://127.0.0.1:9000/game
        ▼
Headless Godot WebSocketMultiplayerPeer
```

The Godot server binds only to `127.0.0.1:9000`. The Node proxy serves the exported Web build and listens on `127.0.0.1:8443`; its `/game` upgrade forwards to the server and tunnels traffic in both directions. The probe checks that the server receives a client RPC after the client receives a server RPC, observes the first connection disconnect, then observes a second connection and RPC exchange. A final browser status is reported back to the HTTPS origin.

The local proxy is a test fixture, not production deployment configuration. A production endpoint can use Caddy on the existing EC2 host or an AWS Application Load Balancer with a WebSocket-capable target. Terminate TLS at that ingress, forward `Upgrade`, `Connection`, and `Sec-WebSocket-*` headers, keep the Godot listener private, use a stable DNS name/certificate, and configure idle timeouts to suit long-lived game connections. The client needs a reconnect strategy for network interruptions.

## Transport recommendation

The browser-to-server WSS path works with Godot 4.4.1, including RPCs marked `reliable`, through an HTTPS reverse proxy. Native Godot clients can use `WebSocketMultiplayerPeer` too, so the simplest hosted setup is to use WSS for both browser and hosted Windows clients.

The current game uses `ENetMultiplayerPeer` for its hosted server and Windows client. The project attaches one `multiplayer_peer` to the default `MultiplayerAPI`; that peer cannot accept ENet/UDP and WebSocket connections at the same time. Keep ENet only for a separately selected direct/LAN host path or a separately managed server process. Do not expect the current ENet server to serve browser and Windows WSS clients without migrating its hosted transport.

For the production change, keep the gameplay RPC interface stable and centralize peer creation behind a small transport factory used by the client and dedicated server. The hosted path should select `WebSocketMultiplayerPeer` from a configured `wss://` endpoint while assigning just one peer to the default `MultiplayerAPI`; transport-specific setup should not spread into turn, Lobby, or scoring code.

The reconnect in this probe creates a fresh transport connection and repeats registration-level RPCs. It does not validate restoration of a live game's seat, private Hand, or turn state. That remains part of the production transport/reconnect implementation.
