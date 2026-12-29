# GameStateManager.gd
extends Node
class_name GameStateManager

signal player_state_updated(players_data: Array)
signal countdown_toggle(flag: bool)
# precise end timestamp in unix seconds for synced countdowns
signal countdown_sync(end_unix: int)
signal game_state_updated(state: Dictionary)
signal private_hand_updated(cards: Array)
signal private_put_down_buffer_updated(cards: Array)
signal pile_claimed_notification(claimant_peer_id: int, card_data: Dictionary, extra_card_drawn: bool)
signal put_down_error(message: String)
signal lobby_admission_result(accepted: bool, reason: String, seat_peer_id: int, reconnect_token: String, reconnected: bool)
signal lobby_error(message: String)
signal claim_window_duration_updated(seconds: int)

const SNAPSHOT_LOG_SETTING_PATH: String = "debug/snapshot_logs"
const MAIN_MENU_SCENE_PATH: String = "res://scenes/menu/main_menu.tscn"

var current_player : Player
var latest_player_state: Array = []
var latest_host_peer_id: int = -1
var latest_claim_window_seconds: int = TurnFlow.DEFAULT_CLAIM_WINDOW_SECONDS

func _is_server_authority() -> bool:
	return multiplayer.is_server() or OS.has_feature("server")

func _log_server(msg: String) -> void:
	if not _is_server_authority():
		return
	print(msg)

func _ready():
	_log_server("GameStateManager is alive!")
	if not SignalManager.server_disconnected.is_connected(_on_server_disconnected):
		SignalManager.server_disconnected.connect(_on_server_disconnected)

func _on_server_disconnected() -> void:
	var scene: Node = get_tree().current_scene
	if scene == null or scene.scene_file_path not in [
		"res://scenes/game/MainGame.tscn", "res://scenes/lobby/lobby_ui.tscn"
	]:
		return
	if not Network_Manager.reconnect_token.is_empty():
		get_tree().call_deferred("change_scene_to_file", MAIN_MENU_SCENE_PATH)

# ------------------------------
# EXISTING (trimmed for brevity)
# ------------------------------
@rpc
func receive_player_state(players_data: Array) -> void:
	latest_player_state = players_data
	emit_signal("player_state_updated", players_data)

func send_player_state(players_data: Array) -> void:
	rpc("receive_player_state", players_data)
	emit_signal("player_state_updated", players_data)

@rpc("authority")
func receive_lobby_admission_result(accepted: bool, reason: String, seat_peer_id: int = -1, reconnect_token: String = "", reconnected: bool = false) -> void:
	if accepted:
		Network_Manager.set_local_player_session(seat_peer_id, reconnect_token)
	lobby_admission_result.emit(accepted, reason, seat_peer_id, reconnect_token, reconnected)

func send_lobby_admission_result(peer_id: int, accepted: bool, reason: String, seat_peer_id: int = -1, reconnect_token: String = "", reconnected: bool = false) -> void:
	rpc_id(peer_id, "receive_lobby_admission_result", accepted, reason, seat_peer_id, reconnect_token, reconnected)

@rpc("authority")
func receive_reconnect_token(seat_peer_id: int, reconnect_token: String) -> void:
	Network_Manager.set_local_player_session(seat_peer_id, reconnect_token)

func send_reconnect_token(connection_peer_id: int, seat_peer_id: int, reconnect_token: String) -> void:
	rpc_id(connection_peer_id, "receive_reconnect_token", seat_peer_id, reconnect_token)

@rpc("authority")
func receive_lobby_error(message: String) -> void:
	lobby_error.emit(message)

func send_lobby_error(peer_id: int, message: String) -> void:
	rpc_id(peer_id, "receive_lobby_error", message)

@rpc("authority", "reliable")
func receive_claim_window_duration(seconds: int) -> void:
	latest_claim_window_seconds = seconds
	claim_window_duration_updated.emit(seconds)

func send_claim_window_duration(seconds: int, peer_id: int = MultiplayerPeer.TARGET_PEER_BROADCAST) -> void:
	rpc_id(peer_id, "receive_claim_window_duration", seconds)

# EXISTING: legacy boolean toggle (kept)
@rpc
func receive_toggle_countdown(start_timer: bool) -> void:
	_log_server("Received: Game starting (bool)")
	emit_signal("countdown_toggle", start_timer)
	SignalManager.toggle_game_countdown.emit(start_timer)

func send_toggle_countdown(start_timer: bool) -> void:
	rpc("receive_toggle_countdown", start_timer)
	emit_signal("countdown_toggle", start_timer)
	SignalManager.toggle_game_countdown.emit(start_timer)

# ------------------------------
# NEW: synced countdown support
# ------------------------------
@rpc
func receive_countdown(end_unix: int) -> void:
	# Fired on all peers, including server
	_log_server("Received synced countdown end: %s" % str(end_unix))
	emit_signal("countdown_sync", end_unix)
	# Also drive the existing boolean signal so legacy UI keeps working
	emit_signal("countdown_toggle", true)
	SignalManager.toggle_game_countdown.emit(true)

func send_countdown(end_unix: int) -> void:
	rpc("receive_countdown", end_unix)
	emit_signal("countdown_sync", end_unix)
	emit_signal("countdown_toggle", true)
	SignalManager.toggle_game_countdown.emit(true)

# ------------------------------
# NEW: scene change broadcast
# ------------------------------
@rpc
func receive_change_scene(path: String) -> void:
	_log_server("Change scene requested: %s" % path)
	_apply_scene_change_locally(path)
	SignalManager.change_scene.emit(path)

func send_change_scene(path: String) -> void:
	rpc("receive_change_scene", path)
	_apply_scene_change_locally(path)
	SignalManager.change_scene.emit(path)

func _apply_scene_change_locally(path: String) -> void:
	if path.strip_edges().is_empty():
		return
	if _is_headless_smoke_process():
		return
	if _is_dedicated_server_process():
		return
	if path == MAIN_MENU_SCENE_PATH:
		_disconnect_local_network_session()
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	if tree.current_scene != null and tree.current_scene.scene_file_path == path:
		return
	tree.change_scene_to_file(path)

func _is_dedicated_server_process() -> bool:
	if OS.has_feature("server"):
		return true
	var args: PackedStringArray = OS.get_cmdline_args()
	return args.has("--server")

func _is_headless_smoke_process() -> bool:
	var args: PackedStringArray = OS.get_cmdline_args()
	if args.has("--headless-smoke"):
		return true
	return OS.get_cmdline_user_args().has("--headless-smoke")

func _disconnect_local_network_session() -> void:
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	var network_manager_node: Node = get_node_or_null("/root/Network_Manager")
	if network_manager_node == null:
		return
	var handler_variant: Variant = network_manager_node.get("handler")
	if handler_variant is Node:
		var handler_node: Node = handler_variant as Node
		if is_instance_valid(handler_node):
			handler_node.queue_free()
	network_manager_node.set("handler", null)

# --- Host assignment sync ---
@rpc
func receive_host(new_host_peer_id: int) -> void:
	latest_host_peer_id = new_host_peer_id
	_log_server("New host is: %s" % str(new_host_peer_id))
	SignalManager.ready_to_start.emit(false) # default off; UI will recompute
	# Let UI know so it can enable/disable Start for the right player
	SignalManager.emit_signal("host_changed", new_host_peer_id)

func send_host(new_host_peer_id: int) -> void:
	latest_host_peer_id = new_host_peer_id
	rpc("receive_host", new_host_peer_id)
	SignalManager.emit_signal("host_changed", new_host_peer_id)

## --- Round Update Sync ---
@rpc
func receive_round_update(round: int, current_player_name: String) -> void:
	_log_server("Received round update: Round %d, Current Player: %s" % [round, current_player_name])
	SignalManager.round_updated.emit(round, current_player_name)

func send_round_update(round: int, current_player_name: String) -> void:
	rpc("receive_round_update", round, current_player_name)
	SignalManager.round_updated.emit(round, current_player_name)

# ------------------------------
# NEW: game state snapshot sync
# ------------------------------
@rpc("authority", "reliable")
func receive_game_state(state: Dictionary) -> void:
	emit_signal("game_state_updated", state)

func send_game_state(state: Dictionary) -> void:
	if _is_server_authority() and ProjectSettings.get_setting(SNAPSHOT_LOG_SETTING_PATH, false):
		print("Sending game state snapshot:", state)
	rpc("receive_game_state", state)
	emit_signal("game_state_updated", state)

@rpc("authority", "reliable")
func receive_private_hand(cards_or_peer, maybe_cards = null) -> void:
	var cards: Array = []
	if maybe_cards != null:
		# Compatibility path if sender provides (peer_id, cards).
		cards = maybe_cards
	else:
		cards = cards_or_peer
	print("receive_private_hand called. cards=%d args_shape=%s" % [
		cards.size(),
		_args_shape_for_private_hand(maybe_cards)
	])
	GameManager.apply_private_hand(cards)
	emit_signal("private_hand_updated", cards)

func _args_shape_for_private_hand(maybe_cards: Variant) -> String:
	if maybe_cards != null:
		return "two-arg"
	return "one-arg"

@rpc("authority", "reliable")
func receive_private_put_down_buffer(cards_data: Array) -> void:
	GameManager.apply_private_put_down_buffer(cards_data)
	emit_signal("private_put_down_buffer_updated", cards_data)

func send_private_put_down_buffer(peer_id: int, cards_data: Array) -> void:
	rpc_id(peer_id, "receive_private_put_down_buffer", cards_data)
	if multiplayer.get_unique_id() == peer_id:
		GameManager.apply_private_put_down_buffer(cards_data)
		emit_signal("private_put_down_buffer_updated", cards_data)

@rpc("authority", "reliable")
func receive_pile_claimed_notification(claimant_peer_id: int, card_data: Dictionary, extra_card_drawn: bool) -> void:
	emit_signal("pile_claimed_notification", claimant_peer_id, card_data, extra_card_drawn)

func send_pile_claimed_notification(claimant_peer_id: int, card_data: Dictionary, extra_card_drawn: bool) -> void:
	rpc("receive_pile_claimed_notification", claimant_peer_id, card_data, extra_card_drawn)
	emit_signal("pile_claimed_notification", claimant_peer_id, card_data, extra_card_drawn)

@rpc("authority", "reliable")
func receive_put_down_error(message: String) -> void:
	emit_signal("put_down_error", message)

func send_put_down_error(peer_id: int, message: String) -> void:
	if multiplayer.get_unique_id() == peer_id:
		receive_put_down_error(message)
	else:
		rpc_id(peer_id, "receive_put_down_error", message)
