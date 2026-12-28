# NetworkManager.gd
# Facade to abstract away network setup from the rest of the game

extends Node
class_name NetworkManager

# Holds the current network role handler (e.g., server, client, host)
var handler: Node = null
var reconnect_token: String = ""
var local_player_seat_id: int = -1
var local_player_name: String = ""
var last_server_address: String = ""
var current_room_code: String = ""

func _ready() -> void:
	if Engine.is_editor_hint():
		return
	var args: PackedStringArray = OS.get_cmdline_args()
	if args.has("--server"):
		call_deferred("_boot_dedicated_server")
	elif args.has("--client"):
		# Explicit client flag: keep normal startup path
		return

func _boot_dedicated_server() -> void:
	var server_scene: String = "res://scenes/server/DedicatedServer.tscn"
	var tree: SceneTree = get_tree()
	if tree.current_scene != null and tree.current_scene.scene_file_path == server_scene:
		return
	tree.change_scene_to_file(server_scene)

# Called by UI or SignalManager to start the server
func start_server():
	# Create a new instance of the ServerHandler (Strategy)
	handler = ServerHandler.new()
	
	# Add it to the scene tree so it can function properly
	add_child(handler)

	# Delegate the server startup to the handler
	handler.start()

func join_server(address: String):
	last_server_address = address
	Game_State_Manager.latest_claim_window_seconds = TurnFlow.DEFAULT_CLAIM_WINDOW_SECONDS
	if handler is ClientHandler:
		handler.queue_free()
	handler = ClientHandler.new()
	add_child(handler)
	handler.start(address)
	
@rpc("any_peer")
func register_player(player_name: String, peer_id: int, player_reconnect_token: String = ""):
	if handler is ServerHandler:
		var sender_peer_id: int = multiplayer.get_remote_sender_id()
		if sender_peer_id != peer_id:
			return
		var result: Dictionary = handler.register_player(player_name, sender_peer_id, player_reconnect_token)
		Game_State_Manager.send_lobby_admission_result(
			sender_peer_id,
			bool(result.get("ok", false)),
			str(result.get("reason", "")),
			int(result.get("seat_peer_id", -1)),
			str(result.get("reconnect_token", "")),
			bool(result.get("reconnected", false))
		)
		if bool(result.get("ok", false)):
			if bool(result.get("reconnected", false)):
				handler.send_reconnected_game_state(int(result.get("seat_peer_id", -1)))
			else:
				Game_State_Manager.send_claim_window_duration(handler.claim_window_seconds, sender_peer_id)
		else:
			var rejected_peer_id: int = sender_peer_id
			var timer: SceneTreeTimer = get_tree().create_timer(0.4)
			timer.timeout.connect(func() -> void:
				if multiplayer.multiplayer_peer != null and multiplayer.get_peers().has(rejected_peer_id):
					multiplayer.multiplayer_peer.disconnect_peer(rejected_peer_id)
			)

func get_local_player_seat_id() -> int:
	if local_player_seat_id > 0:
		return local_player_seat_id
	return multiplayer.get_unique_id()

func set_local_player_session(seat_peer_id: int, token: String) -> void:
	local_player_seat_id = seat_peer_id
	reconnect_token = token

func _server_sender_seat_id() -> int:
	if not (handler is ServerHandler):
		return -1
	return handler.seat_peer_id_for_connection(multiplayer.get_remote_sender_id())

@rpc("any_peer")
func register_ready_flag(peer_id: int, ready_flag: bool):
	if handler is ServerHandler:
		var sender_peer_id: int = multiplayer.get_remote_sender_id()
		if sender_peer_id == peer_id:
			handler.register_ready_flag(handler.seat_peer_id_for_connection(sender_peer_id), ready_flag)

@rpc("any_peer")
func register_add_ai_player(difficulty: String) -> void:
	if handler is ServerHandler:
		var sender_peer_id: int = _server_sender_seat_id()
		if sender_peer_id < 0:
			return
		var result: Dictionary = handler.register_add_ai_player(sender_peer_id, difficulty)
		if not bool(result.get("ok", false)):
			Game_State_Manager.send_lobby_error(sender_peer_id, str(result.get("reason", "Cannot add AI Player")))

@rpc("any_peer")
func register_remove_ai_player(ai_peer_id: int) -> void:
	if handler is ServerHandler:
		var sender_peer_id: int = _server_sender_seat_id()
		if sender_peer_id < 0:
			return
		var result: Dictionary = handler.register_remove_ai_player(sender_peer_id, ai_peer_id)
		if not bool(result.get("ok", false)):
			Game_State_Manager.send_lobby_error(sender_peer_id, str(result.get("reason", "Cannot remove AI Player")))

@rpc("any_peer")
func register_ai_difficulty(ai_peer_id: int, difficulty: String) -> void:
	if handler is ServerHandler:
		var sender_peer_id: int = _server_sender_seat_id()
		if sender_peer_id < 0:
			return
		var result: Dictionary = handler.register_ai_difficulty(sender_peer_id, ai_peer_id, difficulty)
		if not bool(result.get("ok", false)):
			Game_State_Manager.send_lobby_error(sender_peer_id, str(result.get("reason", "Cannot change AI difficulty")))

@rpc("any_peer", "reliable")
func register_claim_window_duration(seconds: Variant) -> void:
	if handler is ServerHandler:
		var sender_peer_id: int = _server_sender_seat_id()
		if sender_peer_id < 0:
			return
		var result: Dictionary = handler.register_claim_window_duration(sender_peer_id, seconds)
		if not bool(result.get("ok", false)):
			var connection_peer_id: int = multiplayer.get_remote_sender_id()
			Game_State_Manager.send_lobby_error(connection_peer_id, str(result.get("reason", "Cannot change the Claim Window timer")))
			Game_State_Manager.send_claim_window_duration(handler.claim_window_seconds, connection_peer_id)

@rpc("any_peer", "reliable")
func register_countdown(peer_id: int, flag: bool, countdown_time: int = 10):
	if handler is ServerHandler:
		var sender_peer_id: int = multiplayer.get_remote_sender_id()
		if sender_peer_id != peer_id:
			return
		var result: Dictionary = handler.register_countdown(handler.seat_peer_id_for_connection(sender_peer_id), flag, countdown_time)
		if not bool(result.get("ok", false)):
			Game_State_Manager.send_lobby_error(sender_peer_id, str(result.get("reason", "Cannot start Game")))

@rpc("any_peer")
func register_hand_reorder(cards_data: Array) -> void:
	if handler is ServerHandler:
		var sender_peer_id: int = _server_sender_seat_id()
		if sender_peer_id >= 0:
			handler.register_hand_reorder(sender_peer_id, cards_data)

@rpc("any_peer")
func register_next_round() -> void:
	if handler is ServerHandler:
		var sender_peer_id: int = _server_sender_seat_id()
		if sender_peer_id >= 0:
			handler.register_next_round(sender_peer_id)

@rpc("any_peer")
func register_draw_from_deck() -> void:
	if handler is ServerHandler:
		var sender_peer_id: int = _server_sender_seat_id()
		if sender_peer_id >= 0:
			handler.register_draw_from_deck(sender_peer_id)

@rpc("any_peer")
func register_take_from_pile() -> void:
	if handler is ServerHandler:
		var sender_peer_id: int = _server_sender_seat_id()
		if sender_peer_id >= 0:
			handler.register_take_from_pile(sender_peer_id)

@rpc("any_peer", "reliable")
func register_pass_pile(claim_window_id: int) -> void:
	if handler is ServerHandler:
		var sender_peer_id: int = _server_sender_seat_id()
		if sender_peer_id >= 0 and claim_window_id > 0:
			handler.register_pass_pile(sender_peer_id, claim_window_id)

@rpc("any_peer")
func register_discard_card(card_data: Dictionary) -> void:
	if handler is ServerHandler:
		var sender_peer_id: int = _server_sender_seat_id()
		if sender_peer_id >= 0:
			handler.register_discard_card(sender_peer_id, card_data)

@rpc("any_peer")
func register_put_down(cards_data: Array) -> void:
	if handler is ServerHandler:
		var sender_peer_id: int = _server_sender_seat_id()
		if sender_peer_id >= 0:
			handler.register_put_down(sender_peer_id, cards_data)

@rpc("any_peer", "reliable")
func confirm_put_down(round_number: int, groups: Array) -> void:
	if handler is ServerHandler:
		var sender_peer_id: int = _server_sender_seat_id()
		if sender_peer_id >= 0:
			handler.confirm_put_down(sender_peer_id, round_number, groups)

@rpc("any_peer")
func register_add_to_meld(meld_id: int, card_data: Dictionary) -> void:
	if handler is ServerHandler:
		var sender_peer_id: int = _server_sender_seat_id()
		if sender_peer_id >= 0:
			handler.register_add_to_meld(sender_peer_id, meld_id, card_data)

@rpc("any_peer", "reliable")
func register_claim_pile(claim_window_id: int) -> void:
	if handler is ServerHandler:
		var sender_peer_id: int = _server_sender_seat_id()
		if sender_peer_id >= 0 and claim_window_id > 0:
			handler.register_claim_pile(sender_peer_id, claim_window_id)

@rpc("any_peer")
func register_play_again(wants_play_again: bool = true) -> void:
	if handler is ServerHandler:
		var sender_peer_id: int = _server_sender_seat_id()
		if sender_peer_id >= 0:
			handler.register_play_again_vote(sender_peer_id, wants_play_again)

@rpc("any_peer")
func register_debug_end_game() -> void:
	if handler is ServerHandler:
		var sender_peer_id: int = _server_sender_seat_id()
		if sender_peer_id >= 0:
			handler.register_debug_end_game(sender_peer_id)

func is_server() -> bool:
	return handler is ServerHandler
