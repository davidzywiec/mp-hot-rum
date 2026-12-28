extends RefCounted
class_name NetworkTransport

const DEFAULT_PORT: int = 7000
const TRANSPORT_ENVIRONMENT_VARIABLE: String = "HOTRUM_TRANSPORT"
const PORT_ENVIRONMENT_VARIABLE: String = "HOTRUM_PORT"
const TLS_CA_ENVIRONMENT_VARIABLE: String = "HOTRUM_TLS_CA_FILE"

static func create_client_peer(address: String) -> MultiplayerPeer:
	var endpoint: String = address.strip_edges()
	if endpoint.begins_with("ws://") or endpoint.begins_with("wss://"):
		var websocket_peer: WebSocketMultiplayerPeer = WebSocketMultiplayerPeer.new()
		var tls_options: TLSOptions = null
		var ca_file: String = "" if OS.has_feature("web") else OS.get_environment(TLS_CA_ENVIRONMENT_VARIABLE)
		if endpoint.begins_with("wss://") and not ca_file.is_empty():
			var certificate: X509Certificate = X509Certificate.new()
			if certificate.load(ca_file) != OK:
				return null
			tls_options = TLSOptions.client(certificate)
		var error: Error = websocket_peer.create_client(endpoint, tls_options)
		if error != OK:
			return null
		return websocket_peer

	var enet_peer: ENetMultiplayerPeer = ENetMultiplayerPeer.new()
	var enet_error: Error = enet_peer.create_client(endpoint, DEFAULT_PORT)
	if enet_error != OK:
		return null
	return enet_peer

static func create_server_peer(max_pending_connections: int) -> MultiplayerPeer:
	var transport: String = OS.get_environment(TRANSPORT_ENVIRONMENT_VARIABLE).strip_edges().to_lower()
	var port: int = get_configured_port()
	if transport.is_empty() or transport == "enet":
		var enet_peer: ENetMultiplayerPeer = ENetMultiplayerPeer.new()
		if enet_peer.create_server(port, max_pending_connections) != OK:
			return null
		return enet_peer
	if transport == "websocket":
		var websocket_peer: WebSocketMultiplayerPeer = WebSocketMultiplayerPeer.new()
		if websocket_peer.create_server(port, OS.get_environment("HOTRUM_BIND_ADDRESS") if OS.has_environment("HOTRUM_BIND_ADDRESS") else "*") != OK:
			return null
		return websocket_peer
	return null

static func get_configured_port() -> int:
	var raw_port: String = OS.get_environment(PORT_ENVIRONMENT_VARIABLE).strip_edges()
	if raw_port.is_empty():
		return DEFAULT_PORT
	if not raw_port.is_valid_int():
		return -1
	var port: int = int(raw_port)
	return port if port >= 1 and port <= 65535 else -1
