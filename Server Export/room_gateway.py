#!/usr/bin/env python3
"""Route WebSocket connections to isolated Godot room processes."""
import asyncio
from collections import deque
import json
import os
import secrets
import signal
import socket
import time
from urllib.parse import parse_qs, urlsplit

PORT = int(os.getenv("HOTRUM_GATEWAY_PORT", "7000"))
MAX_ROOMS = int(os.getenv("HOTRUM_MAX_ROOMS", "16"))
EMPTY_SECONDS = float(os.getenv("HOTRUM_EMPTY_ROOM_SECONDS", "300"))
COMMAND = json.loads(os.getenv("HOTRUM_WORKER_COMMAND", '["/app/server","--headless","--audio-driver","Dummy","--server","--main-pack","/app/server.pck"]'))
ORIGINS = set(os.getenv("HOTRUM_ALLOWED_ORIGINS", "https://play.hotrumgame.com,http://localhost:8000,http://127.0.0.1:8000").split(","))
rooms = {}
creations = deque()
starting_rooms = 0
closed_rooms = {}
client_creations = {}


async def watch_worker(process, port, ready):
    async for line in process.stdout:
        if f"Server successfully started on port {port}".encode() in line:
            ready.set()
        print(line.decode(errors="replace").rstrip(), flush=True)


def worker_listens_on_port(pid, port):
    """On Linux, confirm the listener belongs to this worker."""
    try:
        owned = set()
        for fd in os.listdir(f"/proc/{pid}/fd"):
            try:
                owned.add(os.readlink(f"/proc/{pid}/fd/{fd}"))
            except OSError:
                continue
        with open("/proc/net/tcp") as sockets:
            for line in sockets:
                fields = line.split()
                if len(fields) > 9 and fields[3] == "0A" and fields[1].endswith(f":{port:04X}"):
                    if f"socket:[{fields[9]}]" in owned:
                        return True
    except OSError:
        pass
    return False


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


async def stop_worker(room):
    process = room["process"]
    if process.returncode is None:
        process.terminate()
        try:
            await asyncio.wait_for(process.wait(), 5)
        except asyncio.TimeoutError:
            process.kill()
            await process.wait()


def allow_creation(address):
    now = time.monotonic()
    for key, attempts in list(client_creations.items()):
        while attempts and now - attempts[0] > 60:
            attempts.popleft()
        if not attempts:
            client_creations.pop(key, None)
    if address not in client_creations and len(client_creations) >= 4096:
        return False
    attempts = client_creations.setdefault(address, deque())
    if len(attempts) >= 5:
        return False
    attempts.append(now)
    return True


async def create_room():
    global starting_rooms
    now = time.monotonic()
    while creations and now - creations[0] > 60:
        creations.popleft()
    if len(rooms) + starting_rooms >= MAX_ROOMS or len(creations) >= 30:
        return None
    creations.append(now)
    code = secrets.token_hex(8).upper()
    while code in rooms:
        code = secrets.token_hex(8).upper()
    port = free_port()
    env = {**os.environ, "HOTRUM_TRANSPORT": "websocket", "HOTRUM_PORT": str(port),
           "HOTRUM_BIND_ADDRESS": "127.0.0.1"}
    starting_rooms += 1
    try:
        process = await asyncio.create_subprocess_exec(
            *COMMAND, env=env, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.STDOUT
        )
    except OSError:
        return None
    finally:
        starting_rooms -= 1
    room = {"process": process, "port": port, "connections": 0, "last_used": now}
    rooms[code] = room
    ready = asyncio.Event()
    room["monitor"] = asyncio.create_task(watch_worker(process, port, ready))
    try:
        deadline = time.monotonic() + 30
        while process.returncode is None and time.monotonic() < deadline:
            if ready.is_set() or worker_listens_on_port(process.pid, port):
                room["last_used"] = time.monotonic()
                return code
            await asyncio.sleep(.1)
    except asyncio.CancelledError:
        rooms.pop(code, None)
        await stop_worker(room)
        raise
    rooms.pop(code, None)
    await stop_worker(room)
    return None


async def reply(writer, status, body, origin=None):
    data = json.dumps(body).encode()
    cors = ""
    if origin in ORIGINS:
        cors = f"Access-Control-Allow-Origin: {origin}\r\nVary: Origin\r\nAccess-Control-Allow-Methods: GET, POST, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type\r\n"
    writer.write((f"HTTP/1.1 {status}\r\nContent-Type: application/json\r\n"
                  f"Content-Length: {len(data)}\r\nConnection: close\r\n{cors}\r\n").encode() + data)
    await writer.drain()


async def copy_stream(reader, writer):
    while data := await asyncio.wait_for(reader.read(65536), 600):
        writer.write(data)
        await writer.drain()


async def handle(reader, writer):
    upstream = None
    room = None
    try:
        raw = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 10)
        lines = raw.decode("latin1").split("\r\n")
        method, target, version = lines[0].split(" ", 2)
        headers = dict(line.split(":", 1) for line in lines[1:] if ":" in line)
        headers = {k.lower(): v.strip() for k, v in headers.items()}
        origin = headers.get("origin")
        url = urlsplit(target)
        if origin and origin not in ORIGINS:
            await reply(writer, "403 Forbidden", {"error": "Origin not allowed"})
        elif (url.path == "/rooms" or url.path.startswith("/rooms/")) and method == "OPTIONS":
            await reply(writer, "200 OK", {}, origin)
        elif url.path.startswith("/rooms/") and method == "GET":
            code = url.path.removeprefix("/rooms/").upper()
            found = rooms.get(code)
            if found and found["process"].returncode is None:
                status = "409 Conflict" if found["connections"] >= 6 else "200 OK"
            else:
                status = "410 Gone" if code in closed_rooms else "404 Not Found"
            await reply(writer, status, {}, origin)
        elif url.path == "/rooms" and method == "POST":
            # Caddy sets X-Forwarded-For to the client address on the hosted path.
            address = headers.get("x-forwarded-for", str(writer.get_extra_info("peername"))).split(",")[0].strip()
            if not allow_creation(address):
                await reply(writer, "429 Too Many Requests", {"error": "Try again later"}, origin)
                return
            code = await create_room()
            await reply(writer, "200 OK" if code else "503 Service Unavailable",
                        {"code": code} if code else {"error": "Room capacity reached"}, origin)
        elif url.path == "/game" and method == "GET" and headers.get("upgrade", "").lower() == "websocket":
            code = parse_qs(url.query).get("room", [""])[0].upper()
            room = rooms.get(code)
            if not room or room["process"].returncode is not None:
                room = None
                await reply(writer, "404 Not Found", {"error": "Room not found"}, origin)
            elif room["connections"] >= 6:
                room = None
                await reply(writer, "409 Conflict", {"error": "Room full"}, origin)
            else:
                room["connections"] += 1
                room["last_used"] = time.monotonic()
                upstream_reader, upstream = await asyncio.open_connection("127.0.0.1", room["port"])
                upstream.write((f"GET /game {version}\r\n" + "\r\n".join(lines[1:])).encode("latin1"))
                await upstream.drain()
                response = await asyncio.wait_for(upstream_reader.readuntil(b"\r\n\r\n"), 5)
                writer.write(response)
                await writer.drain()
                if not response.startswith(b"HTTP/1.1 101"):
                    return
                tasks = [asyncio.create_task(copy_stream(reader, upstream)),
                         asyncio.create_task(copy_stream(upstream_reader, writer))]
                _, pending = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
                for task in pending:
                    task.cancel()
                await asyncio.gather(*tasks, return_exceptions=True)
        else:
            await reply(writer, "404 Not Found", {"error": "Not found"}, origin)
    except (OSError, ValueError, asyncio.TimeoutError, asyncio.IncompleteReadError, asyncio.LimitOverrunError):
        pass
    finally:
        if room is not None:
            room["connections"] -= 1
            room["last_used"] = time.monotonic()
        if upstream:
            upstream.close()
        writer.close()


async def reap():
    while True:
        await asyncio.sleep(min(5, max(.2, EMPTY_SECONDS / 2)))
        now = time.monotonic()
        for code, room in list(rooms.items()):
            if room["process"].returncode is not None or (
                room["connections"] == 0 and now - room["last_used"] >= EMPTY_SECONDS
            ):
                rooms.pop(code, None)
                closed_rooms[code] = now
                await stop_worker(room)
        for code, closed_at in list(closed_rooms.items()):
            if now - closed_at > EMPTY_SECONDS:
                closed_rooms.pop(code, None)
        while len(closed_rooms) > 256:
            closed_rooms.pop(next(iter(closed_rooms)))


async def main():
    stop = asyncio.Event()
    loop = asyncio.get_running_loop()
    for sig in (signal.SIGINT, signal.SIGTERM):
        loop.add_signal_handler(sig, stop.set)
    server = await asyncio.start_server(handle, "0.0.0.0", PORT, limit=16384)
    reaper = asyncio.create_task(reap())
    try:
        async with server:
            await stop.wait()
    finally:
        reaper.cancel()
        await asyncio.gather(*(stop_worker(room) for room in list(rooms.values())))


if __name__ == "__main__":
    asyncio.run(main())
