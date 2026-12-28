# ServerHandler.gd
# Implements server-specific networking behavior

extends Node
class_name ServerHandler

const MAX_CONNECTIONS: int = 6
const MAX_PENDING_NETWORK_PEERS: int = 16
const MAX_DISPLAY_NAME_CHARACTERS: int = 32
const MAX_DISPLAY_NAME_UTF8_BYTES: int = 128
const NETWORK_LOG_SETTING_PATH: String = "debug/network_logs"
const SNAPSHOT_LOG_SETTING_PATH: String = "debug/snapshot_logs"
const DEBUG_UI_SETTING_PATH: String = "debug/ui_debug"
const TURN_DEBUG: bool = true
const MIN_CLAIM_WINDOW_SECONDS: int = 1
const MAX_CLAIM_WINDOW_SECONDS: int = 120
const PLAY_AGAIN_RESTART_DELAY_SECONDS: float = 0.35
const RETURN_TO_MENU_SCENE_PATH: String = "res://scenes/menu/main_menu.tscn"
const TURN_FLOW_SCRIPT: GDScript = preload("res://scripts/game/classes/TurnFlow.gd")
const AI_PLAYER_DECISION_SCRIPT: GDScript = preload("res://scripts/ai/AIPlayerDecision.gd")

# Timestamped logging for server output.
func _ts() -> String:
	return Time.get_datetime_string_from_system()

func _log(msg: String) -> void:
	if not ProjectSettings.get_setting(NETWORK_LOG_SETTING_PATH, true):
		return
	print("[%s] %s" % [_ts(), msg])

func _log_err(msg: String) -> void:
	if not ProjectSettings.get_setting(NETWORK_LOG_SETTING_PATH, true):
		return
	printerr("[%s] %s" % [_ts(), msg])

# Player registry and ready-tracking
var players: Dictionary = {} # key: player_name, value: Player
var connection_peer_to_seat: Dictionary = {} # key: connected peer ID, value: stable Game seat ID
var ready_players: Dictionary = {}
var game_manager: Node = null
var turn_flow: RefCounted = null
var play_again_votes: Dictionary = {} # key: peer_id, value: true
var play_again_restart_pending: bool = false
var next_round_votes: Dictionary = {} # key: peer_id, value: true
var roster_order: Array[int] = []
var human_join_order: Array[int] = []
var next_ai_peer_id: int = -2
var roster_locked: bool = false
var claim_window_seconds: int = TurnFlow.DEFAULT_CLAIM_WINDOW_SECONDS
var countdown_active: bool = false
var countdown_generation: int = 0
var ai_random: RandomNumberGenerator = RandomNumberGenerator.new()
var ai_simulation_budget: int = 32
var ai_heuristic_weights: Dictionary = {"set": 1.0, "run": 1.0, "wild": 1.0, "point_risk": 1.0, "opponent_risk": 1.0}
var ai_action_delay_seconds: float = 0.6
var ai_action_pending: bool = false
var game_started: bool = false

func set_ai_seed(seed_value: int) -> void:
	ai_random.seed = seed_value
	seed(seed_value)

func set_ai_simulation_budget(sample_count: int) -> void:
	ai_simulation_budget = clampi(sample_count, 1, 256)

func set_ai_heuristic_weights(weights: Dictionary) -> void:
	for key in weights.keys():
		if ai_heuristic_weights.has(key):
			ai_heuristic_weights[key] = clampf(float(weights[key]), 0.0, 4.0)

func set_ai_action_delay(delay_seconds: float) -> void:
	ai_action_delay_seconds = maxf(0.0, delay_seconds)

func is_simulation_mode() -> bool:
	return false

# TODO: point this at your actual game scene when its added
const GAME_SCENE_PATH: String = "res://scenes/game/MainGame.tscn"

# Initializes the server and sets it as the active multiplayer peer
func start():
	var peer: MultiplayerPeer = NetworkTransport.create_server_peer(MAX_PENDING_NETWORK_PEERS)
	if peer == null:
		_log_err("Failed to start server transport. Check HOTRUM_TRANSPORT and HOTRUM_PORT.")
		return

	# Set this peer as the multiplayer authority
	multiplayer.multiplayer_peer = peer
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(handle_peer_disconnected)
	_bind_game_manager()

	_log("Server successfully started on port %d" % NetworkTransport.get_configured_port())
	_log("Connecting register_username signal to Network_Manager.register_player")
	#SignalManager.register_username.connect(Network_Manager.register_player)

func _bind_game_manager() -> void:
	if game_manager != null:
		_ensure_turn_flow()
		return
	if not get_node_or_null("/root/GameManager"):
		_log_err("GameManager autoload not found; cannot bind server game state.")
		return
	game_manager = get_node("/root/GameManager")
	_ensure_turn_flow()

func _ensure_turn_flow() -> RefCounted:
	if turn_flow == null:
		turn_flow = TURN_FLOW_SCRIPT.new()
	if game_manager != null:
		turn_flow.configure(game_manager, players, claim_window_seconds)
	return turn_flow

# Called when a new player connects to the server
func _on_peer_connected(peer_id: int) -> void:
	if multiplayer.get_peers().size() > MAX_PENDING_NETWORK_PEERS:
		_log("Rejecting peer %d: connection limit reached." % peer_id)
		multiplayer.multiplayer_peer.disconnect_peer(peer_id)
		return
	_log("Player connected with peer ID: %s" % str(peer_id))
	# Defer actual registration until username is received

# Called externally when the client sends their username
func register_player(new_player_info: String, peer_id: int, reconnect_token: String = "") -> Dictionary:
	var normalized_name: String = new_player_info.strip_edges()
	if not _is_valid_display_name(normalized_name):
		return {"ok": false, "reason": "Display name must be 1–32 characters without control characters"}
	if connection_peer_to_seat.has(peer_id):
		var connected_seat_id: int = int(connection_peer_to_seat[peer_id])
		if players.has(connected_seat_id):
			return _registration_result(players[connected_seat_id] as Player, false)
	if not reconnect_token.is_empty() and game_started:
		return _reconnect_player(peer_id, reconnect_token)
	_log("Server registering: %s" % new_player_info)
	if players.has(peer_id):
		var existing_player: Player = players[peer_id] as Player
		if existing_player.is_connected and existing_player.connection_peer_id == peer_id:
			return _registration_result(existing_player, false)
		return {"ok": false, "reason": "Reconnect token required"}
	if roster_locked:
		return {"ok": false, "reason": "Game roster locked"}
	if players.size() >= MAX_CONNECTIONS:
		return {"ok": false, "reason": "Lobby full"}
	if _current_host_peer_id() == -1:
		claim_window_seconds = TurnFlow.DEFAULT_CLAIM_WINDOW_SECONDS
	var player: Player = Player.new()
	player.peer_id = peer_id
	player.connection_peer_id = peer_id
	player.name = normalized_name
	player.reconnect_token = _generate_reconnect_token()
	players[peer_id] = player
	connection_peer_to_seat[peer_id] = peer_id
	roster_order.append(peer_id)
	human_join_order.append(peer_id)
	_log("%s has joined the game!" % normalized_name)
	SignalManager.player_connected.emit(normalized_name)
	_refresh_roster()
	return _registration_result(player, false)

func _is_valid_display_name(display_name: String) -> bool:
	if display_name.is_empty() or display_name.length() > MAX_DISPLAY_NAME_CHARACTERS:
		return false
	if display_name.to_utf8_buffer().size() > MAX_DISPLAY_NAME_UTF8_BYTES:
		return false
	for index in range(display_name.length()):
		var codepoint: int = display_name.unicode_at(index)
		if codepoint < 32 or (codepoint >= 127 and codepoint <= 159):
			return false
	return true

func _registration_result(player: Player, reconnected: bool) -> Dictionary:
	return {
		"ok": true,
		"peer_id": player.peer_id,
		"seat_peer_id": player.peer_id,
		"connection_peer_id": player.connection_peer_id,
		"reconnect_token": player.reconnect_token,
		"reconnected": reconnected
	}

func _generate_reconnect_token() -> String:
	var crypto: Crypto = Crypto.new()
	return crypto.generate_random_bytes(32).hex_encode()

func seat_peer_id_for_connection(connection_peer_id: int) -> int:
	return int(connection_peer_to_seat.get(connection_peer_id, -1))

func _reconnect_player(connection_peer_id: int, reconnect_token: String) -> Dictionary:
	if not game_started or (game_manager != null and game_manager.game_over):
		return {"ok": false, "reason": "Reconnect token is no longer valid"}
	for raw_seat_id in players.keys():
		var seat_id: int = int(raw_seat_id)
		var player: Player = players[seat_id] as Player
		if player.is_ai or player.is_connected or player.reconnect_token != reconnect_token:
			continue
		player.is_connected = true
		player.connection_peer_id = connection_peer_id
		player.ai_controlled = false
		player.reconnect_token = _generate_reconnect_token()
		connection_peer_to_seat[connection_peer_id] = seat_id
		return _registration_result(player, true)
	return {"ok": false, "reason": "Reconnect token is invalid or already used"}

func send_reconnected_game_state(seat_id: int) -> void:
	if not players.has(seat_id):
		return
	_broadcast_player_state()
	_broadcast_game_state()
	_send_private_hand_to_peer(seat_id)
	_broadcast_host_if_changed()

func register_add_ai_player(requesting_peer_id: int, difficulty: String) -> Dictionary:
	var gate: Dictionary = _validate_host_roster_edit(requesting_peer_id)
	if not bool(gate.get("ok", false)):
		return gate
	if players.size() >= MAX_CONNECTIONS:
		return {"ok": false, "reason": "Lobby full"}
	if not AI_PLAYER_DECISION_SCRIPT.is_valid_difficulty(difficulty):
		return {"ok": false, "reason": "Invalid AI difficulty"}
	var player: Player = _add_ai_player_to_roster(difficulty)
	_refresh_roster()
	return {"ok": true, "peer_id": player.peer_id}

func _add_ai_player_to_roster(difficulty: String) -> Player:
	var player: Player = Player.new()
	player.peer_id = next_ai_peer_id
	player.name = "AI %d [%s]" % [abs(next_ai_peer_id + 1), difficulty]
	player.ready = true
	player.is_ai = true
	player.difficulty = difficulty
	players[player.peer_id] = player
	roster_order.append(player.peer_id)
	next_ai_peer_id -= 1
	return player

func register_remove_ai_player(requesting_peer_id: int, ai_peer_id: int) -> Dictionary:
	var gate: Dictionary = _validate_host_roster_edit(requesting_peer_id)
	if not bool(gate.get("ok", false)):
		return gate
	if not players.has(ai_peer_id) or not (players[ai_peer_id] as Player).is_ai:
		return {"ok": false, "reason": "AI Player not found"}
	players.erase(ai_peer_id)
	roster_order.erase(ai_peer_id)
	_refresh_roster()
	return {"ok": true}

func register_ai_difficulty(requesting_peer_id: int, ai_peer_id: int, difficulty: String) -> Dictionary:
	var gate: Dictionary = _validate_host_roster_edit(requesting_peer_id)
	if not bool(gate.get("ok", false)):
		return gate
	if not players.has(ai_peer_id) or not (players[ai_peer_id] as Player).is_ai:
		return {"ok": false, "reason": "AI Player not found"}
	if not AI_PLAYER_DECISION_SCRIPT.is_valid_difficulty(difficulty):
		return {"ok": false, "reason": "Invalid AI difficulty"}
	(players[ai_peer_id] as Player).difficulty = difficulty
	(players[ai_peer_id] as Player).name = "AI %d [%s]" % [abs(ai_peer_id + 1), difficulty]
	_refresh_roster()
	return {"ok": true}

func register_claim_window_duration(requesting_peer_id: int, seconds: Variant) -> Dictionary:
	if roster_locked:
		return {"ok": false, "reason": "Claim Window timer is locked when the Game starts"}
	if requesting_peer_id <= 0 or requesting_peer_id != _current_host_peer_id():
		return {"ok": false, "reason": "Only the Host may change the Claim Window timer"}
	if typeof(seconds) != TYPE_INT or seconds < MIN_CLAIM_WINDOW_SECONDS or seconds > MAX_CLAIM_WINDOW_SECONDS:
		return {"ok": false, "reason": "Choose a whole number from %d to %d seconds" % [
			MIN_CLAIM_WINDOW_SECONDS, MAX_CLAIM_WINDOW_SECONDS
		]}
	claim_window_seconds = int(seconds)
	Game_State_Manager.send_claim_window_duration(claim_window_seconds)
	return {"ok": true}

func get_lobby_snapshot() -> Dictionary:
	var public_players: Array = []
	for peer_id in roster_order:
		if players.has(peer_id):
			public_players.append((players[peer_id] as Player).to_public_dict())
	return {
		"players": public_players,
		"host_peer_id": _current_host_peer_id(),
		"roster_locked": roster_locked
	}

func get_ai_observation(ai_peer_id: int) -> Dictionary:
	if game_manager == null or not players.has(ai_peer_id):
		return {}
	var player: Player = players[ai_peer_id] as Player
	if player == null or not _is_ai_controlled(player):
		return {}
	var deck_count: int = 0
	if game_manager.deck != null:
		deck_count = game_manager.deck.size()
	var point_values: Dictionary = {}
	for number in range(1, 14):
		point_values[number] = game_manager.card_point_rules.get_points_for_number(number) if game_manager.card_point_rules != null else (15 if number == 1 else (20 if number == 2 else (5 if number <= 9 else 10)))
	var observation: Dictionary = {
		"peer_id": ai_peer_id,
		"difficulty": player.ai_control_difficulty if player.ai_controlled else player.difficulty,
		"own_hand": game_manager.serialize_hand_for_peer(ai_peer_id),
		"round_number": game_manager.round_number,
		"round_requirement": game_manager.serialize_current_round_requirement(),
		"current_player_peer_id": game_manager.get_current_player_peer_id(),
		"turn_pickup_completed": game_manager.turn_pickup_completed,
		"claim_window_active": game_manager.claim_window_active,
		"claim_offer_peer_id": _current_claim_offer_peer_id(),
		"claim_eligible_peer_ids": _ensure_turn_flow().eligible_claim_peer_ids(),
		"discard_top": game_manager.serialize_discard_top(),
		"deck_count": deck_count,
		"deck_copies": game_manager.deck.deck_copies if game_manager.deck != null else 0,
		"public_melds": game_manager.serialize_public_melds(),
		"public_card_history": game_manager.public_card_history.duplicate(true),
		"has_put_down": game_manager.has_player_put_down(ai_peer_id),
		"put_down_progress": game_manager.get_put_down_progress_for_peer(ai_peer_id),
		"staged_cards": game_manager.get_put_down_buffer_for_peer(ai_peer_id),
		"player_count": players.size(),
		"simulation_budget": ai_simulation_budget,
		"card_point_values": point_values,
		"heuristic_weights": ai_heuristic_weights.duplicate()
	}
	return AI_PLAYER_DECISION_SCRIPT.prepare_observation(observation)

func step_ai() -> Dictionary:
	if game_manager == null or not game_started or game_manager.game_over or game_manager.round_summary_pending:
		return {"ok": false, "reason": "No active AI turn"}
	if not game_manager.turn_pickup_completed and not game_manager.claim_window_active:
		game_manager.replenish_deck_if_empty()
	var ai_peer_id: int = _ai_actor_peer_id()
	var observation: Dictionary = get_ai_observation(ai_peer_id)
	if observation.is_empty():
		return {"ok": false, "reason": "Current Player is not AI"}
	var action: Dictionary = AI_PLAYER_DECISION_SCRIPT.choose_action(observation, ai_random)
	if action.is_empty():
		return {"ok": false, "reason": "AI has no action"}
	if str(action.get("type", "")) == "put_down":
		var before_round: int = game_manager.round_number
		var before_progress: Dictionary = game_manager.get_put_down_progress_for_peer(ai_peer_id).duplicate(true)
		register_put_down(ai_peer_id, action.get("cards_data", []))
		var after_progress: Dictionary = game_manager.get_put_down_progress_for_peer(ai_peer_id)
		var applied: bool = before_progress != after_progress or game_manager.has_player_put_down(ai_peer_id) or game_manager.round_number != before_round or game_manager.round_summary_pending or game_manager.game_over
		return {"ok": applied, "action": action, "actor_peer_id": ai_peer_id}
	if str(action.get("type", "")) == "add_to_meld":
		var before_round: int = game_manager.round_number
		var before_hand_size: int = game_manager.get_hand_size_for_peer(ai_peer_id)
		register_add_to_meld(ai_peer_id, int(action.get("meld_id", -1)), action.get("card_data", {}))
		return {"ok": game_manager.get_hand_size_for_peer(ai_peer_id) < before_hand_size or game_manager.round_number != before_round or game_manager.round_summary_pending or game_manager.game_over, "action": action, "actor_peer_id": ai_peer_id}
	var result: Dictionary = _ensure_turn_flow().apply_move(ai_peer_id, action)
	if not bool(result.get("ok", false)):
		return {"ok": false, "reason": str(result.get("reason", "AI action rejected")), "action": action, "actor_peer_id": ai_peer_id}
	_apply_turn_flow_result(result)
	return {"ok": true, "action": action, "actor_peer_id": ai_peer_id}

func _current_claim_offer_peer_id() -> int:
	if game_manager == null or not game_manager.claim_window_active:
		return -1
	var offer_variant: Variant = game_manager.get("claim_offer_peer_id")
	if typeof(offer_variant) == TYPE_INT and int(offer_variant) != -1:
		return int(offer_variant)
	var eligible: Array = _ensure_turn_flow().eligible_claim_peer_ids()
	var passed: Array = _ensure_turn_flow().passed_claim_peer_ids()
	var order: Array = game_manager.player_order
	if order.is_empty():
		return -1
	var current_index: int = game_manager.current_player_index
	for offset in range(1, order.size()):
		var index: int = (current_index + offset) % order.size()
		var entry: Variant = order[index]
		var peer_id: int = int((entry as Player).peer_id) if entry is Player else int(entry.get("peer_id", -1))
		if eligible.has(peer_id) and not passed.has(peer_id):
			return peer_id
	return -1

func _ai_actor_peer_id() -> int:
	if game_manager == null:
		return -1
	if game_manager.claim_window_active:
		var offered_peer_id: int = _current_claim_offer_peer_id()
		if players.has(offered_peer_id) and _is_ai_controlled(players[offered_peer_id] as Player):
			return offered_peer_id
		return -1
	var current_peer_id: int = game_manager.get_current_player_peer_id()
	if players.has(current_peer_id) and _is_ai_controlled(players[current_peer_id] as Player):
		return current_peer_id
	return -1

func _is_ai_controlled(player: Player) -> bool:
	return player.is_ai or player.ai_controlled

func _schedule_ai_action() -> void:
	if ai_action_pending or not game_started or game_manager == null:
		return
	if game_manager.game_over or game_manager.round_summary_pending:
		return
	var scheduled_peer_id: int = _ai_actor_peer_id()
	if scheduled_peer_id == -1:
		return
	ai_action_pending = true
	var timer: SceneTreeTimer = get_tree().create_timer(ai_action_delay_seconds, false)
	timer.timeout.connect(func() -> void:
		ai_action_pending = false
		if not game_started:
			return
		if _ai_actor_peer_id() != scheduled_peer_id:
			_schedule_ai_action()
			return
		var result: Dictionary = step_ai()
		if not bool(result.get("ok", false)):
			_log_err("AI action failed: %s" % str(result.get("reason", "unknown")))
	)

func _validate_host_roster_edit(requesting_peer_id: int) -> Dictionary:
	if roster_locked:
		return {"ok": false, "reason": "Game roster locked"}
	if requesting_peer_id != _current_host_peer_id():
		return {"ok": false, "reason": "Only the Host may manage AI Players"}
	return {"ok": true}

func _refresh_roster() -> void:
	if game_manager != null:
		game_manager.load_players(players)
	_broadcast_player_state()
	_broadcast_game_state()
	_broadcast_host_if_changed()

# Called externally when the client marks themselves ready
func register_ready_flag(peer_id: int, ready_flag: bool) -> void:
	if players.has(peer_id) and not roster_locked and not (players[peer_id] as Player).is_ai:
		players[peer_id].ready = ready_flag
		ready_players[peer_id] = ready_flag

		_log("%s is ready." % players[peer_id].name)
		SignalManager.player_ready.emit(peer_id)
		_broadcast_player_state()
		_broadcast_game_state()

func register_play_again_vote(peer_id: int, wants_play_again: bool = true) -> void:
	if not _ensure_game_manager_bound():
		return
	if not players.has(peer_id):
		_log_err("Ignoring play-again vote from unknown peer %s." % str(peer_id))
		return
	if _is_ai_controlled(players[peer_id] as Player):
		return
	if not game_manager.game_over:
		_log("Ignoring play-again vote from %s: game is not over." % str(peer_id))
		return
	if wants_play_again:
		play_again_votes[peer_id] = true
	else:
		play_again_votes.erase(peer_id)
	_log("Peer %s play-again vote: %s" % [str(peer_id), str(wants_play_again)])
	if int(players.size()) < 2 and wants_play_again:
		_return_to_lobby_with_connected_players("Play-again requested with only one connected player.")
		return
	if _all_connected_players_voted_play_again():
		_schedule_play_again_restart_validation()
		return
	_broadcast_game_state()

func register_next_round(peer_id: int) -> void:
	if not _ensure_game_manager_bound():
		return
	if not players.has(peer_id):
		_log_err("Ignoring next-round request from unknown peer %s." % str(peer_id))
		return
	if _is_ai_controlled(players[peer_id] as Player):
		return
	if not game_manager.round_summary_pending:
		_log("Ignoring next-round request from %s: no round summary is pending." % str(peer_id))
		return
	next_round_votes[peer_id] = true
	game_manager.round_summary_continue_peer_ids = _next_round_vote_peer_ids()
	if not _all_connected_players_voted_next_round():
		_log("Peer %s is ready for the next round. Waiting for other players." % str(peer_id))
		_broadcast_game_state()
		return
	_advance_round_after_confirmations()

func _advance_round_after_confirmations() -> void:
	if not game_manager.advance_to_pending_next_round():
		_log_err("Failed to advance pending round after confirmations.")
		return
	next_round_votes.clear()
	if turn_flow != null:
		turn_flow.reset_claim_tracking()
	_log("Round summary complete. Advancing to round %d." % int(game_manager.round_number))
	_send_private_hands()
	Game_State_Manager.send_round_update(
		game_manager.round_number,
		game_manager.get_player_name(game_manager.current_player_index)
	)
	_broadcast_game_state()

func register_debug_end_game(peer_id: int) -> void:
	if not _ensure_game_manager_bound():
		return
	if not players.has(peer_id):
		_log_err("Ignoring debug end-game request from unknown peer %s." % str(peer_id))
		return
	if not _debug_ui_enabled():
		_log("Ignoring debug end-game request from %s: debug/ui_debug is disabled." % str(peer_id))
		return
	if game_manager.game_over:
		_log("Ignoring debug end-game request from %s: game is already over." % str(peer_id))
		return
	var completion: Dictionary = game_manager.force_end_game(peer_id, true)
	if game_manager.game_over:
		_expire_reconnect_tokens()
	var winner_ids: Array = completion.get("winner_peer_ids", [])
	var winner_names: String = _winner_names_text(winner_ids)
	_log("Debug end-game requested by peer %s. Winner(s): %s" % [str(peer_id), winner_names])
	Game_State_Manager.send_round_update(game_manager.round_number, "Game Over: %s" % winner_names)
	_broadcast_game_state()

func register_draw_from_deck(peer_id: int) -> void:
	if not _ensure_game_manager_bound():
		return
	var result: Dictionary = _ensure_turn_flow().apply_move(peer_id, {
		"type": "draw_from_deck"
	})
	_apply_turn_flow_result(result)

func _can_submit_put_down(peer_id: int) -> bool:
	if not _ensure_game_manager_bound():
		return false
	var gate_result: Dictionary = _ensure_turn_flow().apply_move(peer_id, {
		"type": "put_down_gate"
	})
	if not bool(gate_result.get("ok", false)):
		_reject_put_down(peer_id, str(gate_result.get("reason", "Cannot put down right now.")))
		return false
	if game_manager.has_player_put_down(peer_id):
		_reject_put_down(peer_id, "You already completed put down for this round.")
		return false
	return true

func confirm_put_down(peer_id: int, round_number: int, groups: Array) -> void:
	if not _can_submit_put_down(peer_id):
		return
	if round_number != game_manager.round_number:
		_reject_put_down(peer_id, "The draft belongs to a previous Round.")
		return
	var requirement: Dictionary = game_manager.get_current_round_requirement_dict()
	var hand: Array[Card] = game_manager.get_hand_cards_for_peer(peer_id)
	if groups.size() != PutDownDraft.required_slots(requirement).size():
		_reject_put_down(peer_id, "The draft must fill the current Round's Meld slots.")
		return
	var layout: Array[Array] = []
	var flat_cards: Array = []
	for raw_group in groups:
		if not raw_group is Array or raw_group.size() + flat_cards.size() > hand.size():
			_reject_put_down(peer_id, "The draft contains invalid cards.")
			return
		var cards: Array[Card] = []
		_build_signature_counts_from_dicts(raw_group, cards)
		if cards.size() != raw_group.size():
			_reject_put_down(peer_id, "The draft contains invalid cards.")
			return
		layout.append(cards)
		flat_cards.append_array(cards)
	if not _signature_counts_subset(_build_signature_counts_from_cards(flat_cards), _build_signature_counts_from_cards(hand)):
		_reject_put_down(peer_id, "The draft contains cards you do not have in your Hand.")
		return
	var validation: Dictionary = PutDownDraft.validate_layout(layout, requirement, hand.size())
	if not validation["ok"]:
		_reject_put_down(peer_id, validation["reason"])
		return

	game_manager.reset_put_down_progress_for_peer(peer_id)
	for index in layout.size():
		var group: Dictionary = validation["groups"][index]
		var cards_data: Array[Dictionary] = []
		for card in layout[index]:
			cards_data.append(card.to_dict())
		_stage_put_down_group(peer_id, cards_data, group)
	if not _finalize_put_down(peer_id):
		return
	_send_private_put_down_buffer_to_peer(peer_id)
	_broadcast_game_state()

func register_put_down(peer_id: int, cards_data: Array) -> void:
	if not _can_submit_put_down(peer_id):
		return
	if cards_data.is_empty():
		_reject_put_down(peer_id, "Select cards first.")
		return

	var full_hand: Array[Card] = game_manager.get_hand_cards_for_peer(peer_id)
	if full_hand.is_empty():
		_reject_put_down(peer_id, "No cards available in hand.")
		return

	var staged_cards_data: Array = game_manager.get_put_down_buffer_for_peer(peer_id)
	var full_hand_counts: Dictionary = _build_signature_counts_from_cards(full_hand)
	var staged_cards: Array[Card] = []
	var staged_counts: Dictionary = _build_signature_counts_from_dicts(staged_cards_data, staged_cards)
	if staged_counts.is_empty() and staged_cards_data.size() > 0:
		_reject_put_down(peer_id, "Your staged meld state is invalid. Try again.")
		return
	if staged_cards.size() != staged_cards_data.size():
		_reject_put_down(peer_id, "Your staged meld state is invalid. Try again.")
		return
	var available_counts: Dictionary = _subtract_signature_counts(full_hand_counts, staged_counts)
	if available_counts.is_empty() and full_hand_counts.size() > 0 and staged_counts.size() > 0:
		_reject_put_down(peer_id, "Your staged meld state is invalid. Try again.")
		return

	var selected_cards: Array[Card] = []
	var selected_counts: Dictionary = _build_signature_counts_from_dicts(cards_data, selected_cards)
	if selected_counts.is_empty() and cards_data.size() > 0:
		_reject_put_down(peer_id, "Invalid card selection payload.")
		return
	if not _signature_counts_subset(selected_counts, available_counts):
		_reject_put_down(peer_id, "Selected cards are already used in a filled slot or not in hand.")
		return

	var requirement: RoundRequirement = game_manager.get_current_round_requirement()
	var progress: Dictionary = game_manager.get_put_down_progress_for_peer(peer_id)
	var validation: Dictionary = PutDownValidator.validate_single_group(selected_cards, requirement, progress)
	if not bool(validation.get("ok", false)):
		_reject_put_down(peer_id, str(validation.get("reason", "Invalid meld for this round.")))
		return

	_stage_put_down_group(peer_id, cards_data, validation)
	var put_down_complete: bool = game_manager.staged_put_down_is_complete_for_peer(peer_id)
	game_manager.set_player_put_down(peer_id, false)

	if put_down_complete and not _finalize_put_down(peer_id):
		return

	var staged_size: int = game_manager.get_put_down_buffer_size_for_peer(peer_id)
	_send_private_put_down_buffer_to_peer(peer_id)
	_log("Applied put-down slot for peer %s with %d cards. complete=%s staged_cards=%d" % [
		str(peer_id), selected_cards.size(), str(put_down_complete), staged_size
	])
	_broadcast_game_state()

func _stage_put_down_group(peer_id: int, cards_data: Array, validation: Dictionary) -> void:
	var group_type: String = str(validation.get("group_type", ""))
	var set_number: int = int(validation.get("set_number", -1))
	var run_suit: int = int(validation.get("run_suit", -1))
	game_manager.append_put_down_buffer_for_peer(peer_id, cards_data)
	game_manager.append_put_down_group_buffer_for_peer(peer_id, group_type, set_number, run_suit, cards_data)
	game_manager.record_put_down_group(peer_id, group_type, set_number, run_suit)

func _finalize_put_down(peer_id: int) -> bool:
	var cards_data: Array = game_manager.get_put_down_buffer_for_peer(peer_id)
	var removed: Array[Card] = game_manager.remove_cards_from_peer_hand(peer_id, cards_data)
	if removed.size() != cards_data.size() or game_manager.commit_staged_put_down_groups_for_peer(peer_id) <= 0:
		_reject_put_down(peer_id, "Could not finalize the staged Melds.")
		game_manager.reset_put_down_progress_for_peer(peer_id)
		_send_private_put_down_buffer_to_peer(peer_id)
		_broadcast_game_state()
		return false
	game_manager.clear_put_down_buffer_for_peer(peer_id)
	game_manager.set_player_put_down(peer_id, true)
	_send_private_hand_to_peer(peer_id)
	if game_manager.get_hand_size_for_peer(peer_id) == 0:
		_handle_round_finished(peer_id, "Peer %s put down their final cards. Round is over." % str(peer_id))
		return false
	return true

func register_add_to_meld(peer_id: int, meld_id: int, card_data: Dictionary) -> void:
	if not _ensure_game_manager_bound():
		return
	var gate_result: Dictionary = _ensure_turn_flow().apply_move(peer_id, {
		"type": "add_to_meld_gate"
	})
	if not bool(gate_result.get("ok", false)):
		_reject_put_down(peer_id, str(gate_result.get("reason", "Cannot add to melds right now.")))
		return
	if not game_manager.has_player_put_down(peer_id):
		_reject_put_down(peer_id, "You must go down before adding to melds.")
		return
	if card_data.is_empty():
		_reject_put_down(peer_id, "Select a card to add.")
		return

	var target_meld: Dictionary = game_manager.get_committed_meld_by_id(meld_id)
	if target_meld.is_empty():
		_reject_put_down(peer_id, "Target meld no longer exists.")
		return

	var hand_cards: Array[Card] = game_manager.get_hand_cards_for_peer(peer_id)
	if hand_cards.is_empty():
		_reject_put_down(peer_id, "No cards available in hand.")
		return
	var hand_counts: Dictionary = _build_signature_counts_from_cards(hand_cards)
	var selected_cards: Array[Card] = []
	var selected_counts: Dictionary = _build_signature_counts_from_dicts([card_data], selected_cards)
	if selected_counts.is_empty():
		_reject_put_down(peer_id, "Invalid selected card.")
		return
	if not _signature_counts_subset(selected_counts, hand_counts):
		_reject_put_down(peer_id, "Selected card is not in your hand.")
		return
	var add_card: Card = selected_cards[0]
	var add_validation: Dictionary = PutDownValidator.validate_card_for_meld_add(target_meld, add_card)
	if not bool(add_validation.get("ok", false)):
		_reject_put_down(peer_id, str(add_validation.get("reason", "Card does not fit this meld.")))
		return

	var removed_cards: Array[Card] = game_manager.remove_cards_from_peer_hand(peer_id, [card_data])
	if removed_cards.size() != 1:
		_reject_put_down(peer_id, "Could not remove card from hand.")
		return
	var removed_card: Card = removed_cards[0]
	if removed_card == null:
		_reject_put_down(peer_id, "Could not remove card from hand.")
		return
	var applied: bool = game_manager.add_card_to_committed_meld(meld_id, removed_card.to_dict(), peer_id)
	if not applied:
		_reject_put_down(peer_id, "Could not apply card to meld.")
		return

	_send_private_hand_to_peer(peer_id)

	var remaining_cards: int = game_manager.get_hand_size_for_peer(peer_id)
	if remaining_cards <= 0:
		_handle_round_finished(peer_id, "Peer %s played their final card by adding to meld %d. Round is over." % [str(peer_id), meld_id])
		return

	_log("Peer %s added a card to meld %d." % [str(peer_id), meld_id])
	_broadcast_game_state()

func register_discard_card(peer_id: int, card_data: Dictionary) -> void:
	if not _ensure_game_manager_bound():
		return
	var result: Dictionary = _ensure_turn_flow().apply_move(peer_id, {
		"type": "discard_card",
		"card_data": card_data
	})
	_apply_turn_flow_result(result)

func register_take_from_pile(peer_id: int) -> void:
	if not _ensure_game_manager_bound():
		return
	var result: Dictionary = _ensure_turn_flow().apply_move(peer_id, {
		"type": "take_from_pile"
	})
	_apply_turn_flow_result(result)

func register_pass_pile(peer_id: int, expected_claim_window_id: int = -1) -> void:
	_register_claim_action(peer_id, expected_claim_window_id, TurnFlow.MOVE_PASS_CLAIM)

func register_claim_pile(peer_id: int, expected_claim_window_id: int = -1) -> void:
	_register_claim_action(peer_id, expected_claim_window_id, TurnFlow.MOVE_CLAIM_PILE)

func _register_claim_action(peer_id: int, expected_claim_window_id: int, action: String) -> void:
	if not _ensure_game_manager_bound():
		return
	if expected_claim_window_id != -1 and expected_claim_window_id != game_manager.claim_window_id:
		return
	if game_manager.claim_offer_deadline_msec > 0 and Time.get_ticks_msec() >= game_manager.claim_offer_deadline_msec:
		return
	var result: Dictionary = _ensure_turn_flow().apply_move(peer_id, {"type": action})
	_apply_turn_flow_result(result)

# Called when a player disconnects
func handle_peer_disconnected(peer_id: int) -> void:
	_log("Peer %d disconnected." % peer_id)
	var seat_id: int = seat_peer_id_for_connection(peer_id)
	connection_peer_to_seat.erase(peer_id)
	if not players.has(seat_id):
		return
	var player: Player = players[seat_id] as Player
	player.is_connected = false
	player.connection_peer_id = -1
	ready_players.erase(seat_id)
	play_again_votes.erase(seat_id)
	next_round_votes.erase(seat_id)
	if game_started:
		player.ai_controlled = true
		player.ai_control_difficulty = "Easy"
	else:
		players.erase(seat_id)
		roster_order.erase(seat_id)
		human_join_order.erase(seat_id)
		if game_manager != null:
			game_manager.load_players(players)
	if players.is_empty():
		_end_game_session("All players left the match.")
		return
	if game_manager != null and game_manager.game_over and int(players.size()) < 2:
		_return_to_lobby_with_connected_players("Only one player remains after disconnect.")
		return
	if game_manager != null and game_manager.game_over and _all_connected_players_voted_play_again():
		_schedule_play_again_restart_validation()
		return
	if game_manager != null and game_manager.round_summary_pending:
		game_manager.round_summary_continue_peer_ids = _next_round_vote_peer_ids()
		if _all_connected_players_voted_next_round():
			_advance_round_after_confirmations()
			return
	_broadcast_player_state()
	_broadcast_game_state()
	_broadcast_host_if_changed()

func _current_host_peer_id() -> int:
	for peer_id in human_join_order:
		if players.has(peer_id) and (players[peer_id] as Player).is_connected:
			return peer_id
	return -1

func _broadcast_host_if_changed() -> void:
	var host: int = _current_host_peer_id()
	Game_State_Manager.send_host(host)

# Sync player state to all connected clients
func _broadcast_player_state() -> void:
	# Check for valid peer setup
	if multiplayer.multiplayer_peer == null:
		_log_err("Cannot broadcast: multiplayer peer is null.")
		return

	# No players to broadcast? Warn and skip.
	if players.is_empty():
		_log("Warning: No players to broadcast.")
		return

	var state_array: Array = get_lobby_snapshot().get("players", [])

	# Optional: preview the data being sent
	_log("Broadcasting player state to clients: %s" % str(state_array))
	Game_State_Manager.send_player_state(state_array)

func _broadcast_game_state() -> void:
	if game_manager == null:
		return
	if ProjectSettings.get_setting(SNAPSHOT_LOG_SETTING_PATH, false):
		_log("Broadcasting game snapshot to clients.")
	var state_players: Array = []
	for p in game_manager.players.values():
		state_players.append(p.to_public_dict())
	var order_ids: Array = []
	if game_manager.player_order.size() > 0:
		for p in game_manager.player_order:
			if p is Player:
				order_ids.append(p.peer_id)
			elif typeof(p) == TYPE_DICTIONARY and p.has("peer_id"):
				order_ids.append(p["peer_id"])
	var claim_eligible_peer_ids: Array = turn_flow.eligible_claim_peer_ids()
	game_manager.claim_eligible_peer_ids = claim_eligible_peer_ids.duplicate()
	var claim_passed_peer_ids: Array = turn_flow.passed_claim_peer_ids()
	game_manager.claim_passed_peer_ids = claim_passed_peer_ids.duplicate()
	var snapshot: Dictionary = {
		"players": state_players,
		"player_order_ids": order_ids,
		"round_number": game_manager.round_number,
		"current_player_index": game_manager.current_player_index,
		"current_player_peer_id": game_manager.get_current_player_peer_id(),
		"starting_player_index": game_manager.starting_player_index,
		"discard_top": game_manager.serialize_discard_top(),
		"claim_window_active": game_manager.claim_window_active,
		"claim_window_id": game_manager.claim_window_id,
		"claim_offer_peer_id": _current_claim_offer_peer_id(),
		"claim_deadline_unix": game_manager.claim_deadline_unix,
		"claim_offer_seconds_remaining": game_manager.get_claim_offer_seconds_remaining(),
		"claim_opened_by_peer_id": game_manager.claim_opened_by_peer_id,
		"claim_eligible_peer_ids": claim_eligible_peer_ids,
		"claim_passed_peer_ids": claim_passed_peer_ids,
		"claim_status_rows": game_manager.claim_status_rows.duplicate(true),
		"claim_last_passed_peer_id": game_manager.claim_last_passed_peer_id,
		"turn_pickup_completed": game_manager.turn_pickup_completed,
		"turn_discard_completed": game_manager.turn_discard_completed,
		"put_down_player_ids": game_manager.get_put_down_player_ids(),
		"put_down_progress": game_manager.get_put_down_progress_snapshot(),
		"public_melds": game_manager.serialize_public_melds(),
		"round_requirement": game_manager.serialize_current_round_requirement(),
		"round_requirements": game_manager.serialize_round_requirements(),
		"score_sheet": game_manager.get_score_sheet_data(),
		"latest_round_score": game_manager.get_latest_round_score_data(),
		"round_summary_pending": game_manager.round_summary_pending,
		"pending_round_summary": game_manager.pending_round_summary_data.duplicate(true),
		"round_summary_continue_peer_ids": _next_round_vote_peer_ids(),
		"game_over": game_manager.game_over,
		"winner_peer_ids": game_manager.get_winning_peer_ids(),
		"play_again_peer_ids": _play_again_vote_peer_ids(),
		"host_peer_id": _current_host_peer_id(),
		"roster_locked": roster_locked
	}
	if TURN_DEBUG:
		_log("[TURN_DEBUG][SERVER][snapshot] round=%d current_idx=%d current_peer=%s order_ids=%s" % [
			int(snapshot["round_number"]),
			int(snapshot["current_player_index"]),
			str(snapshot["current_player_peer_id"]),
			str(order_ids)
		])
	if ProjectSettings.get_setting(SNAPSHOT_LOG_SETTING_PATH, false):
		_log("Snapshot: %s" % str(snapshot))
	Game_State_Manager.send_game_state(snapshot)
	if game_started and not is_simulation_mode():
		call_deferred("_schedule_ai_action")

# Sync Countdown to start game (SERVER-AUTHORITATIVE)
func register_countdown(requesting_peer_id: int, flag: bool, seconds: float = 10.0) -> Dictionary:
	if requesting_peer_id != _current_host_peer_id():
		return {"ok": false, "reason": "Only the Host may control countdown"}
	if not flag:
		return {"ok": false, "reason": "Countdown cannot be canceled after locking the Game Roster"}
	if flag:
		if roster_locked:
			return {"ok": false, "reason": "Game roster locked"}
		if players.size() < 2 or players.size() > MAX_CONNECTIONS:
			return {"ok": false, "reason": "Game Roster needs 2–6 players"}
		for player in players.values():
			if not (player as Player).ready:
				return {"ok": false, "reason": "All players must be Ready"}
	_toggle_countdown(flag, seconds)
	return {"ok": true}

func _toggle_countdown(flag: bool, sec: float = 10.0) -> void:
	if flag:
		countdown_active = true
		roster_locked = true
		countdown_generation += 1
		var scheduled_generation: int = countdown_generation
		var args: PackedStringArray = OS.get_cmdline_args()
		if ProjectSettings.get_setting("debug/short_countdown", false) or args.has("--short-countdown"):
			sec = 1.0
		_log("Server starting countdown to start game! seconds=%s short_setting=%s args=%s" % [
			str(sec),
			str(ProjectSettings.get_setting("debug/short_countdown", false)),
			str(args)
		])
		var seconds: float = sec
		var end_unix: int = int(Time.get_unix_time_from_system() + seconds)
		# Broadcast exact end time to every client
		Game_State_Manager.send_countdown(end_unix)
		# Schedule the scene change on the server
		var t: SceneTreeTimer = get_tree().create_timer(float(seconds), false)
		t.timeout.connect(func ():
			if not countdown_active or scheduled_generation != countdown_generation:
				return
			countdown_active = false
			_log("Countdown finished - ordering scene change")
			start_game()
			Game_State_Manager.send_change_scene(GAME_SCENE_PATH)
			# Re-broadcast shortly after scene change to catch late client binds.
			var rebroadcast_timer: SceneTreeTimer = get_tree().create_timer(0.35, false)
			rebroadcast_timer.timeout.connect(func ():
				_broadcast_game_state()
			)
		)
	else:
		countdown_active = false
		roster_locked = false
		countdown_generation += 1
		_log("Server stopping countdown to start game!")
		# Optional: if you add a 'cancel' path, you can broadcast a stop here
		Game_State_Manager.send_toggle_countdown(false)

# Start the game with the current default rule set
func start_game(ruleset_path: String = "res://data/rulesets/default_ruleset.json") -> void:
	if game_manager == null:
		_log_err("GameManager not initialized; cannot start game.")
		return
	play_again_votes.clear()
	next_round_votes.clear()
	_issue_missing_reconnect_tokens()
	game_started = true
	roster_locked = true
	_log("Server loading players into game.")
	game_manager.load_players(players)
	_log("Server starting game with default ruleset.")
	game_manager.start_game(ruleset_path)
	if turn_flow != null:
		turn_flow.reset_claim_tracking()
	_send_private_hands()
	Game_State_Manager.send_round_update(game_manager.round_number, game_manager.get_player_name(game_manager.current_player_index))
	_broadcast_game_state()

func _send_private_hands() -> void:
	if game_manager == null:
		return
	for pid in players.keys():
		var hand_data: Array = game_manager.serialize_hand_for_peer(pid)
		_log("Sending private hand to peer %s with %d cards." % [str(pid), hand_data.size()])
		_send_private_hand_to_peer(int(pid))

func _issue_missing_reconnect_tokens() -> void:
	for raw_seat_id in players.keys():
		var seat_id: int = int(raw_seat_id)
		var player: Player = players[seat_id] as Player
		if player.is_ai or not player.is_connected:
			continue
		if player.reconnect_token.is_empty():
			player.reconnect_token = _generate_reconnect_token()
		if player.is_connected and multiplayer.multiplayer_peer != null and multiplayer.get_peers().has(player.connection_peer_id):
			Game_State_Manager.send_reconnect_token(player.connection_peer_id, seat_id, player.reconnect_token)

func _expire_reconnect_tokens() -> void:
	for raw_seat_id in players.keys():
		var seat_id: int = int(raw_seat_id)
		var player: Player = players[seat_id] as Player
		player.reconnect_token = ""
		if player.is_connected and multiplayer.multiplayer_peer != null and multiplayer.get_peers().has(player.connection_peer_id):
			Game_State_Manager.send_reconnect_token(player.connection_peer_id, seat_id, "")

func _send_private_hand_to_peer(peer_id: int) -> void:
	if game_manager == null:
		return
	var hand_data: Array = game_manager.serialize_hand_for_peer(peer_id)
	var player: Player = players.get(peer_id) as Player
	if player == null or not player.is_connected:
		return
	var connection_peer_id: int = player.connection_peer_id
	if multiplayer.get_unique_id() == connection_peer_id:
		Game_State_Manager.receive_private_hand(hand_data)
	elif multiplayer.multiplayer_peer != null and multiplayer.get_peers().has(connection_peer_id):
		Game_State_Manager.rpc_id(connection_peer_id, "receive_private_hand", hand_data)
	_send_private_put_down_buffer_to_peer(peer_id)

func _send_private_put_down_buffer_to_peer(peer_id: int) -> void:
	if game_manager == null:
		return
	var staged_cards_data: Array = game_manager.get_put_down_buffer_for_peer(peer_id)
	var player: Player = players.get(peer_id) as Player
	if player == null or not player.is_connected:
		return
	var connection_peer_id: int = player.connection_peer_id
	if multiplayer.get_unique_id() == connection_peer_id:
		Game_State_Manager.receive_private_put_down_buffer(staged_cards_data)
	elif multiplayer.multiplayer_peer != null and multiplayer.get_peers().has(connection_peer_id):
		Game_State_Manager.send_private_put_down_buffer(connection_peer_id, staged_cards_data)

func _reject_put_down(peer_id: int, reason: String) -> void:
	_log("Put-down rejected for %s: %s" % [str(peer_id), reason])
	var player: Player = players.get(peer_id) as Player
	if player == null or not player.is_connected or multiplayer.multiplayer_peer == null:
		return
	var connection_peer_id: int = player.connection_peer_id
	if multiplayer.get_unique_id() == connection_peer_id or multiplayer.get_peers().has(connection_peer_id):
		Game_State_Manager.send_put_down_error(connection_peer_id, reason)

func _handle_round_finished(finishing_peer_id: int, finish_message: String) -> void:
	if game_manager == null:
		return
	_log(finish_message)
	next_round_votes.clear()
	var completion: Dictionary = game_manager.complete_current_round(finishing_peer_id)
	if turn_flow != null:
		turn_flow.reset_claim_tracking()
	var completed_round: int = int(completion.get("completed_round", game_manager.round_number))
	var max_rounds: int = int(completion.get("max_rounds", game_manager.get_max_rounds()))
	var round_score: Dictionary = completion.get("round_score", {})
	var game_finished: bool = bool(completion.get("game_over", game_manager.game_over))
	var score_log: String = _format_round_score_log(round_score, completed_round)
	if not score_log.is_empty():
		_log(score_log)
	if game_finished:
		_expire_reconnect_tokens()
		var winner_ids: Array = game_manager.get_winning_peer_ids()
		var winner_names: String = _winner_names_text(winner_ids)
		_log("Game complete at round %d/%d. Winner(s): %s" % [completed_round, max_rounds, winner_names])
		Game_State_Manager.send_round_update(game_manager.round_number, "Game Over: %s" % winner_names)
		_broadcast_game_state()
		return
	if _all_connected_players_voted_next_round():
		_advance_round_after_confirmations()
		return
	Game_State_Manager.send_round_update(
		completed_round,
		"End of Round"
	)
	_broadcast_game_state()

func _next_round_vote_peer_ids() -> Array:
	var vote_ids: Array = []
	if game_manager != null and game_manager.round_summary_pending:
		for raw_peer_id in players.keys():
			var ai_peer_id: int = int(raw_peer_id)
			if _is_ai_controlled(players[ai_peer_id] as Player):
				vote_ids.append(ai_peer_id)
	for raw_peer_id in next_round_votes.keys():
		var peer_id: int = int(raw_peer_id)
		if players.has(peer_id):
			vote_ids.append(peer_id)
	vote_ids.sort()
	return vote_ids

func _all_connected_players_voted_next_round() -> bool:
	if players.is_empty():
		return false
	for raw_peer_id in players.keys():
		var peer_id: int = int(raw_peer_id)
		var player: Player = players[peer_id] as Player
		if _is_ai_controlled(player) or not player.is_connected:
			continue
		if not next_round_votes.has(peer_id):
			return false
	return true

func _format_round_score_log(round_score: Dictionary, fallback_round: int) -> String:
	if round_score.is_empty():
		return ""
	var round_number: int = int(round_score.get("round", fallback_round))
	var rows_raw: Variant = round_score.get("rows", [])
	if typeof(rows_raw) != TYPE_ARRAY:
		return ""
	var parts: Array[String] = []
	var rows: Array = rows_raw
	for raw_row in rows:
		if typeof(raw_row) != TYPE_DICTIONARY:
			continue
		var row: Dictionary = raw_row
		parts.append("%s +%d (total=%d)" % [
			str(row.get("name", "Unknown")),
			int(row.get("round_points", 0)),
			int(row.get("total_points", 0))
		])
	if parts.is_empty():
		return ""
	return "Round %d scores: %s" % [round_number, ", ".join(parts)]

func _winner_names_text(winner_ids: Array) -> String:
	if game_manager == null:
		return "unknown"
	var names: Array[String] = []
	for raw_winner_id in winner_ids:
		var winner_peer_id: int = int(raw_winner_id)
		names.append(game_manager.get_player_name_for_peer(winner_peer_id))
	if names.is_empty():
		return "unknown"
	return ", ".join(names)

func _all_connected_players_voted_play_again() -> bool:
	if int(players.size()) < 2:
		return false
	var human_count: int = 0
	for raw_peer_id in players.keys():
		var peer_id: int = int(raw_peer_id)
		var player: Player = players[peer_id] as Player
		if _is_ai_controlled(player) or not player.is_connected:
			continue
		human_count += 1
		if not play_again_votes.has(peer_id):
			return false
	return human_count > 0

func _play_again_vote_peer_ids() -> Array:
	var ids: Array = []
	for raw_peer_id in play_again_votes.keys():
		ids.append(int(raw_peer_id))
	ids.sort()
	return ids

func _restart_game_from_play_again_votes() -> void:
	play_again_restart_pending = false
	if players.is_empty():
		_end_game_session("No players remain for play-again restart.")
		return
	if int(players.size()) < 2:
		_return_to_lobby_with_connected_players("Not enough players to restart game.")
		return
	_log("All connected players voted play again. Restarting game.")
	play_again_votes.clear()
	next_round_votes.clear()
	ready_players.clear()
	for raw_peer_id in players.keys():
		var peer_id: int = int(raw_peer_id)
		if players.has(peer_id) and players[peer_id] is Player:
			(players[peer_id] as Player).ready = _is_ai_controlled(players[peer_id] as Player)
	_broadcast_player_state()
	start_game()

func _end_game_session(reason: String) -> void:
	_log("Ending game session: %s" % reason)
	play_again_restart_pending = false
	play_again_votes.clear()
	next_round_votes.clear()
	ready_players.clear()
	_expire_reconnect_tokens()
	game_started = false
	roster_locked = false
	if turn_flow != null:
		turn_flow.reset_claim_tracking()
	if game_manager != null:
		game_manager.end_game_session()

func _return_to_lobby_with_connected_players(reason: String) -> void:
	_log("Returning to start screen: %s" % reason)
	play_again_restart_pending = false
	play_again_votes.clear()
	next_round_votes.clear()
	ready_players.clear()
	game_started = false
	roster_locked = false
	for raw_seat_id in players.keys():
		var seat_id: int = int(raw_seat_id)
		var player: Player = players[seat_id] as Player
		if not player.is_connected and not player.is_ai:
			players.erase(seat_id)
			roster_order.erase(seat_id)
			human_join_order.erase(seat_id)
	connection_peer_to_seat.clear()
	for raw_seat_id in players.keys():
		var seat_id: int = int(raw_seat_id)
		var player: Player = players[seat_id] as Player
		if player.is_connected:
			connection_peer_to_seat[player.connection_peer_id] = seat_id
	for raw_peer_id in players.keys():
		var peer_id: int = int(raw_peer_id)
		if players.has(peer_id) and players[peer_id] is Player:
			(players[peer_id] as Player).ready = _is_ai_controlled(players[peer_id] as Player)
	if game_manager != null:
		game_manager.end_game_session()
		game_manager.load_players(players)
	_broadcast_player_state()
	_broadcast_game_state()
	_broadcast_host_if_changed()
	Game_State_Manager.send_change_scene(RETURN_TO_MENU_SCENE_PATH)

func _schedule_play_again_restart_validation() -> void:
	if play_again_restart_pending:
		return
	play_again_restart_pending = true
	var timer: SceneTreeTimer = get_tree().create_timer(PLAY_AGAIN_RESTART_DELAY_SECONDS, false)
	timer.timeout.connect(func() -> void:
		play_again_restart_pending = false
		if not _ensure_game_manager_bound():
			return
		if not game_manager.game_over:
			return
		if int(players.size()) < 2:
			if not play_again_votes.is_empty():
				_return_to_lobby_with_connected_players("Play-again validation found fewer than two connected players.")
			return
		if _all_connected_players_voted_play_again():
			_restart_game_from_play_again_votes()
			return
		_broadcast_game_state()
	)

func _ensure_game_manager_bound() -> bool:
	if game_manager == null:
		_bind_game_manager()
	return game_manager != null

func _debug_ui_enabled() -> bool:
	return bool(ProjectSettings.get_setting(DEBUG_UI_SETTING_PATH, false))

func _apply_turn_flow_result(result: Dictionary) -> bool:
	for raw_message in result.get("log_messages", []):
		_log(str(raw_message))

	if not bool(result.get("ok", false)):
		var reason: String = str(result.get("reason", "Turn Flow move rejected."))
		var put_down_error_peer_id: int = int(result.get("put_down_error_peer_id", -1))
		if put_down_error_peer_id > 0:
			_reject_put_down(put_down_error_peer_id, reason)
		else:
			_log(reason)
		return false

	var round_finished: Dictionary = result.get("round_finished", {})
	if not round_finished.is_empty():
		_handle_round_finished(
			int(round_finished.get("peer_id", -1)),
			str(round_finished.get("message", "Round is over."))
		)
		return true

	for raw_peer_id in result.get("private_hand_peer_ids", []):
		_send_private_hand_to_peer(int(raw_peer_id))
	for raw_peer_id in result.get("private_put_down_peer_ids", []):
		_send_private_put_down_buffer_to_peer(int(raw_peer_id))

	var claim_notification: Dictionary = result.get("claim_notification", {})
	if not claim_notification.is_empty():
		Game_State_Manager.send_pile_claimed_notification(
			int(claim_notification.get("claimant_peer_id", -1)),
			claim_notification.get("card_data", {}),
			bool(claim_notification.get("extra_card_drawn", false))
		)
	var round_update: Dictionary = result.get("round_update", {})
	if not round_update.is_empty():
		Game_State_Manager.send_round_update(
			int(round_update.get("round", game_manager.round_number)),
			str(round_update.get("current_player_name", game_manager.get_player_name(game_manager.current_player_index)))
		)

	var claim_timer_claim_id: int = int(result.get("claim_timer_claim_id", -1))
	if claim_timer_claim_id != -1:
		var claim_seconds_remaining: float = maxf(0.01, float(game_manager.claim_deadline_unix) - Time.get_unix_time_from_system())
		var claim_timer: SceneTreeTimer = get_tree().create_timer(claim_seconds_remaining, false)
		claim_timer.timeout.connect(func ():
			if not _ensure_game_manager_bound():
				return
			if not game_manager.claim_window_active or game_manager.claim_window_id != claim_timer_claim_id:
				return
			var expiry_result: Dictionary = _ensure_turn_flow().apply_move(0, {
				"type": "expire_claim",
				"claim_window_id": claim_timer_claim_id
			})
			_apply_turn_flow_result(expiry_result)
		)
	if bool(result.get("claim_offer_changed", false)):
		_schedule_claim_offer_timeout()

	if bool(result.get("public_state_changed", false)):
		_broadcast_game_state()
	return true

func _schedule_claim_offer_timeout() -> void:
	if game_manager == null or not game_manager.claim_window_active:
		return
	game_manager.claim_offer_deadline_msec = 0
	var offer_peer_id: int = int(game_manager.claim_offer_peer_id)
	if offer_peer_id <= 0:
		return
	var now_unix: float = Time.get_unix_time_from_system()
	var offer_seconds: float = _ensure_turn_flow().claim_offer_timeout_seconds(now_unix)
	if offer_seconds <= 0.0:
		return
	game_manager.claim_offer_deadline_msec = Time.get_ticks_msec() + ceili(offer_seconds * 1000.0)
	var claim_id: int = int(game_manager.claim_window_id)
	var offer_timer: SceneTreeTimer = get_tree().create_timer(offer_seconds, false)
	offer_timer.timeout.connect(func ():
		if not _ensure_game_manager_bound():
			return
		if not game_manager.claim_window_active or game_manager.claim_window_id != claim_id or int(game_manager.claim_offer_peer_id) != offer_peer_id:
			return
		var timeout_result: Dictionary = _ensure_turn_flow().apply_move(0, {
			"type": "timeout_claim_offer",
			"claim_window_id": claim_id,
			"claim_offer_peer_id": offer_peer_id
		})
		_apply_turn_flow_result(timeout_result)
	)

func register_hand_reorder(peer_id: int, cards_data: Array) -> void:
	if game_manager == null:
		_bind_game_manager()
	if game_manager == null:
		_log_err("Ignoring hand reorder from %s: GameManager unavailable." % str(peer_id))
		return
	if not players.has(peer_id):
		_log_err("Ignoring hand reorder from unknown peer %s." % str(peer_id))
		return
	if not game_manager.player_hands.has(peer_id):
		_log_err("Ignoring hand reorder from peer %s: no authoritative hand." % str(peer_id))
		return

	var existing_hand: Array = game_manager.player_hands[peer_id]
	if cards_data.size() != existing_hand.size():
		_log_err("Rejecting hand reorder from peer %s: card count mismatch %d != %d." % [
			str(peer_id), cards_data.size(), existing_hand.size()
		])
		return

	var existing_counts: Dictionary = _build_signature_counts_from_cards(existing_hand)
	var incoming_cards: Array[Card] = []
	var incoming_counts: Dictionary = _build_signature_counts_from_dicts(cards_data, incoming_cards)
	if incoming_counts.is_empty() and cards_data.size() > 0:
		_log_err("Rejecting hand reorder from peer %s: malformed payload." % str(peer_id))
		return
	if not _signature_counts_equal(existing_counts, incoming_counts):
		_log_err("Rejecting hand reorder from peer %s: card identity mismatch." % str(peer_id))
		return

	game_manager.player_hands[peer_id] = incoming_cards
	_log("Applied hand reorder from peer %s." % str(peer_id))

	# Echo back authoritative order to keep client state in sync.
	var hand_data: Array = game_manager.serialize_hand_for_peer(peer_id)
	Game_State_Manager.rpc_id(peer_id, "receive_private_hand", hand_data)

func _build_signature_counts_from_cards(cards: Array) -> Dictionary:
	var counts: Dictionary = {}
	for entry in cards:
		if not (entry is Card):
			continue
		var card: Card = entry as Card
		_increment_signature_count(counts, _card_signature(card.suit, card.number, card.point_value))
	return counts

func _build_signature_counts_from_dicts(cards_data: Array, out_cards: Array[Card]) -> Dictionary:
	var counts: Dictionary = {}
	for raw in cards_data:
		if typeof(raw) != TYPE_DICTIONARY:
			return {}
		var card_dict: Dictionary = raw
		var card: Card = Card.from_dict(card_dict)
		out_cards.append(card)
		_increment_signature_count(counts, _card_signature(card.suit, card.number, card.point_value))
	return counts

func _signature_counts_equal(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for key in a.keys():
		if not b.has(key):
			return false
		if int(a[key]) != int(b[key]):
			return false
	return true

func _signature_counts_subset(subset: Dictionary, superset: Dictionary) -> bool:
	for key in subset.keys():
		var subset_value: int = int(subset.get(key, 0))
		var superset_value: int = int(superset.get(key, 0))
		if subset_value > superset_value:
			return false
	return true

func _subtract_signature_counts(source: Dictionary, to_subtract: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for key in source.keys():
		var source_value: int = int(source.get(key, 0))
		var subtract_value: int = int(to_subtract.get(key, 0))
		if subtract_value > source_value:
			return {}
		var remaining: int = source_value - subtract_value
		if remaining > 0:
			result[key] = remaining
	return result

func _increment_signature_count(counts: Dictionary, signature: String) -> void:
	var current: int = int(counts.get(signature, 0))
	counts[signature] = current + 1

func _card_signature(suit: int, number: int, point_value: int) -> String:
	return "%d|%d|%d" % [suit, number, point_value]
