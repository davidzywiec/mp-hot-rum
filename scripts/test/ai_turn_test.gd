extends SceneTree

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	await process_frame
	var game_manager: Node = get_root().get_node("GameManager")
	var game: Dictionary = _start_game(game_manager)
	var server: Node = game.server
	var ai_id: int = int(game.ai_id)
	if not _prepare_ai_turn(server, game_manager, ai_id):
		return

	for _slot in range(2):
		var result: Dictionary = server.step_ai()
		if not _expect(bool(result.get("ok", false)) and str(result.get("action", {}).get("type", "")) == "put_down", "AI stages a legal Set before discarding"):
			return
	if not _expect(game_manager.has_player_put_down(ai_id) and game_manager.get_current_player_peer_id() == ai_id, "AI completes Put Down during its turn"):
		return
	var discard: Dictionary = server.step_ai()
	if not _expect(bool(discard.get("ok", false)) and str(discard.get("action", {}).get("type", "")) == "discard_card" and game_manager.get_current_player_peer_id() == 11, "AI discards after Put Down and advances the turn"):
		return
	server.free()

	# A player may discard without putting down. The turn then belongs to
	# the next player, even if the previous player still has a valid Meld.
	game = _start_game(game_manager)
	server = game.server
	ai_id = int(game.ai_id)
	if not _prepare_ai_turn(server, game_manager, ai_id):
		return
	var hand: Array = game_manager.serialize_hand_for_peer(ai_id)
	server.register_discard_card(ai_id, hand.back())
	if not _expect(game_manager.get_current_player_peer_id() == 11, "Discard advances to the next player"):
		return
	var remaining_hand: Array = game_manager.serialize_hand_for_peer(ai_id)
	var melds_before: Array = game_manager.serialize_public_melds().duplicate(true)
	server.register_put_down(ai_id, remaining_hand.slice(0, 3))
	if not _expect(game_manager.serialize_hand_for_peer(ai_id) == remaining_hand and game_manager.serialize_public_melds() == melds_before and game_manager.get_put_down_buffer_size_for_peer(ai_id) == 0 and not game_manager.has_player_put_down(ai_id), "Put Down after discard is rejected"):
		return
	server.free()
	print("[AI_TURN_TEST][PASS]")
	quit(0)

func _start_game(game_manager: Node) -> Dictionary:
	game_manager.end_game_session()
	var server: Node = load("res://scripts/network/ServerHandler.gd").new()
	get_root().add_child(server)
	server.game_manager = game_manager
	server._ensure_turn_flow()
	server.register_player("Human", 11)
	var ai_id: int = int(server.register_add_ai_player(11, "Easy").get("peer_id", 0))
	server.start_game()
	return {"server": server, "ai_id": ai_id}

func _prepare_ai_turn(server: Node, game_manager: Node, ai_id: int) -> bool:
	if not _expect(game_manager.get_current_player_peer_id() == ai_id, "AI starts as Current Player in this roster"):
		return false
	var first: Dictionary = server.step_ai()
	if not _expect(bool(first.get("ok", false)) and game_manager.turn_pickup_completed, "AI completes a legal pickup through server action flow"):
		return false
	if game_manager.claim_window_active:
		server.register_pass_pile(11)
	game_manager.player_hands[ai_id] = [
		Card.new(Card.Suit.HEARTS, 5, 5),
		Card.new(Card.Suit.DIAMONDS, 5, 5),
		Card.new(Card.Suit.CLUBS, 5, 5),
		Card.new(Card.Suit.HEARTS, 7, 5),
		Card.new(Card.Suit.DIAMONDS, 7, 5),
		Card.new(Card.Suit.CLUBS, 7, 5),
		Card.new(Card.Suit.SPADES, 9, 5),
		Card.new(Card.Suit.DIAMONDS, 12, 5)
	]
	return true

func _expect(condition: bool, description: String) -> bool:
	if condition:
		return true
	printerr("[AI_TURN_TEST][FAIL] %s" % description)
	quit(1)
	return false
