// Local TLS termination fixture for the WebSocket gameplay smoke test.
const fs = require("node:fs");
const net = require("node:net");
const tls = require("node:tls");

const [key, cert, listenPort, upstreamPort] = process.argv.slice(2);
const server = tls.createServer({
  key: fs.readFileSync(key),
  cert: fs.readFileSync(cert),
}, socket => {
  const upstream = net.connect(Number(upstreamPort), "127.0.0.1");
  socket.on("error", () => upstream.destroy());
  upstream.on("error", () => socket.destroy());
  socket.pipe(upstream).pipe(socket);
});
server.listen(Number(listenPort), "127.0.0.1", () => console.log("TLS_PROXY_READY"));
