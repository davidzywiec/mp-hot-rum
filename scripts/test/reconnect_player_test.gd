extends SceneTree

var captured_game_state: Dictionary = {}

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	await process_frame
	var server: Node = load("res://scripts/network/ServerHandler.gd").new()
	get_root().add_child(server)
	server.game_manager = get_root().get_node("GameManager")
	server.call("_ensure_turn_flow")

	var first: Dictionary = server.register_player("Alice", 11)
	var second: Dictionary = server.register_player("Bob", 22)
	if not _expect(bool(first.get("ok", false)) and bool(second.get("ok", false)), "human players can join before the Game"):
		return
	var reconnect_token: String = str(first.get("reconnect_token", ""))
	if not _expect(reconnect_token.length() >= 64, "joining human receives a high-entropy reconnect token"):
		return

	server.game_started = true
	server.roster_locked = true
	server.ai_action_delay_seconds = 0.25
	var alice: Variant = server.players[11]
	server.game_manager.load_players(server.players)
	server.game_manager.start_game()
	alice.score = 42
	var card_script: GDScript = load("res://scripts/game/classes/Card.gd")
	server.game_manager.player_hands[11] = [card_script.new(0, 5, 987654)]
	server.game_manager.player_put_down_buffer[11] = [{"private_marker": 123456}]
	var original_hand: Array = server.game_manager.player_hands[11].duplicate(true)
	var original_staged_cards: Array = server.game_manager.get_put_down_buffer_for_peer(11)
	var original_roster: Array = server.roster_order.duplicate()

	server.handle_peer_disconnected(11)
	if not _expect(server.players.has(11) and server.players[11] == alice, "disconnect retains the original Player seat"):
		return
	if not _expect(alice.ai_controlled and alice.ai_control_difficulty == "Easy", "Easy AI immediately takes control of the disconnected seat"):
		return
	if not _expect(server.roster_order == original_roster and server.game_manager.player_hands[11] == original_hand and server.game_manager.get_put_down_buffer_for_peer(11) == original_staged_cards and alice.score == 42, "takeover preserves roster order, Hand, staged Put Down state, and score"):
		return
	if not _expect(str(server.get_ai_observation(11).get("difficulty", "")) == "Easy", "the disconnected seat can use the existing Easy AI decision flow"):
		return
	if not _expect(not JSON.stringify(server.get_lobby_snapshot()).contains(reconnect_token), "public roster state does not expose the reconnect token"):
		return
	await process_frame
	if not _expect(server.ai_action_pending, "an AI action is scheduled for the disconnected Current Player"):
		return
	var hand_before_reconnect: Array = server.game_manager.serialize_hand_for_peer(11)
	var current_player_before_reconnect: int = server.game_manager.get_current_player_peer_id()
	var reconnected: Dictionary = server.register_player("Alice", 33, reconnect_token)
	if not _expect(bool(reconnected.get("ok", false)) and bool(reconnected.get("reconnected", false)), "valid token reconnects during the active Game"):
		return
	await create_timer(0.3).timeout
	if not _expect(server.game_manager.serialize_hand_for_peer(11) == hand_before_reconnect and server.game_manager.get_current_player_peer_id() == current_player_before_reconnect, "pending AI action is discarded after the human regains control"):
		return

	server.handle_peer_disconnected(33)
	server.game_manager.advance_to_next_player()
	server.register_draw_from_deck(22)
	var ai_claim: Dictionary = server.step_ai()
	var claim_action: String = str(ai_claim.get("action", {}).get("type", ""))
	if not _expect(bool(ai_claim.get("ok", false)) and int(ai_claim.get("actor_peer_id", -1)) == 11 and ["claim_pile", "pass_claim"].has(claim_action), "Easy AI handles the disconnected seat's Claim Window offer through Turn Flow"):
		return
	var hand_after_ai: Array = server.game_manager.serialize_hand_for_peer(11)
	var rotated_token: String = str(reconnected.get("reconnect_token", ""))
	reconnected = server.register_player("Alice", 44, rotated_token)
	if not _expect(bool(reconnected.get("ok", false)) and bool(reconnected.get("reconnected", false)), "valid token reconnects during the active Game"):
		return
	if not _expect(int(reconnected.get("seat_peer_id", -1)) == 11 and int(reconnected.get("connection_peer_id", -1)) == 44, "new connection reclaims the existing seat"):
		return
	if not _expect(not alice.ai_controlled and alice.connection_peer_id == 44 and not alice.is_ai, "human immediately regains control of the same seat"):
		return
	if not _expect(server.game_manager.serialize_hand_for_peer(11) == hand_after_ai, "reconnect restores the seat's current Hand after AI actions"):
		return
	if not _expect(server.seat_peer_id_for_connection(44) == 11, "new connection requests resolve to the retained Game seat"):
		return
	var game_state_manager: Node = get_root().get_node("Game_State_Manager")
	game_state_manager.game_state_updated.connect(_capture_game_state)
	server.send_reconnected_game_state(11)
	game_state_manager.game_state_updated.disconnect(_capture_game_state)
	if not _expect(server.game_manager.serialize_hand_for_peer(11) == hand_after_ai and server.game_manager.get_put_down_buffer_for_peer(11) == original_staged_cards, "reconnected seat retains only its own private Hand and staged Put Down state"):
		return
	var public_snapshot_text: String = JSON.stringify(captured_game_state)
	if not _expect(not public_snapshot_text.contains("987654") and not public_snapshot_text.contains("private_marker") and not public_snapshot_text.contains("123456"), "public Game state omits hidden Hand and staged Put Down cards"):
		return
	rotated_token = str(reconnected.get("reconnect_token", ""))
	if not _expect(rotated_token.length() >= 64 and rotated_token != reconnect_token, "successful reconnect rotates the token"):
		return
	var duplicate_registration: Dictionary = server.register_player("Alice", 44, reconnect_token)
	if not _expect(bool(duplicate_registration.get("ok", false)) and str(duplicate_registration.get("reconnect_token", "")) == rotated_token, "duplicate registration on the same connection stays idempotent"):
		return
	var invalid: Dictionary = server.register_player("Mallory", 55, reconnect_token)
	if not _expect(not bool(invalid.get("ok", true)) and server.players.size() == 2, "stale token cannot claim a seat or add a player to the active Game"):
		return
	ProjectSettings.set_setting("debug/ui_debug", true)
	server.register_debug_end_game(11)
	if not _expect(alice.reconnect_token.is_empty(), "Game End clears reconnect credentials"):
		return
	var ended_game: Dictionary = server.register_player("Alice", 66, rotated_token)
	if not _expect(not bool(ended_game.get("ok", true)), "token cannot reconnect after Game End"):
		return

	print("[RECONNECT_PLAYER_TEST][PASS]")
	quit(0)

func _expect(condition: bool, description: String) -> bool:
	if condition:
		return true
	printerr("[RECONNECT_PLAYER_TEST][FAIL] %s" % description)
	quit(1)
	return false

func _capture_game_state(state: Dictionary) -> void:
	captured_game_state = state
