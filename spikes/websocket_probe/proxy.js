#!/usr/bin/env node

// Small, dependency-free HTTPS static server and WebSocket reverse proxy for the local probe.
const fs = require("node:fs");
const http = require("node:http");
const https = require("node:https");
const path = require("node:path");

const options = Object.fromEntries(process.argv.slice(2).reduce((args, value, index, all) => {
	if (value.startsWith("--")) args.push([value.slice(2), all[index + 1]]);
	return args;
}, []));

const staticRoot = path.resolve(options["static-root"] ?? "public");
const key = fs.readFileSync(options["tls-key"]);
const cert = fs.readFileSync(options["tls-cert"]);
const listenPort = Number(options["listen-port"] ?? 8443);
const upstreamPort = Number(options["upstream-port"] ?? 9000);

const mimeTypes = {
	".html": "text/html; charset=utf-8",
	".js": "text/javascript; charset=utf-8",
	".json": "application/json; charset=utf-8",
	".pck": "application/octet-stream",
	".svg": "image/svg+xml",
	".wasm": "application/wasm",
};

const server = https.createServer({ key, cert }, (request, response) => {
	if (request.url === "/healthz") {
		response.writeHead(200, { "Content-Type": "text/plain" });
		response.end("ok\n");
		return;
	}
	if (request.url?.startsWith("/__probe_result")) {
		const status = new URL(request.url, "https://localhost").searchParams.get("status") ?? "unknown";
		console.log(`BROWSER_RESULT:${status}`);
		response.writeHead(204);
		response.end();
		return;
	}

	const pathname = decodeURIComponent(new URL(request.url ?? "/", "https://localhost").pathname);
	const relativePath = pathname === "/" ? "index.html" : pathname.slice(1);
	const filePath = path.resolve(staticRoot, relativePath);
	if (filePath !== staticRoot && !filePath.startsWith(`${staticRoot}${path.sep}`)) {
		response.writeHead(403);
		response.end("Forbidden");
		return;
	}

	fs.stat(filePath, (statError, stats) => {
		const actualPath = !statError && stats.isDirectory() ? path.join(filePath, "index.html") : filePath;
		fs.readFile(actualPath, (error, body) => {
			if (error) {
				response.writeHead(404);
				response.end("Not found");
				return;
			}
			response.writeHead(200, {
				"Cache-Control": actualPath.endsWith("index.html") ? "no-cache" : "public, max-age=60",
				"Content-Length": body.length,
				"Content-Type": mimeTypes[path.extname(actualPath)] ?? "application/octet-stream",
			});
			response.end(body);
		});
	});
});

server.on("upgrade", (request, clientSocket, clientHead) => {
	if (request.url?.split("?", 1)[0] !== "/game") {
		clientSocket.end("HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n");
		return;
	}

	const upstreamRequest = http.request({
		hostname: "127.0.0.1",
		port: upstreamPort,
		method: request.method,
		path: request.url,
		headers: { ...request.headers, host: `127.0.0.1:${upstreamPort}` },
	});
	upstreamRequest.on("upgrade", (upstreamResponse, upstreamSocket, upstreamHead) => {
		const lines = [`HTTP/1.1 ${upstreamResponse.statusCode} ${upstreamResponse.statusMessage}`];
		for (const [name, value] of Object.entries(upstreamResponse.headers)) {
			if (Array.isArray(value)) {
				for (const item of value) lines.push(`${name}: ${item}`);
			} else if (value !== undefined) {
				lines.push(`${name}: ${value}`);
			}
		}
		clientSocket.write(`${lines.join("\r\n")}\r\n\r\n`);
		if (upstreamHead.length) clientSocket.write(upstreamHead);
		if (clientHead.length) upstreamSocket.write(clientHead);
		clientSocket.pipe(upstreamSocket);
		upstreamSocket.pipe(clientSocket);
		upstreamSocket.on("error", () => clientSocket.destroy());
		clientSocket.on("error", () => upstreamSocket.destroy());
	});
	upstreamRequest.on("response", response => {
		clientSocket.end(`HTTP/1.1 ${response.statusCode} ${response.statusMessage}\r\nConnection: close\r\n\r\n`);
	});
	upstreamRequest.on("error", error => {
		console.error(`UPSTREAM_ERROR:${error.message}`);
		clientSocket.end("HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n\r\n");
	});
	upstreamRequest.end();
});

server.listen(listenPort, "127.0.0.1", () => {
	console.log(`HTTPS_PROXY_LISTENING:https://localhost:${listenPort}`);
});
