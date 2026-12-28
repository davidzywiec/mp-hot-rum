# Private Games

The hosted endpoint uses a room gateway on port 7000. Creating a Game sends
POST /rooms to the same host as the WebSocket endpoint. The gateway starts an
isolated headless Godot process on a loopback port and returns a random
16-character room code. Joining connects to /game?room=CODE. Share the code
with friends in the Lobby. Each worker owns its own Lobby, game state and
private Hands.

## Limits and lifecycle

The gateway defaults to 16 rooms, six connections per room, 30 global creation attempts per minute and five per client address per minute, and a five-minute empty-room expiry. Set
HOTRUM_MAX_ROOMS and HOTRUM_EMPTY_ROOM_SECONDS in the hosted Compose service
environment to adjust the first and last limits. Size the room limit to the
EC2 host's available memory and CPU before release. A worker failure or host
restart ends its Game. Empty rooms expire after the reconnect grace period.
Codes are bearer invitations and should be shared privately.

HOTRUM_ALLOWED_ORIGINS is a comma-separated list of browser origins permitted
to call the gateway. The default includes https://play.hotrumgame.com and
localhost/127.0.0.1 on port 8000. Configure it for other preview origins.

## Local verification

Refresh the Linux server export using the command in AGENTS.md before a
Docker build. From Server Export, set HOTRUM_WS_HOST and run the hosted
Compose files as described in hosted-wss.md. For automated isolated process
tests, run python3 scripts/test/test_room_gateway.py from the repository root.
The test starts temporary Godot workers and checks parallel games, reconnect,
room limits, and expiry.

Use two browser clients to create a Game and join with its code. Create a
second Game in a separate browser session and confirm that neither Lobby
shows the other group's players. Start both Games, exercise turns, and
reconnect a player to their original room.

## Release

Deploy matching server and web builds together. The hosted gateway requires
room codes and does not accept the previous unscoped /game endpoint. Keep the
previous server image, Compose files, and web release for rollback. Release
only after review, since switching the gateway interrupts existing Games.
