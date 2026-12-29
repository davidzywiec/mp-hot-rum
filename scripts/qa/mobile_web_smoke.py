#!/usr/bin/env python3
"""Exercise a Web export with simulated phone touch. Requires Playwright and Pillow."""
import functools
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import threading
import time
from urllib.parse import urlencode

from PIL import Image
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[2]


class QuietHandler(SimpleHTTPRequestHandler):
    def log_message(self, *_args):
        pass


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def selection_pixels(page):
    image = Image.open(BytesIO(page.screenshot(scale="css"))).convert("RGB")
    return sum(1 for r, g, b in image.crop((76, 300, 768, 385)).getdata()
               if r < 145 and 100 < g < 205 and b > 225)


def meld_viewer_visible(page):
    image = Image.open(BytesIO(page.screenshot(scale="css"))).convert("RGB")
    return sum(1 for r, g, b in image.crop((95, 10, 280, 55)).getdata()
               if r < 120 and g < 120 and b < 120) > 100


def main():
    handler = functools.partial(QuietHandler, directory=str(ROOT / "Web Export"))
    server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    port = free_port()
    origin = f"http://127.0.0.1:{server.server_port}"
    env = {**os.environ, "HOTRUM_GATEWAY_PORT": str(port), "HOTRUM_ALLOWED_ORIGINS": origin,
           "HOTRUM_WORKER_COMMAND": json.dumps(["godot4", "--headless", "--path", str(ROOT),
                                                "--server", "--short-countdown"])}
    gateway = subprocess.Popen([sys.executable, str(ROOT / "Server Export/room_gateway.py")],
                               env=env, stdout=subprocess.DEVNULL)
    url = origin + "/?" + urlencode({"server_url": f"ws://127.0.0.1:{port}/game"})
    try:
        for _ in range(100):
            try:
                with socket.create_connection(("127.0.0.1", port), timeout=.1):
                    break
            except OSError:
                if gateway.poll() is not None:
                    raise RuntimeError("Room gateway failed to start")
                time.sleep(.1)
        with sync_playwright() as playwright:
            options = {"headless": True, "args": ["--enable-webgl", "--use-angle=swiftshader"]}
            if os.getenv("CHROME_BIN"):
                options["executable_path"] = os.environ["CHROME_BIN"]
            browser = playwright.chromium.launch(**options)
            try:
                def phone(portrait=False):
                    context = browser.new_context(
                        viewport={"width": 390, "height": 844} if portrait else {"width": 844, "height": 390},
                        device_scale_factor=2, is_mobile=True, has_touch=True)
                    page = context.new_page()
                    page.sent_frames = []
                    page.on("websocket", lambda ws: ws.on("framesent", page.sent_frames.append))
                    page.add_init_script("""
                        window.testSockets = [];
                        const OriginalWebSocket = window.WebSocket;
                        window.WebSocket = class extends OriginalWebSocket {
                            constructor(...args) { super(...args); window.testSockets.push(this); }
                        };
                    """)
                    page.goto(url, wait_until="load")
                    if portrait:
                        page.locator("#rotate-prompt").wait_for(state="visible", timeout=30000)
                        page.set_viewport_size({"width": 844, "height": 390})
                    page.locator("#rotate-prompt").wait_for(state="hidden", timeout=30000)
                    page.locator("#startup-status").wait_for(state="hidden", timeout=60000)
                    page.wait_for_timeout(1500)
                    return page

                host = phone(portrait=True)
                host.touchscreen.tap(200, 20)
                host.keyboard.type("TouchHost")
                host.keyboard.press("Enter")
                with host.expect_response(lambda r: r.url.endswith("/rooms") and r.request.method == "POST") as result:
                    host.touchscreen.tap(422, 160)
                assert result.value.status == 200
                code = result.value.json()["code"]
                host.wait_for_timeout(2000)
                guest = phone()
                guest.touchscreen.tap(200, 20)
                guest.keyboard.type("TouchGuest")
                guest.keyboard.press("Enter")
                guest.touchscreen.tap(200, 120)
                guest.keyboard.type(code)
                guest.keyboard.press("Enter")
                with guest.expect_websocket() as connection:
                    guest.touchscreen.tap(422, 200)
                assert f"room={code}" in connection.value.url
                guest.wait_for_timeout(2000)
                host.touchscreen.tap(422, 372)
                guest.touchscreen.tap(422, 372)
                host.wait_for_timeout(1000)
                host.touchscreen.tap(422, 334)
                host.wait_for_timeout(9000)
                # The player without a pickup prompt can inspect the Meld Viewer.
                viewer_page = None
                for page in (host, guest):
                    page.touchscreen.tap(510, 129)
                    page.wait_for_timeout(500)
                    if meld_viewer_visible(page):
                        viewer_page = page
                        break
                assert viewer_page is not None, "View Melds did not open"
                viewer_page.touchscreen.tap(700, 30)
                viewer_page.wait_for_timeout(500)
                assert not meld_viewer_visible(viewer_page), "Back to Game did not close viewer"
                # The current player can pick up the discard without a Claim Window.
                for page in (host, guest):
                    page.touchscreen.tap(480, 225)
                host.wait_for_timeout(1500)
                before = [selection_pixels(page) for page in (host, guest)]
                for page in (host, guest):
                    page.touchscreen.tap(110, 330)
                host.wait_for_timeout(1500)
                after = [selection_pixels(page) for page in (host, guest)]
                selected = [a > b + 30 for a, b in zip(after, before)]
                assert any(selected), (before, after)
                active = (host, guest)[selected.index(True)]
                if os.getenv("MOBILE_SMOKE_SCREENSHOTS"):
                    active.screenshot(path=os.environ["MOBILE_SMOKE_SCREENSHOTS"] + "/selected.png", scale="css")
                frame_count = len(active.sent_frames)
                active.touchscreen.tap(490, 232)
                active.wait_for_timeout(1500)
                assert len(active.sent_frames) > frame_count, "Discard did not send a game action"
                guest.evaluate("window.testSockets.forEach(socket => socket.close())")
                guest.wait_for_timeout(3000)
                with guest.expect_websocket(timeout=30000) as reconnect:
                    guest.touchscreen.tap(422, 200)
                assert f"room={code}" in reconnect.value.url
                guest.wait_for_timeout(2000)
                assert guest.evaluate("window.testSockets.some(socket => socket.readyState === WebSocket.OPEN)")
                print("[MOBILE_WEB][PASS] Landscape boot, touch create/join, start, pickup, selection and reconnect")
            finally:
                browser.close()
    finally:
        gateway.terminate()
        gateway.wait(timeout=15)
        server.shutdown()
        server.server_close()
        thread.join()


if __name__ == "__main__":
    main()
