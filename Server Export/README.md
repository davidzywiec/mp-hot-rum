# Server Export

This folder contains a Linux export plus a Docker setup to run a dedicated server
in headless mode. Follow the steps below to build and run the server locally.

## Prerequisites

- Docker Desktop installed and running.
- A Linux export in this folder:
  - `MP Hot Rum.x86_64`
  - `MP Hot Rum.pck`

## Step 1: Build the Docker image

From this folder:

```bash
docker build -t hotrum-server .
```

## Step 2: Run the WebSocket server (foreground)

```bash
docker run --rm -p 7000:7000/tcp hotrum-server
```

The server accepts WebSocket connections on TCP port `7000`. Connect a local
client with `ws://localhost:7000`. For hosted play, terminate TLS at a reverse
proxy and connect clients to its public `wss://` URL; forward WebSocket upgrade
requests from the proxy to this private TCP listener.

To run a local ENet server instead, override the transport and publish UDP:

```bash
docker run --rm -e HOTRUM_TRANSPORT=enet -p 7000:7000/udp hotrum-server
```

## Step 3 (optional): Run with Docker Compose

```bash
docker compose up --build
```

Detached (run in background):

```bash
docker compose up -d --build
```

View logs:

```bash
docker compose logs -f
```

Stop:

```bash
docker compose down
```

## Troubleshooting

- **Port already in use**: Stop the existing container or use a different host port.
- **Missing export files**: Re-export the Linux build into this folder.

## Notes

- The Docker server defaults to WebSocket on TCP port `7000`.
- Set `HOTRUM_TRANSPORT` to `enet` or `websocket` and `HOTRUM_PORT` to choose
  the listener at runtime. ENet and WebSocket are separate server modes; one
  server process cannot accept both transports at once.
- The game client selects WebSocket when its server address starts with
  `ws://` or `wss://`; plain hostnames use ENet on UDP port `7000`.
- Native clients can set `HOTRUM_TLS_CA_FILE` to a PEM certificate authority
  file when the hosted endpoint uses a private CA. Public certificates use the
  default trust store.
- If you rename the export files, update the `Dockerfile` COPY lines.
