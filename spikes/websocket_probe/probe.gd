extends Node

const SERVER_ROLE_ARGUMENT: String = "--role=server"
const RECONNECT_DELAY_SECONDS: float = 0.5

var _is_server: bool = false
var _connection_count: int = 0
var _client_attempt: int = 0
var _intentional_disconnect: bool = false

func _ready() -> void:
	_is_server = SERVER_ROLE_ARGUMENT in OS.get_cmdline_user_args()
	if _is_server:
		_start_server()
	else:
		multiplayer.connected_to_server.connect(_on_connected_to_server)
		multiplayer.connection_failed.connect(_on_connection_failed)
		multiplayer.server_disconnected.connect(_on_server_disconnected)
		_connect_client()


func _start_server() -> void:
	var port: int = int(ProjectSettings.get_setting("probe/server_port", 9000))
	var peer := WebSocketMultiplayerPeer.new()
	var error: int = peer.create_server(port, "127.0.0.1")
	if error != OK:
		_fail("server could not listen on port %d (error %d)" % [port, error])
		return
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.multiplayer_peer = peer
	print("WEBSOCKET_SERVER_LISTENING:127.0.0.1:%d" % port)


func _connect_client() -> void:
	_client_attempt += 1
	var server_url: String = str(ProjectSettings.get_setting("probe/server_url", ""))
	if server_url.is_empty():
		_fail("probe/server_url is empty")
		return
	var peer := WebSocketMultiplayerPeer.new()
	var error: int = peer.create_client(server_url)
	if error != OK:
		_fail("client could not connect to %s (error %d)" % [server_url, error])
		return
	multiplayer.multiplayer_peer = peer
	print("CLIENT_CONNECTING:attempt=%d url=%s" % [_client_attempt, server_url])


func _on_connected_to_server() -> void:
	print("CLIENT_CONNECTED:attempt=%d peer_id=%d" % [_client_attempt, multiplayer.get_unique_id()])


func _on_connection_failed() -> void:
	if not _intentional_disconnect:
		_fail("client connection failed")


func _on_server_disconnected() -> void:
	print("CLIENT_SERVER_DISCONNECTED:intentional=%s" % str(_intentional_disconnect))
	if not _intentional_disconnect:
		_fail("server disconnected unexpectedly")


func _on_peer_connected(peer_id: int) -> void:
	_connection_count += 1
	print("SERVER_PEER_CONNECTED:%d:%d" % [_connection_count, peer_id])
	rpc_id(peer_id, "server_challenge", _connection_count)


func _on_peer_disconnected(peer_id: int) -> void:
	print("SERVER_PEER_DISCONNECTED:%d" % peer_id)


@rpc("authority", "call_remote", "reliable")
func server_challenge(attempt: int) -> void:
	if attempt != _client_attempt:
		_fail("received challenge for unexpected attempt %d" % attempt)
		return
	print("CLIENT_RECEIVED_SERVER_RPC:attempt=%d" % attempt)
	rpc_id(1, "client_report", attempt, "browser client message")


@rpc("any_peer", "call_remote", "reliable")
func client_report(attempt: int, message: String) -> void:
	var sender_id: int = multiplayer.get_remote_sender_id()
	if message != "browser client message" or attempt != _connection_count:
		_fail("server received invalid client RPC")
		return
	print("SERVER_RECEIVED_CLIENT_RPC:attempt=%d peer_id=%d" % [attempt, sender_id])
	rpc_id(sender_id, "server_report", attempt, "server received client message")


@rpc("authority", "call_remote", "reliable")
func server_report(attempt: int, message: String) -> void:
	if attempt != _client_attempt or message != "server received client message":
		_fail("client received invalid server RPC")
		return
	print("CLIENT_RECEIVED_SERVER_REPLY:attempt=%d" % attempt)
	if attempt == 1:
		await _disconnect_and_reconnect()
		return
	if attempt == 2:
		_set_browser_status("PASS")
		print("WEBSOCKET_BROWSER_PROBE_PASS")
		return
	_fail("received unexpected server reply for attempt %d" % attempt)


func _disconnect_and_reconnect() -> void:
	_intentional_disconnect = true
	_set_browser_status("RECONNECTING")
	var old_peer: MultiplayerPeer = multiplayer.multiplayer_peer
	multiplayer.multiplayer_peer = null
	old_peer.close()
	await get_tree().create_timer(RECONNECT_DELAY_SECONDS).timeout
	_intentional_disconnect = false
	_connect_client()


func _set_browser_status(status: String) -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("document.title = 'PROBE:%s';" % status)
		if status == "PASS":
			JavaScriptBridge.eval("fetch('/__probe_result?status=PASS').catch(() => {});")


func _fail(message: String) -> void:
	push_error(message)
	_set_browser_status("FAIL %s" % message)
