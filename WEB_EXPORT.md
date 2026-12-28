# Web Export

The Web export runs the Godot client in a browser. It needs a browser with WebAssembly and WebGL 2 support. The export uses Godot's single-threaded Web build so it does not require cross-origin isolation headers.

## Build

Install the Web export template that matches the project's Godot version, then run:

```bash
mkdir -p "Web Export"
godot4 --headless --path . --export-release "Web (Browser)" "Web Export/index.html"
```

Generated files are written to `Web Export/` and are ignored by Git.

## Preview locally

Serve the export over HTTP rather than opening `index.html` as a local file:

```bash
python3 -m http.server 8000 --directory "Web Export"
```

Open `http://localhost:8000/` in a supported browser. Godot can use localhost as a secure context for WebAssembly and browser APIs.

To provide a game server endpoint at launch, add a URL-encoded `server_url` query parameter. For example:

```text
http://localhost:8000/?server_url=ws%3A%2F%2Flocalhost%3A7001
```

The HTML shell forwards this value as the Godot user argument `--server-url=<url>`. `WebBuildConfig.hosted_server_url` exposes it to GDScript. The endpoint is not embedded in the exported files, so the web host can supply its stable WSS URL without rebuilding the game. Without a query parameter, the existing server address field remains available.

The game server WebSocket transport is being implemented separately; this export setting only provides the endpoint value.

## Check the Web endpoint configuration

The Godot test verifies argument parsing and the Web configuration autoload:

```bash
godot4 --headless --path . --script scripts/test/web_build_config_test.gd -- --server-url=wss://game.example.test:7001
```
