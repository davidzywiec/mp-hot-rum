import base64
import json
import tempfile
import os
from pathlib import Path
import socket
import subprocess
import sys
import time
import unittest
from urllib.request import Request, urlopen
from urllib.error import HTTPError

ROOT = Path(__file__).resolve().parents[2]


class RoomGatewayTest(unittest.TestCase):
    def setUp(cls):
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            cls.port = sock.getsockname()[1]
        cls.gateway = subprocess.Popen(
            [sys.executable, str(ROOT / "Server Export/room_gateway.py")],
            env={**os.environ, "HOTRUM_GATEWAY_PORT": str(cls.port),
                 "HOTRUM_MAX_ROOMS": "2", "HOTRUM_EMPTY_ROOM_SECONDS": "4",
                 "HOTRUM_WORKER_COMMAND": json.dumps(["godot4", "--headless", "--path", str(ROOT), "--server"])},
            stdout=subprocess.DEVNULL,
        )
        for _ in range(100):
            try:
                with socket.create_connection(("127.0.0.1", cls.port), timeout=.1):
                    return
            except OSError:
                if cls.gateway.poll() is not None:
                    break
                time.sleep(.1)
        cls.gateway.terminate()
        raise RuntimeError("Gateway did not start")

    def tearDown(cls):
        cls.gateway.terminate()
        cls.gateway.wait(timeout=10)

    def create_room(self):
        with urlopen(Request(f"http://127.0.0.1:{self.port}/rooms", method="POST"), timeout=15) as response:
            return json.load(response)["code"]

    def test_parallel_games_are_isolated_and_reconnect(self):
        codes = [self.create_room(), self.create_room()]
        processes = []
        with tempfile.TemporaryDirectory() as directory:
            for index, code in enumerate(codes):
                log = open(Path(directory) / f"{index}.log", "w+")
                process = subprocess.Popen([
                    "godot4", "--headless", "--path", str(ROOT),
                    "res://scenes/test/WebSocketFlowClient.tscn", "--",
                    "--headless-smoke", f"--endpoint=ws://127.0.0.1:{self.port}/game?room={code}",
                    f"--player-name=RoomPlayer{index}", f"--forbidden-name=RoomPlayer{1-index}"
                ], stdout=log, stderr=subprocess.STDOUT)
                processes.append((process, log))
            try:
                for process, log in processes:
                    status = process.wait(timeout=100)
                    log.seek(0)
                    output = log.read()
                    self.assertEqual(status, 0, output[-6000:])
                    self.assertIn("[WEBSOCKET_FLOW][PASS]", output)
            finally:
                for process, log in processes:
                    if process.poll() is None:
                        process.kill()
                        process.wait()
                    log.close()

    def test_unknown_and_full_room_rejected(self):
        code = self.create_room()
        def connect(room):
            sock = socket.create_connection(("127.0.0.1", self.port), timeout=5)
            key = base64.b64encode(os.urandom(16)).decode()
            sock.sendall((f"GET /game?room={room} HTTP/1.1\r\nHost: localhost\r\n"
                          f"Upgrade: websocket\r\nConnection: Upgrade\r\n"
                          f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n").encode())
            status = sock.recv(4096).split(b"\r\n")[0]
            return sock, status
        with urlopen(f"http://127.0.0.1:{self.port}/rooms/{code}") as response:
            self.assertEqual(response.status, 200)
        with self.assertRaises(HTTPError) as missing:
            urlopen(f"http://127.0.0.1:{self.port}/rooms/INVALID")
        self.assertEqual(missing.exception.code, 404)
        missing.exception.close()
        unknown, status = connect("INVALID")
        unknown.close()
        self.assertIn(b"404", status)
        clients = []
        try:
            for _ in range(6):
                client, status = connect(code)
                clients.append(client)
                self.assertIn(b"101", status)
            with self.assertRaises(HTTPError) as full:
                urlopen(f"http://127.0.0.1:{self.port}/rooms/{code}")
            self.assertEqual(full.exception.code, 409)
            full.exception.close()
            extra, status = connect(code)
            extra.close()
            self.assertIn(b"409", status)
        finally:
            for client in clients:
                client.close()

    def test_room_creation_limit_and_expiry(self):
        first = self.create_room()
        second = self.create_room()
        self.assertNotEqual(first, second)
        with self.assertRaises(HTTPError) as rejected:
            self.create_room()
        self.assertEqual(rejected.exception.code, 503)
        rejected.exception.close()
        time.sleep(7)
        third = self.create_room()
        self.assertNotIn(third, (first, second))


if __name__ == "__main__":
    unittest.main()
