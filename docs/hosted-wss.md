# Hosted game endpoint

The hosted Compose configuration runs Caddy in front of the Godot server.
Players connect to `wss://<game-host>/game`. Caddy terminates TLS and forwards
WebSocket connections to `hotrum-server:7000` on the Compose network. The
server's host port is bound to loopback for local access.

## Prepare the host

1. In the EC2 region containing the server, allocate or reuse an Elastic IP and
   associate it with the instance. An Elastic IP can incur charges.
2. Create an A record for the game hostname, such as `ws.example.com`, pointing
   to the Elastic IP. Use the authoritative DNS provider for the domain.
3. Allow inbound TCP 80 and 443 in the EC2 security group. Restrict SSH to the
   administrator's addresses. Remove public access to port 7000 once the hosted
   proxy is serving traffic. Check the host firewall as well.
4. Install Docker Engine and the Compose plugin on the host. Ensure ports 80 and
   443 are free and DNS resolves to the instance before starting Caddy.

## Start and verify

From `Server Export`, after exporting the Linux server and copying the
deployment files to the host, create a `.env` file alongside the Compose files
with `HOTRUM_WS_HOST=ws.example.com`. Compose reads it on each invocation.
Use the actual game hostname. The file can also be replaced by exporting the
variable in each shell session.

```bash
docker compose -f docker-compose.yml -f docker-compose.hosted.yml config
docker compose -f docker-compose.yml -f docker-compose.hosted.yml up -d --build
docker compose -f docker-compose.yml -f docker-compose.hosted.yml logs -f
```

Caddy obtains and renews the certificate automatically. Keep the `caddy_data`
volume when restarting or replacing containers. The hostname must resolve
publicly and ports 80 and 443 must be reachable for certificate issuance.

Check `https://ws.example.com/healthz` for the proxy response. Then open the
web game with its `server_url` set to `wss://ws.example.com/game`. Join the
Lobby, start a Game, and reconnect after disconnecting. The health URL checks
the proxy only, so use the game flow to verify the backend.

## Restart and replace the host

```bash
docker compose -f docker-compose.yml -f docker-compose.hosted.yml restart hotrum-server
docker compose -f docker-compose.yml -f docker-compose.hosted.yml exec caddy caddy reload --config /etc/caddy/Caddyfile
docker compose -f docker-compose.yml -f docker-compose.hosted.yml restart caddy
docker compose -f docker-compose.yml -f docker-compose.hosted.yml logs --tail=100 caddy hotrum-server
```

After changing the hostname in `.env`, recreate Caddy to load the new
environment with `up -d --force-recreate caddy` using the same Compose files.

For a replacement instance, deploy the same release and Compose files, set
`HOTRUM_WS_HOST`, and move the Elastic IP to the replacement. Preserve the
Caddy data volume where practical. Verify HTTPS and a browser Game after the
move. In-progress Games live in server memory and end when the server stops.
To roll back, restore the previous server release and Compose files, then
rebuild and start the services with the same hostname.
