extends Node

var endpoint: String = ""
var display_name: String = "WebSocketHost"
var forbidden_name: String = ""
var invalid_name: bool = false
var connected: bool = false
var connection_failed: bool = false
var admission: Dictionary = {}
var state: Dictionary = {}
var hand: Array = []
var roster: Array = []
var passed_offer: int = -1

func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--endpoint="):
			endpoint = arg.trim_prefix("--endpoint=")
		elif arg.begins_with("--player-name="):
			display_name = arg.trim_prefix("--player-name=")
		elif arg.begins_with("--forbidden-name="):
			forbidden_name = arg.trim_prefix("--forbidden-name=")
		elif arg == "--invalid-name":
			invalid_name = true
	SignalManager.server_connected.connect(func() -> void: connected = true)
	SignalManager.failed_connection.connect(func() -> void: connection_failed = true)
	Game_State_Manager.lobby_admission_result.connect(_on_admission)
	Game_State_Manager.game_state_updated.connect(func(value: Dictionary) -> void: state = value)
	Game_State_Manager.private_hand_updated.connect(func(value: Array) -> void: hand = value)
	Game_State_Manager.player_state_updated.connect(func(value: Array) -> void: roster = value)
	call_deferred("_run")

func _on_admission(accepted: bool, reason: String, seat: int, token: String, reconnected: bool) -> void:
	admission = {"accepted": accepted, "reason": reason, "seat": seat, "token": token, "reconnected": reconnected}

func _wait_for(predicate: Callable, seconds: float = 30.0) -> bool:
	var deadline: int = Time.get_ticks_msec() + int(seconds * 1000)
	while Time.get_ticks_msec() < deadline:
		if bool(predicate.call()):
			return true
		await get_tree().create_timer(0.05).timeout
	return false

func _fail(message: String) -> void:
	printerr("[WEBSOCKET_FLOW][FAIL] ", message)
	get_tree().quit(1)

func _connect_and_register(token: String = "") -> bool:
	connected = false
	connection_failed = false
	admission = {}
	Network_Manager.join_server(endpoint)
	if not await _wait_for(func() -> bool: return connected or connection_failed):
		return false
	if connection_failed:
		return false
	var display_name: String = "X".repeat(33) if invalid_name else display_name
	Network_Manager.rpc_id(1, "register_player", display_name, multiplayer.get_unique_id(), token)
	return await _wait_for(func() -> bool: return not admission.is_empty())

func _run() -> void:
	if not await _connect_and_register():
		_fail("Could not connect and receive admission")
		return
	if invalid_name:
		if bool(admission.get("accepted", true)):
			_fail("Oversized name was accepted")
			return
		print("[WEBSOCKET_FLOW][PASS] Oversized name rejected")
		get_tree().quit(0)
		return
	if not bool(admission.get("accepted", false)):
		_fail("Registration rejected: " + str(admission))
		return
	var seat: int = int(admission.seat)
	var token: String = str(admission.token)
	var peer_id: int = multiplayer.get_unique_id()
	Network_Manager.rpc_id(1, "register_ready_flag", peer_id, true)
	Network_Manager.rpc_id(1, "register_add_ai_player", "Easy")
	if not await _wait_for(func() -> bool: return roster.size() == 2):
		_fail("Lobby did not include the AI")
		return
	if not forbidden_name.is_empty():
		for player in roster:
			if str(player.get("name", "")) == forbidden_name:
				_fail("Another room's player appeared in this Lobby")
				return
	Network_Manager.rpc_id(1, "register_countdown", peer_id, true, 1)
	if not await _wait_for(func() -> bool: return not state.is_empty() and not hand.is_empty()):
		_fail("Game state or private Hand missing")
		return
	# Close the actual transport, then allow the server to observe the disconnect.
	multiplayer.multiplayer_peer.close()
	await get_tree().create_timer(1.0).timeout
	state = {}
	hand = []
	if not await _connect_and_register(token):
		_fail("Reconnect failed")
		return
	if not bool(admission.get("accepted", false)) or not bool(admission.get("reconnected", false)) or int(admission.get("seat", -1)) != seat or str(admission.get("token", "")) == token:
		_fail("Reconnect did not restore the same seat with a rotated token")
		return
	if not await _wait_for(func() -> bool: return not state.is_empty() and not hand.is_empty()):
		_fail("Reconnected client did not receive state and private Hand")
		return
	var deadline: int = Time.get_ticks_msec() + 60000
	var pickup_sent: bool = false
	while Time.get_ticks_msec() < deadline:
		var current: int = int(state.get("current_player_peer_id", -1))
		var offer: int = int(state.get("claim_offer_peer_id", -1))
		var offer_id: int = int(state.get("claim_window_id", -1))
		if bool(state.get("claim_window_active", false)) and offer == seat and passed_offer != offer_id:
			passed_offer = offer_id
			Network_Manager.rpc_id(1, "register_pass_pile", offer_id)
		if current == seat and not bool(state.get("turn_pickup_completed", false)) and not pickup_sent and not bool(state.get("claim_window_active", false)):
			pickup_sent = true
			Network_Manager.rpc_id(1, "register_take_from_pile")
		if pickup_sent and bool(state.get("turn_pickup_completed", false)) and not hand.is_empty():
			Network_Manager.rpc_id(1, "register_discard_card", hand[0])
			if await _wait_for(func() -> bool: return int(state.get("current_player_peer_id", seat)) != seat, 20):
				print("[WEBSOCKET_FLOW][PASS] Registration, readiness, gameplay and reconnect")
				get_tree().quit(0)
				return
			_fail("Discard did not advance the turn")
			return
		await get_tree().create_timer(0.05).timeout
	_fail("Timed out waiting for a playable turn")
