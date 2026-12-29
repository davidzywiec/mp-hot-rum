# Mobile Web testing

The Web export uses Godot's Compatibility renderer (WebGL 2). The native
Mobile renderer uses graphics APIs unavailable to Web exports. Touch devices
play in landscape and see a rotation prompt in portrait. The shell respects
safe-area insets and caps canvas pixel ratio at 2. Desktop controls remain
available.

Tap cards to select or deselect them. Use Left and Right above the Hand to
reorder one selected card. Swipe the Hand horizontally to see more cards.
The room code stays visible in the Lobby for sharing if clipboard access is
unavailable. After a lost connection, rejoin the prefilled room from the menu
to recover an active Game seat.

## Automated smoke check

Install Playwright and Pillow in a Python virtual environment, then install
Chromium or set CHROME_BIN to a Chromium-compatible executable.

~~~bash
python3 -m venv .tmp/mobile-test-env
source .tmp/mobile-test-env/bin/activate
python3 -m pip install playwright pillow
python3 -m playwright install chromium
mkdir -p "Web Export"
godot4 --headless --path . --export-release "Web (Browser)" "Web Export/index.html"
python3 scripts/qa/mobile_web_smoke.py
~~~

The check starts an isolated local gateway and Godot workers. It exercises
portrait guidance, landscape startup, touch room creation and joining,
readiness, Game start, pickup, selection and reconnect in Chromium.

## Real devices

Export the Web build as above. Find the Mac's LAN address, then start a
gateway and Web server from the repository root. Replace MAC_LAN_IP below.

~~~bash
export HOTRUM_GATEWAY_PORT=27000
export HOTRUM_ALLOWED_ORIGINS=http://MAC_LAN_IP:18080
export HOTRUM_WORKER_COMMAND="$(python3 -c 'import json,os; print(json.dumps(["godot4","--headless","--path",os.getcwd(),"--server"]))')"
python3 "Server Export/room_gateway.py"
~~~

In a second terminal run

~~~bash
python3 -m http.server 18080 --bind 0.0.0.0 --directory "Web Export"
~~~

On the same Wi-Fi, open
`http://MAC_LAN_IP:18080/?server_url=ws%3A%2F%2FMAC_LAN_IP%3A27000%2Fgame`
with the address substituted in both places. Allow the ports through the Mac
firewall only on a trusted network. Use a separately approved HTTPS staging
deployment with a trusted certificate to verify the hosted path.

Check Android Chrome and iPhone Safari in landscape. Test keyboard entry,
room sharing, two-device play, scrolling and reordering a long Hand, draft
and discard actions, audio after a tap, rotation, and background/foreground
reconnect. Record device and browser versions and failures. Emulation does not
replace real-device verification.

## Verification status and remaining device checks

Chromium phone emulation covers the local Web export and a forced socket
disconnect followed by manual rejoin. It does not reproduce mobile OS
suspension. Android Chrome and iPhone Safari hardware were unavailable for
this implementation, so their startup, audio, keyboard and background
behavior remain unverified. To reproduce, follow the LAN setup above, join a
Game on each device, switch to another app for at least a minute, return,
and attempt to rejoin if disconnected. Record the device model, OS and
browser versions, console errors and the step where it fails.

## Review and deployment

After reviewing the PR, export the Web build and follow
[the hosting guide](hosted-web.md#publish-a-release) to publish a unique
release to an approved staging environment. Verify HTTPS/WSS and the device
checks above before approving a production release. The hosting guide also
documents activation of a previous release for rollback. No production
deployment is part of the local smoke check.
