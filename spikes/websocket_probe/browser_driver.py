#!/usr/bin/env python3
"""Drive Firefox through its built-in Marionette protocol; no third-party package required."""

from __future__ import annotations

import argparse
import json
import os
import socket
import subprocess
import tempfile
import time
from pathlib import Path


def read_exact(connection: socket.socket, size: int) -> bytes:
	data = bytearray()
	while len(data) < size:
		chunk = connection.recv(size - len(data))
		if not chunk:
			raise RuntimeError("Firefox closed the Marionette connection")
		data.extend(chunk)
	return bytes(data)


def read_packet(connection: socket.socket) -> object:
	prefix = bytearray()
	while not prefix.endswith(b":"):
		prefix.extend(read_exact(connection, 1))
	return json.loads(read_exact(connection, int(prefix[:-1])).decode("utf-8"))


def send_packet(connection: socket.socket, packet: list[object]) -> None:
	body = json.dumps(packet, separators=(",", ":")).encode("utf-8")
	connection.sendall(str(len(body)).encode("ascii") + b":" + body)


def command(connection: socket.socket, command_id: int, name: str, params: dict[str, object]) -> object:
	send_packet(connection, [0, command_id, name, params])
	while True:
		response = read_packet(connection)
		if isinstance(response, list) and len(response) >= 4 and response[0] == 1 and response[1] == command_id:
			if response[2] is not None:
				raise RuntimeError(f"{name} failed: {response[2]}")
			return response[3]


def main() -> int:
	parser = argparse.ArgumentParser()
	parser.add_argument("--url", required=True)
	parser.add_argument("--timeout", type=float, default=40)
	parser.add_argument("--firefox", default=os.environ.get("FIREFOX_BIN", "firefox"))
	args = parser.parse_args()

	with tempfile.TemporaryDirectory(prefix="hot-rum-firefox-") as temporary_directory:
		profile = Path(temporary_directory) / "profile"
		profile.mkdir()
		with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as temporary_socket:
			temporary_socket.bind(("127.0.0.1", 0))
			marionette_port = temporary_socket.getsockname()[1]
		profile.joinpath("user.js").write_text(
			'user_pref("security.enterprise_roots.enabled", true);\n'
			'user_pref("network.trr.mode", 5);\n'
			'user_pref("browser.shell.checkDefaultBrowser", false);\n'
			f'user_pref("marionette.port", {marionette_port});\n'
		)
		browser = subprocess.Popen(
			[
				args.firefox,
				"--headless",
				"--no-remote",
				"--new-instance",
				"--marionette",
				"--profile",
				str(profile),
				"about:blank",
			],
			stdout=subprocess.DEVNULL,
			stderr=subprocess.DEVNULL,
		)
		connection = None
		try:
			deadline = time.monotonic() + 15
			while time.monotonic() < deadline:
				try:
					connection = socket.create_connection(("127.0.0.1", marionette_port), timeout=1)
					break
				except OSError:
					if browser.poll() is not None:
						raise RuntimeError(f"Firefox exited with status {browser.returncode}")
					time.sleep(0.2)
			if connection is None:
				raise RuntimeError(f"Firefox Marionette did not start on port {marionette_port}")
			connection.settimeout(10)
			greeting = read_packet(connection)
			if not isinstance(greeting, dict) or greeting.get("marionetteProtocol") != 3:
				raise RuntimeError(f"Unexpected Firefox Marionette greeting: {greeting}")
			session = command(connection, 0, "WebDriver:NewSession", {"acceptInsecureCerts": True, "browserName": "firefox"})
			if not isinstance(session, dict) or not session.get("sessionId"):
				raise RuntimeError(f"Firefox did not create a WebDriver session: {session}")
			command(connection, 1, "WebDriver:Navigate", {"url": args.url})
			deadline = time.monotonic() + args.timeout
			while time.monotonic() < deadline:
				connection.settimeout(5)
				title_result = command(connection, 2, "WebDriver:GetTitle", {})
				title = title_result.get("value") if isinstance(title_result, dict) else title_result
				if title == "PROBE:PASS":
					print("BROWSER_PROBE_PASS")
					return 0
				if isinstance(title, str) and title.startswith("PROBE:FAIL"):
					raise RuntimeError(f"Browser probe reported failure: {title}")
				time.sleep(0.25)
			raise RuntimeError(f"Browser probe timed out; final page title was {title!r}")
		finally:
			if connection is not None:
				try:
					connection.settimeout(2)
					command(connection, 3, "WebDriver:DeleteSession", {})
				except (OSError, RuntimeError, ValueError):
					pass
				connection.close()
			browser.terminate()
			try:
				browser.wait(timeout=10)
			except subprocess.TimeoutExpired:
				browser.kill()
				browser.wait(timeout=5)


if __name__ == "__main__":
	try:
		raise SystemExit(main())
	except Exception as error:
		print(f"BROWSER_PROBE_FAIL:{error}")
		raise SystemExit(1)
