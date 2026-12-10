extends Node

var host_flag : bool = false
var deck : Deck
var ruleset : Ruleset
var card_point_rules: CardPointRules = null
var player1_hand_override: Player1HandOverride = null
# Player registries
var players: Dictionary = {} # key: peer_id, value: player_data
var player_order : Array = [] # ordered list of peer_ids for turn management
var player_hands : Dictionary = {} # key: peer_id, value: Array of Cards
var current_player_index : int = 0
var current_player_peer_id : int = -1
var starting_player_index : int = 0
var round_number : int = 1
var discard_pile: Array[Card] = []
var public_card_history: Array = []
var claim_window_active: bool = false
var claim_deadline_unix: float = 0.0
var claim_offer_deadline_msec: int = 0
var claim_opened_by_peer_id: int = -1
var claim_offer_peer_id: int = -1
var claim_window_id: int = 0
var claim_eligible_peer_ids: Array = []
var claim_passed_peer_ids: Array = []
var claim_status_rows: Array = []
var claim_last_passed_peer_id: int = -1
var turn_pickup_completed: bool = false
var turn_discard_completed: bool = false
var player_put_down_status: Dictionary = {} # key: peer_id, value: bool
var player_put_down_progress: Dictionary = {} # key: peer_id, value: put-down progress dict
var player_put_down_buffer: Dictionary = {} # key: peer_id, value: Array[Dictionary] (staged meld cards this turn)
var player_put_down_group_buffer: Dictionary = {} # key: peer_id, value: Array[Dictionary] (staged meld groups)
var player_committed_melds: Dictionary = {} # key: peer_id, value: Array[Dictionary] (melds visible to all)
var next_meld_id: int = 1
var public_melds_data: Array = [] # client-side snapshot cache
var current_round_requirement_data: Dictionary = {}
var round_requirements_data: Array = []
var private_put_down_buffer_data: Array = [] # client-only staged put-down cards for local player
var score_sheet_data: Array = [] # Array[Dictionary] with per-round scores
var latest_round_score_data: Dictionary = {}
var round_summary_pending: bool = false
var pending_round_summary_data: Dictionary = {}
var round_summary_continue_peer_ids: Array = []
var game_over: bool = false
var winning_peer_ids: Array = []

const GAME_LOG_SETTING_PATH: String = "debug/game_logs"
const SNAPSHOT_LOG_SETTING_PATH: String = "debug/snapshot_logs"
const DEFAULT_CARD_POINT_RULES_PATH: String = "res://data/scoring/default_card_point_rules.tres"
const DEFAULT_PLAYER1_HAND_OVERRIDE_PATH: String = "res://data/debug/default_player1_hand_override.tres"
const TURN_DEBUG: bool = true
const CLIENT_STATE_BIND_MAX_ATTEMPTS: int = 120
const CLAIM_STATUS_PASSED: String = "Passed"
const CLAIM_STATUS_AUTO_PASSED: String = "Auto Passed"
const CLAIM_STATUS_CLAIMED: String = "Claimed"
const CLAIM_STATUS_PENDING: String = "Pending"
const CLAIM_STATUS_OFFERED: String = "Offered"

var _client_state_bind_attempts: int = 0

func _log_game(msg: String) -> void:
	if not ProjectSettings.get_setting(GAME_LOG_SETTING_PATH, true):
		return
	print(msg)

func _is_server_authority() -> bool:
	return multiplayer.is_server() or OS.has_feature("server")

func _ready() -> void:
	# Always try to bind snapshot updates; apply_game_state itself enforces authority checks.
	call_deferred("_ensure_client_state_binding")

# Load ruleset from file
func start_game(ruleset_path : String = "res://data/rulesets/default_ruleset.json") -> void:
	if not _is_server_authority():
		return
	var ruleset_loader: RulesetLoader = RulesetLoader.new()
	var loaded_ruleset: Ruleset = ruleset_loader.load_ruleset(ruleset_path)
	if loaded_ruleset != null:
		ruleset = loaded_ruleset
		round_requirements_data = serialize_round_requirements()
		_reset_scoring_state()
		_load_card_point_rules()
		_load_player1_hand_override()
		_apply_debug_start_round()
		create_deck(players.size())
		deal_hand(round_number)
		initialize_discard_pile()
		reset_round_put_down_status()
		current_round_requirement_data = serialize_current_round_requirement()
		SignalManager.round_updated.emit(round_number, get_player_name(starting_player_index))
	else:
		printerr("Error loading ruleset: %s" % ruleset_loader.last_error)

func end_game_session() -> void:
	if not _is_server_authority():
		return
	ruleset = null
	deck = null
	player1_hand_override = null
	players.clear()
	player_order.clear()
	player_hands.clear()
	discard_pile.clear()
	public_card_history.clear()
	clear_claim_window()
	clear_claim_status_rows()
	current_player_index = 0
	current_player_peer_id = -1
	starting_player_index = 0
	round_number = 1
	reset_turn_pickup_completed()
	reset_round_put_down_status()
	current_round_requirement_data.clear()
	round_requirements_data.clear()
	private_put_down_buffer_data.clear()
	_reset_scoring_state()

# Create deck for the players based on player count
func create_deck(players: int) -> void:
	if not _is_server_authority():
		return
	deck = Deck.new(players, card_point_rules)
	_log_game("Deck created for %d players." % players)

# Create hand for each player based on the hand count for that round
func deal_hand(round: int) -> void:
	if not _is_server_authority():
		return
	if deck == null:
		return
	player_hands.clear()
	var deal_count: int = _deal_count_for_round(round)
	if deal_count <= 0:
		deal_count = 7
	for pid in players.keys():
		var dealt_cards: Array[Card] = deck.deal_hand(deal_count)
		dealt_cards.sort_custom(func(a: Card, b: Card) -> bool:
			if a == null:
				return false
			if b == null:
				return true
			if a.number == b.number:
				return int(a.suit) < int(b.suit)
			return a.number < b.number
		)
		player_hands[pid] = dealt_cards
		_log_game("Dealt hand to peer %s with %d cards." % [str(pid), player_hands[pid].size()])

	_apply_debug_player1_hand_override()
	_log_game("Dealt %d cards to %d players." % [deal_count, players.size()])

func reset_hands() -> void:
	if not _is_server_authority():
		return
	player_hands.clear()

func initialize_discard_pile() -> void:
	if not _is_server_authority():
		return
	discard_pile.clear()
	public_card_history.clear()
	clear_claim_window()
	clear_claim_status_rows()
	if deck == null:
		return
	var top_card: Card = deck.draw_card()
	if top_card != null:
		discard_pile.append(top_card)
		public_card_history.append({"event": "initial_discard", "card": top_card.to_dict(), "peer_id": -1})
	else:
		replenish_deck_if_empty()

func get_discard_top_card() -> Card:
	if discard_pile.is_empty():
		return null
	return discard_pile[discard_pile.size() - 1]

func replenish_deck_if_empty() -> bool:
	if not _is_server_authority() or deck == null or not deck.cards.is_empty():
		return false
	deck.build_deck()
	deck.build_deck()
	deck.shuffle()
	var seeded_discard: bool = discard_pile.is_empty()
	if seeded_discard:
		var first_card: Card = deck.draw_card()
		discard_pile.append(first_card)
		public_card_history.append({"event": "replenish_discard", "card": first_card.to_dict(), "peer_id": -1})
	_log_game("Deck was empty; added two shuffled decks%s." % (" and seeded Discard" if seeded_discard else ""))
	return true

func draw_card_from_deck_for_peer(peer_id: int) -> Card:
	if not _is_server_authority():
		return null
	if deck == null:
		return null
	var drawn_card: Card = deck.draw_card()
	if drawn_card == null:
		return null
	if not player_hands.has(peer_id):
		player_hands[peer_id] = []
	var hand_cards: Array = player_hands[peer_id]
	hand_cards.append(drawn_card)
	player_hands[peer_id] = hand_cards
	return drawn_card

func take_discard_top_for_peer(peer_id: int) -> Card:
	if not _is_server_authority():
		return null
	if discard_pile.is_empty():
		return null
	var taken_card: Card = discard_pile.pop_back()
	public_card_history.append({"event": "claim" if peer_id != get_current_player_peer_id() else "take_discard", "card": taken_card.to_dict(), "peer_id": peer_id})
	if not player_hands.has(peer_id):
		player_hands[peer_id] = []
	var hand_cards: Array = player_hands[peer_id]
	hand_cards.append(taken_card)
	player_hands[peer_id] = hand_cards
	return taken_card

func discard_card_from_peer(peer_id: int, card_data: Dictionary) -> Card:
	if not _is_server_authority():
		return null
	if card_data.is_empty():
		return null
	var hand_key: Variant = _resolve_hand_key_for_peer(peer_id)
	if hand_key == null:
		return null
	if not player_hands.has(hand_key):
		return null
	var hand_cards: Array = player_hands[hand_key]
	var target_signature: String = _card_signature_from_dict(card_data)
	if target_signature.is_empty():
		return null
	for i in range(hand_cards.size()):
		var hand_entry: Variant = hand_cards[i]
		if not (hand_entry is Card):
			continue
		var hand_card: Card = hand_entry as Card
		if _card_signature_for_card(hand_card) != target_signature:
			continue
		hand_cards.remove_at(i)
		player_hands[hand_key] = hand_cards
		discard_pile.append(hand_card)
		public_card_history.append({"event": "discard", "card": hand_card.to_dict(), "peer_id": peer_id})
		return hand_card
	return null

func remove_cards_from_peer_hand(peer_id: int, cards_data: Array) -> Array[Card]:
	if not _is_server_authority():
		return []
	if cards_data.is_empty():
		return []
	var hand_key: Variant = _resolve_hand_key_for_peer(peer_id)
	if hand_key == null:
		return []
	if not player_hands.has(hand_key):
		return []
	var source_hand: Array = player_hands[hand_key]
	var working_hand: Array = source_hand.duplicate()
	var removed_cards: Array[Card] = []
	for raw in cards_data:
		if typeof(raw) != TYPE_DICTIONARY:
			return []
		var card_dict: Dictionary = raw
		var target_signature: String = _card_signature_from_dict(card_dict)
		if target_signature.is_empty():
			return []
		var removed_index: int = -1
		for i in range(working_hand.size()):
			var hand_entry: Variant = working_hand[i]
			if not (hand_entry is Card):
				continue
			var hand_card: Card = hand_entry as Card
			if _card_signature_for_card(hand_card) != target_signature:
				continue
			removed_cards.append(hand_card)
			removed_index = i
			break
		if removed_index == -1:
			return []
		working_hand.remove_at(removed_index)
	player_hands[hand_key] = working_hand
	return removed_cards

func get_hand_size_for_peer(peer_id: int) -> int:
	var hand_key: Variant = _resolve_hand_key_for_peer(peer_id)
	if hand_key == null:
		return 0
	if not player_hands.has(hand_key):
		return 0
	var hand_cards: Array = player_hands[hand_key]
	return hand_cards.size()

func get_hand_cards_for_peer(peer_id: int) -> Array[Card]:
	var result: Array[Card] = []
	var hand_key: Variant = _resolve_hand_key_for_peer(peer_id)
	if hand_key == null:
		return result
	if not player_hands.has(hand_key):
		return result
	var hand_cards: Array = player_hands[hand_key]
	for entry in hand_cards:
		if entry is Card:
			result.append(entry as Card)
	return result

func get_current_round_requirement() -> RoundRequirement:
	if ruleset == null:
		return null
	var round_req: Variant = ruleset.get_round(round_number)
	if round_req is RoundRequirement:
		return round_req as RoundRequirement
	return null

func serialize_current_round_requirement() -> Dictionary:
	var requirement: RoundRequirement = get_current_round_requirement()
	if requirement == null:
		return {}
	return _serialize_round_requirement(requirement)

func _serialize_round_requirement(requirement: RoundRequirement) -> Dictionary:
	return {
		"round": int(requirement.game_round),
		"deal_count": int(requirement.deal_count),
		"sets_of_3": int(requirement.sets_of_3),
		"runs_of_4": int(requirement.runs_of_4),
		"runs_of_7": int(requirement.runs_of_7),
		"all_cards": bool(requirement.all_cards)
	}

func serialize_round_requirements() -> Array:
	var serialized: Array = []
	if ruleset == null:
		return round_requirements_data.duplicate(true)
	for raw_requirement in ruleset.round_requirements:
		if not raw_requirement is RoundRequirement:
			continue
		var requirement: RoundRequirement = raw_requirement as RoundRequirement
		serialized.append(_serialize_round_requirement(requirement))
	return serialized

func get_current_round_requirement_dict() -> Dictionary:
	if not current_round_requirement_data.is_empty():
		return current_round_requirement_data
	return serialize_current_round_requirement()

func get_max_rounds() -> int:
	if ruleset == null:
		return 1
	var max_rounds: int = int(ruleset.max_rounds)
	if max_rounds <= 0:
		return 1
	return max_rounds

func get_score_sheet_data() -> Array:
	return score_sheet_data.duplicate(true)

func get_latest_round_score_data() -> Dictionary:
	return latest_round_score_data.duplicate(true)

func get_winning_peer_ids() -> Array:
	return winning_peer_ids.duplicate()

func get_player_name_for_peer(peer_id: int) -> String:
	if players.has(peer_id):
		var player_data: Variant = players[peer_id]
		if player_data is Player:
			return _display_player_name(player_data as Player)
		if typeof(player_data) == TYPE_DICTIONARY and player_data.has("name"):
			return _display_player_name_from_dict(player_data)
	return "Player %s" % str(peer_id)

func _display_player_name(player: Player) -> String:
	return player.get_display_name()

func _display_player_name_from_dict(player: Dictionary) -> String:
	var name: String = str(player.get("name", "unknown"))
	return Player.get_display_name_for_state(name, bool(player.get("ai_controlled", false)))

func complete_current_round(finishing_peer_id: int) -> Dictionary:
	if not _is_server_authority():
		return {}
	var completed_round: int = round_number
	var round_score: Dictionary = apply_round_scoring(finishing_peer_id)
	var max_rounds: int = get_max_rounds()
	var is_final_round: bool = completed_round >= max_rounds
	if is_final_round:
		game_over = true
		winning_peer_ids = _calculate_winner_peer_ids()
		round_summary_pending = false
		pending_round_summary_data.clear()
		round_summary_continue_peer_ids.clear()
		clear_claim_window()
		reset_turn_pickup_completed()
		current_player_peer_id = -1
	else:
		game_over = false
		winning_peer_ids.clear()
		round_summary_pending = true
		pending_round_summary_data = round_score.duplicate(true)
		round_summary_continue_peer_ids.clear()
		clear_claim_window()
		reset_turn_pickup_completed()
		current_player_peer_id = -1
	return {
		"completed_round": completed_round,
		"max_rounds": max_rounds,
		"round_score": round_score.duplicate(true),
		"game_over": game_over,
		"winner_peer_ids": winning_peer_ids.duplicate()
	}

func advance_to_pending_next_round() -> bool:
	if not _is_server_authority():
		return false
	if not round_summary_pending:
		return false
	if game_over:
		return false
	round_summary_pending = false
	pending_round_summary_data.clear()
	round_summary_continue_peer_ids.clear()
	advance_to_next_round()
	return true

func force_end_game(finishing_peer_id: int = -1, apply_current_round_scoring: bool = true) -> Dictionary:
	if not _is_server_authority():
		return {}
	if game_over:
		return {
			"completed_round": round_number,
			"max_rounds": get_max_rounds(),
			"round_score": latest_round_score_data.duplicate(true),
			"game_over": true,
			"winner_peer_ids": winning_peer_ids.duplicate()
		}
	var round_score: Dictionary = {}
	if apply_current_round_scoring:
		round_score = apply_round_scoring(finishing_peer_id)
	game_over = true
	winning_peer_ids = _calculate_winner_peer_ids()
	round_summary_pending = false
	pending_round_summary_data.clear()
	round_summary_continue_peer_ids.clear()
	clear_claim_window()
	reset_turn_pickup_completed()
	current_player_peer_id = -1
	return {
		"completed_round": round_number,
		"max_rounds": get_max_rounds(),
		"round_score": round_score.duplicate(true),
		"game_over": true,
		"winner_peer_ids": winning_peer_ids.duplicate()
	}

func apply_round_scoring(finishing_peer_id: int) -> Dictionary:
	if not _is_server_authority():
		return {}
	var round_rows: Array = []
	var peer_ids: Array = players.keys()
	peer_ids.sort()
	for raw_peer_id in peer_ids:
		var peer_id: int = int(raw_peer_id)
		var round_points: int = _round_points_for_peer(peer_id)
		_add_points_to_player(peer_id, round_points)
		round_rows.append({
			"peer_id": peer_id,
			"name": get_player_name_for_peer(peer_id),
			"round_points": round_points,
			"total_points": _score_for_peer(peer_id)
		})
	var round_summary: Dictionary = {
		"round": round_number,
		"finishing_peer_id": finishing_peer_id,
		"rows": round_rows
	}
	score_sheet_data.append(round_summary.duplicate(true))
	latest_round_score_data = round_summary.duplicate(true)
	return round_summary

func open_claim_window(opened_by_peer_id: int, duration_seconds: int) -> int:
	if not _is_server_authority():
		return -1
	var top_card: Card = get_discard_top_card()
	if top_card == null:
		return -1
	claim_window_id += 1
	claim_window_active = true
	claim_opened_by_peer_id = opened_by_peer_id
	claim_deadline_unix = Time.get_unix_time_from_system() + maxi(1, duration_seconds)
	claim_last_passed_peer_id = -1
	return claim_window_id

func get_claim_offer_seconds_remaining() -> float:
	return maxf(0.0, float(claim_offer_deadline_msec - Time.get_ticks_msec()) / 1000.0)

func _sync_claim_offer_timing(seconds_remaining: float, same_offer: bool) -> void:
	if not claim_window_active or seconds_remaining <= 0.0:
		claim_offer_deadline_msec = 0
		return
	# Count down from the server's remaining time without comparing machine clocks.
	var received_deadline: int = Time.get_ticks_msec() + ceili(seconds_remaining * 1000.0)
	if same_offer and claim_offer_deadline_msec > 0:
		received_deadline = mini(received_deadline, claim_offer_deadline_msec)
	claim_offer_deadline_msec = received_deadline

func clear_claim_window() -> void:
	claim_window_active = false
	claim_deadline_unix = 0.0
	claim_offer_deadline_msec = 0
	claim_opened_by_peer_id = -1
	claim_offer_peer_id = -1
	claim_eligible_peer_ids.clear()
	claim_passed_peer_ids.clear()

func clear_claim_status_rows() -> void:
	claim_status_rows.clear()

func update_claim_status_rows(eligible_peer_ids: Array, passed_peer_ids: Array, auto_passed_peer_id: int = -1, claimant_peer_id: int = -1, force_pass_pending: bool = false) -> void:
	claim_status_rows.clear()
	var sorted_peer_ids: Array = []
	for raw_peer_id in players.keys():
		sorted_peer_ids.append(int(raw_peer_id))
	sorted_peer_ids.sort()
	for raw_peer_id in sorted_peer_ids:
		var peer_id: int = int(raw_peer_id)
		var status: String = CLAIM_STATUS_PASSED
		if eligible_peer_ids.has(peer_id):
			if passed_peer_ids.has(peer_id) or force_pass_pending:
				status = CLAIM_STATUS_PASSED
			else:
				status = CLAIM_STATUS_PENDING
				if peer_id == claim_offer_peer_id:
					status = CLAIM_STATUS_OFFERED
		if peer_id == auto_passed_peer_id:
			status = CLAIM_STATUS_AUTO_PASSED
		if peer_id == claimant_peer_id:
			status = CLAIM_STATUS_CLAIMED
		claim_status_rows.append({
			"peer_id": peer_id,
			"name": get_player_name_for_peer(peer_id),
			"status": status
		})

func mark_turn_pickup_completed() -> void:
	if not _is_server_authority():
		return
	turn_pickup_completed = true
	turn_discard_completed = false

func mark_turn_discard_completed() -> void:
	if not _is_server_authority():
		return
	turn_discard_completed = true

func reset_turn_pickup_completed() -> void:
	turn_pickup_completed = false
	turn_discard_completed = false

func reset_round_put_down_status() -> void:
	player_put_down_status.clear()
	player_put_down_progress.clear()
	player_put_down_buffer.clear()
	player_put_down_group_buffer.clear()
	player_committed_melds.clear()
	public_melds_data.clear()
	next_meld_id = 1
	for pid in players.keys():
		player_put_down_status[pid] = false
		player_put_down_progress[pid] = _build_default_put_down_progress()
		player_put_down_buffer[pid] = []
		player_put_down_group_buffer[pid] = []
		player_committed_melds[pid] = []

func has_player_put_down(peer_id: int) -> bool:
	if player_put_down_status.has(peer_id):
		return bool(player_put_down_status[peer_id])
	for key in player_put_down_status.keys():
		if int(key) == int(peer_id):
			return bool(player_put_down_status[key])
	return false

func set_player_put_down(peer_id: int, did_put_down: bool) -> void:
	if not _is_server_authority():
		return
	player_put_down_status[peer_id] = did_put_down

func get_put_down_player_ids() -> Array:
	var result: Array = []
	for key in player_put_down_status.keys():
		if bool(player_put_down_status[key]):
			result.append(int(key))
	result.sort()
	return result

func get_put_down_progress_for_peer(peer_id: int) -> Dictionary:
	if player_put_down_progress.has(peer_id):
		return _normalize_put_down_progress(player_put_down_progress[peer_id])
	for key in player_put_down_progress.keys():
		if int(key) == int(peer_id):
			return _normalize_put_down_progress(player_put_down_progress[key])
	return _build_default_put_down_progress()

func get_put_down_progress_snapshot() -> Dictionary:
	var snapshot: Dictionary = {}
	for key in player_put_down_progress.keys():
		var peer_id: int = int(key)
		snapshot[str(peer_id)] = _normalize_put_down_progress(player_put_down_progress[key])
	return snapshot

func get_put_down_buffer_for_peer(peer_id: int) -> Array:
	if player_put_down_buffer.has(peer_id):
		var staged_cards: Variant = player_put_down_buffer[peer_id]
		if typeof(staged_cards) == TYPE_ARRAY:
			return (staged_cards as Array).duplicate(true)
	for key in player_put_down_buffer.keys():
		if int(key) == int(peer_id):
			var staged_cards: Variant = player_put_down_buffer[key]
			if typeof(staged_cards) == TYPE_ARRAY:
				return (staged_cards as Array).duplicate(true)
	return []

func get_put_down_buffer_size_for_peer(peer_id: int) -> int:
	return get_put_down_buffer_for_peer(peer_id).size()

func append_put_down_buffer_for_peer(peer_id: int, cards_data: Array) -> void:
	if not _is_server_authority():
		return
	var staged_cards: Array = get_put_down_buffer_for_peer(peer_id)
	for card_data in cards_data:
		if typeof(card_data) != TYPE_DICTIONARY:
			continue
		staged_cards.append((card_data as Dictionary).duplicate(true))
	player_put_down_buffer[peer_id] = staged_cards

func get_put_down_group_buffer_for_peer(peer_id: int) -> Array:
	if player_put_down_group_buffer.has(peer_id):
		var staged_groups: Variant = player_put_down_group_buffer[peer_id]
		if typeof(staged_groups) == TYPE_ARRAY:
			return (staged_groups as Array).duplicate(true)
	for key in player_put_down_group_buffer.keys():
		if int(key) == int(peer_id):
			var staged_groups: Variant = player_put_down_group_buffer[key]
			if typeof(staged_groups) == TYPE_ARRAY:
				return (staged_groups as Array).duplicate(true)
	return []

func append_put_down_group_buffer_for_peer(peer_id: int, group_type: String, set_number: int, run_suit: int, cards_data: Array) -> void:
	if not _is_server_authority():
		return
	var staged_groups: Array = get_put_down_group_buffer_for_peer(peer_id)
	var cards_copy: Array = []
	for raw in cards_data:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		cards_copy.append((raw as Dictionary).duplicate(true))
	var group_data: Dictionary = {
		"group_type": group_type,
		"set_number": set_number,
		"run_suit": run_suit,
		"cards_data": cards_copy
	}
	staged_groups.append(group_data)
	player_put_down_group_buffer[peer_id] = staged_groups

func clear_put_down_group_buffer_for_peer(peer_id: int) -> void:
	if not _is_server_authority():
		return
	player_put_down_group_buffer[peer_id] = []

func clear_put_down_buffer_for_peer(peer_id: int) -> void:
	if not _is_server_authority():
		return
	player_put_down_buffer[peer_id] = []

func reset_put_down_progress_for_peer(peer_id: int) -> void:
	if not _is_server_authority():
		return
	player_put_down_status[peer_id] = false
	player_put_down_progress[peer_id] = _build_default_put_down_progress()
	player_put_down_buffer[peer_id] = []
	player_put_down_group_buffer[peer_id] = []

func commit_staged_put_down_groups_for_peer(peer_id: int) -> int:
	if not _is_server_authority():
		return 0
	var staged_groups: Array = get_put_down_group_buffer_for_peer(peer_id)
	if staged_groups.is_empty():
		return 0
	var owner_melds: Array = []
	if player_committed_melds.has(peer_id):
		var existing_melds: Variant = player_committed_melds[peer_id]
		if typeof(existing_melds) == TYPE_ARRAY:
			owner_melds = (existing_melds as Array).duplicate(true)
	var committed_count: int = 0
	for raw_group in staged_groups:
		if typeof(raw_group) != TYPE_DICTIONARY:
			continue
		var staged_group: Dictionary = raw_group
		var cards_data_variant: Variant = staged_group.get("cards_data", [])
		if typeof(cards_data_variant) != TYPE_ARRAY:
			continue
		var cards_data: Array = cards_data_variant
		if cards_data.is_empty():
			continue
		var meld_data: Dictionary = staged_group.duplicate(true)
		meld_data["meld_id"] = next_meld_id
		meld_data["owner_peer_id"] = peer_id
		next_meld_id += 1
		owner_melds.append(meld_data)
		for raw_card in cards_data:
			public_card_history.append({"event": "meld_play", "card": raw_card, "peer_id": peer_id})
		committed_count += 1
	player_committed_melds[peer_id] = owner_melds
	clear_put_down_group_buffer_for_peer(peer_id)
	return committed_count

func get_committed_meld_by_id(meld_id: int) -> Dictionary:
	for owner_key in player_committed_melds.keys():
		var melds_variant: Variant = player_committed_melds[owner_key]
		if typeof(melds_variant) != TYPE_ARRAY:
			continue
		var melds: Array = melds_variant
		for raw_meld in melds:
			if typeof(raw_meld) != TYPE_DICTIONARY:
				continue
			var meld_data: Dictionary = raw_meld
			if int(meld_data.get("meld_id", -1)) != meld_id:
				continue
			var copy: Dictionary = meld_data.duplicate(true)
			copy["owner_peer_id"] = int(copy.get("owner_peer_id", int(owner_key)))
			return copy
	return {}

func add_card_to_committed_meld(meld_id: int, card_data: Dictionary, actor_peer_id: int) -> bool:
	if not _is_server_authority():
		return false
	if card_data.is_empty():
		return false
	for owner_key in player_committed_melds.keys():
		var melds_variant: Variant = player_committed_melds[owner_key]
		if typeof(melds_variant) != TYPE_ARRAY:
			continue
		var melds: Array = melds_variant
		for i in range(melds.size()):
			var raw_meld: Variant = melds[i]
			if typeof(raw_meld) != TYPE_DICTIONARY:
				continue
			var meld_data: Dictionary = raw_meld
			if int(meld_data.get("meld_id", -1)) != meld_id:
				continue
			var cards_data_variant: Variant = meld_data.get("cards_data", [])
			if typeof(cards_data_variant) != TYPE_ARRAY:
				return false
			var cards_data: Array = cards_data_variant
			cards_data.append(card_data.duplicate(true))
			meld_data["cards_data"] = cards_data
			melds[i] = meld_data
			player_committed_melds[owner_key] = melds
			public_card_history.append({"event": "meld_play", "card": card_data.duplicate(true), "peer_id": actor_peer_id})
			return true
	return false

func serialize_public_melds() -> Array:
	var result: Array = []
	for owner_key in player_committed_melds.keys():
		var melds_variant: Variant = player_committed_melds[owner_key]
		if typeof(melds_variant) != TYPE_ARRAY:
			continue
		var melds: Array = melds_variant
		for raw_meld in melds:
			if typeof(raw_meld) != TYPE_DICTIONARY:
				continue
			var meld_data: Dictionary = (raw_meld as Dictionary).duplicate(true)
			meld_data["owner_peer_id"] = int(meld_data.get("owner_peer_id", int(owner_key)))
			result.append(meld_data)
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("meld_id", 0)) < int(b.get("meld_id", 0))
	)
	return result

func get_public_melds() -> Array:
	if _is_server_authority():
		return serialize_public_melds()
	return public_melds_data.duplicate(true)

func record_put_down_group(peer_id: int, group_type: String, set_number: int = -1, run_suit: int = -1) -> Dictionary:
	if not _is_server_authority():
		return {}
	var progress: Dictionary = get_put_down_progress_for_peer(peer_id)
	match group_type:
		PutDownValidator.GROUP_SET_3:
			progress["sets_done"] = int(progress.get("sets_done", 0)) + 1
			var set_numbers: Array[int] = _to_int_array(progress.get("set_numbers", []))
			if set_number >= 0 and not set_numbers.has(set_number):
				set_numbers.append(set_number)
			progress["set_numbers"] = set_numbers
		PutDownValidator.GROUP_RUN_4:
			progress["runs4_done"] = int(progress.get("runs4_done", 0)) + 1
			var run_suits4: Array[int] = _to_int_array(progress.get("run_suits", []))
			if run_suit >= 0 and not run_suits4.has(run_suit):
				run_suits4.append(run_suit)
			progress["run_suits"] = run_suits4
			var run4_suits: Array[int] = _to_int_array(progress.get("run4_suits", []))
			if run_suit >= 0 and not run4_suits.has(run_suit):
				run4_suits.append(run_suit)
			progress["run4_suits"] = run4_suits
		PutDownValidator.GROUP_RUN_7:
			progress["runs7_done"] = int(progress.get("runs7_done", 0)) + 1
			var run_suits7: Array[int] = _to_int_array(progress.get("run_suits", []))
			if run_suit >= 0 and not run_suits7.has(run_suit):
				run_suits7.append(run_suit)
			progress["run_suits"] = run_suits7
			var run7_suits: Array[int] = _to_int_array(progress.get("run7_suits", []))
			if run_suit >= 0 and not run7_suits.has(run_suit):
				run7_suits.append(run_suit)
			progress["run7_suits"] = run7_suits
		_:
			return _normalize_put_down_progress(progress)
	player_put_down_progress[peer_id] = _normalize_put_down_progress(progress)
	return player_put_down_progress[peer_id]

func evaluate_player_put_down_complete(peer_id: int) -> bool:
	var requirement: RoundRequirement = get_current_round_requirement()
	if requirement == null:
		return false
	var progress: Dictionary = get_put_down_progress_for_peer(peer_id)
	var sets_done: int = int(progress.get("sets_done", 0))
	var runs4_done: int = int(progress.get("runs4_done", 0))
	var runs7_done: int = int(progress.get("runs7_done", 0))
	if sets_done < int(requirement.sets_of_3):
		return false
	if runs4_done < int(requirement.runs_of_4):
		return false
	if runs7_done < int(requirement.runs_of_7):
		return false
	if bool(requirement.all_cards):
		if get_put_down_buffer_size_for_peer(peer_id) != get_hand_size_for_peer(peer_id):
			return false
	return true

func staged_put_down_is_complete_for_peer(peer_id: int) -> bool:
	if not evaluate_player_put_down_complete(peer_id):
		return false
	return true

func serialize_discard_top() -> Dictionary:
	var top_card: Card = get_discard_top_card()
	if top_card == null:
		return {}
	return top_card.to_dict()

func serialize_claim_card() -> Dictionary:
	var top_card: Card = get_discard_top_card()
	if top_card == null:
		return {}
	return top_card.to_dict()

func get_player_name(index: int) -> String:
	if player_order.is_empty():
		return "unknown"

	var safe_index: int = clampi(index, 0, player_order.size() - 1)
	var player_entry: Variant = player_order[safe_index]
	var peer_id: int = _extract_peer_id_from_player_entry(player_entry)
	if peer_id == -1:
		return "unknown"

	if players.has(peer_id):
		var player_data: Variant = players[peer_id]
		if player_data is Player:
			return _display_player_name(player_data as Player)
		if typeof(player_data) == TYPE_DICTIONARY and player_data.has("name"):
			return _display_player_name_from_dict(player_data)
	return "unknown"

func get_current_player_peer_id() -> int:
	if game_over:
		return -1
	if current_player_peer_id != -1:
		return current_player_peer_id
	if player_order.is_empty():
		return -1
	var safe_index: int = clampi(current_player_index, 0, player_order.size() - 1)
	var player_entry: Variant = player_order[safe_index]
	current_player_peer_id = _extract_peer_id_from_player_entry(player_entry)
	return current_player_peer_id

func load_players(player_data: Dictionary) -> void:
	if not _is_server_authority():
		return
	players = player_data
	_rebuild_player_order()
	_sync_put_down_status_for_players()
	for x in players.keys():
		_log_game("GameManager loaded player: %s" % players[x].name)

func _rebuild_player_order() -> void:
	player_order = []
	var ids: Array = players.keys()
	ids.sort()
	for pid in ids:
		player_order.append(players[pid])
	_refresh_current_player_peer_id()

func _deal_count_for_round(round: int) -> int:
	if ruleset == null:
		return 7
	var req: Variant = ruleset.get_round(round)
	if req == null:
		return 7
	var count: int = int(req.deal_count)
	if count <= 0:
		return 7
	return count

func _apply_debug_start_round() -> void:
	var configured_round: int = int(ProjectSettings.get_setting("debug/start_round", 1))
	var max_rounds: int = 1
	if ruleset != null:
		max_rounds = int(ruleset.max_rounds)
	if max_rounds <= 0:
		max_rounds = 1
	round_number = clamp(configured_round, 1, max_rounds)
	current_player_index = 0
	starting_player_index = 0
	reset_turn_pickup_completed()
	_refresh_current_player_peer_id()
	_log_game("Starting game at round %d (debug/start_round=%d)." % [round_number, configured_round])

func increment_starting_player() -> void:
	if not _is_server_authority():
		return
	if player_order.is_empty():
		return
	starting_player_index = (starting_player_index + 1) % player_order.size()
	current_player_index = starting_player_index
	reset_turn_pickup_completed()
	_refresh_current_player_peer_id()
	_log_game("Starting player changed to index %d (%s)" % [starting_player_index, get_player_name(starting_player_index)])

func advance_to_next_player() -> void:
	if not _is_server_authority():
		return
	if player_order.is_empty():
		return
	current_player_index = (current_player_index + 1) % player_order.size()
	reset_turn_pickup_completed()
	_refresh_current_player_peer_id()
	replenish_deck_if_empty()
	_log_game("Current player advanced to index %d (%s)" % [current_player_index, get_player_name(current_player_index)])

func advance_to_next_round() -> void:
	if not _is_server_authority():
		return
	if player_order.is_empty():
		return
	if game_over:
		return
	round_number += 1
	increment_starting_player()
	current_player_index = starting_player_index
	_refresh_current_player_peer_id()
	_log_game("Advancing to round %d" % round_number)
	SignalManager.round_updated.emit(round_number, get_player_name(current_player_index))
	reset_hands()
	deal_hand(round_number)
	initialize_discard_pile()
	reset_round_put_down_status()
	current_round_requirement_data = serialize_current_round_requirement()

# Client-only: apply authoritative snapshot from server.
func apply_game_state(state: Dictionary) -> void:
	if _is_server_authority():
		return
	if not state.has("players"):
		return
	var players_array: Array = state.get("players", [])
	var order_ids: Array = state.get("player_order_ids", [])
	var new_players: Dictionary = {}
	for p in players_array:
		if typeof(p) != TYPE_DICTIONARY:
			continue
		var player: Player = Player.new()
		player.peer_id = int(p.get("peer_id", -1))
		player.name = p.get("name", "")
		player.ready = p.get("ready", false)
		player.is_ai = bool(p.get("is_ai", false))
		player.difficulty = str(p.get("difficulty", ""))
		player.is_connected = bool(p.get("is_connected", true))
		player.ai_controlled = bool(p.get("ai_controlled", false))
		if player.ai_controlled:
			player.ai_control_difficulty = player.difficulty
		player.current_phase = p.get("current_phase", 1)
		player.score = p.get("score", 0)
		if player.peer_id == -1:
			continue
		new_players[player.peer_id] = player
	players = new_players
	player_order = []
	if order_ids.size() > 0:
		for pid_raw in order_ids:
			var pid: int = int(pid_raw)
			if players.has(pid):
				player_order.append(players[pid])
	# Fallback if order list was missing or had type mismatches.
	if player_order.is_empty():
		for p in players.values():
			player_order.append(p)
		player_order.sort_custom(func(a: Player, b: Player) -> bool:
			return a.peer_id < b.peer_id
		)
	round_number = int(state.get("round_number", round_number))
	current_player_index = int(state.get("current_player_index", current_player_index))
	current_player_peer_id = int(state.get("current_player_peer_id", -1))
	starting_player_index = int(state.get("starting_player_index", starting_player_index))
	claim_window_active = bool(state.get("claim_window_active", false))
	var next_claim_window_id: int = int(state.get("claim_window_id", claim_window_id))
	var next_offer_peer_id: int = int(state.get("claim_offer_peer_id", -1))
	var same_offer: bool = next_claim_window_id == claim_window_id and next_offer_peer_id == claim_offer_peer_id
	claim_window_id = next_claim_window_id
	claim_deadline_unix = float(state.get("claim_deadline_unix", 0.0))
	_sync_claim_offer_timing(float(state.get("claim_offer_seconds_remaining", 0.0)), same_offer)
	claim_opened_by_peer_id = int(state.get("claim_opened_by_peer_id", -1))
	claim_offer_peer_id = next_offer_peer_id
	claim_eligible_peer_ids.clear()
	for raw_peer_id in state.get("claim_eligible_peer_ids", []):
		claim_eligible_peer_ids.append(int(raw_peer_id))
	claim_passed_peer_ids.clear()
	for raw_peer_id in state.get("claim_passed_peer_ids", []):
		claim_passed_peer_ids.append(int(raw_peer_id))
	claim_last_passed_peer_id = int(state.get("claim_last_passed_peer_id", -1))
	claim_status_rows.clear()
	for raw_row in state.get("claim_status_rows", []):
		if typeof(raw_row) != TYPE_DICTIONARY:
			continue
		var row: Dictionary = raw_row
		claim_status_rows.append({
			"peer_id": int(row.get("peer_id", -1)),
			"name": str(row.get("name", "")),
			"status": str(row.get("status", CLAIM_STATUS_PASSED))
		})
	turn_pickup_completed = bool(state.get("turn_pickup_completed", false))
	turn_discard_completed = bool(state.get("turn_discard_completed", false))
	player_put_down_status.clear()
	player_put_down_progress.clear()
	player_put_down_buffer.clear()
	player_put_down_group_buffer.clear()
	player_committed_melds.clear()
	public_melds_data.clear()
	for pid in players.keys():
		player_put_down_status[pid] = false
		player_put_down_progress[pid] = _build_default_put_down_progress()
		player_put_down_buffer[pid] = []
		player_put_down_group_buffer[pid] = []
		player_committed_melds[pid] = []
	var put_down_ids: Array = state.get("put_down_player_ids", [])
	for put_down_id_raw in put_down_ids:
		var put_down_id: int = int(put_down_id_raw)
		player_put_down_status[put_down_id] = true
	var put_down_progress_raw: Variant = state.get("put_down_progress", {})
	if typeof(put_down_progress_raw) == TYPE_DICTIONARY:
		var put_down_progress_dict: Dictionary = put_down_progress_raw
		for raw_peer_key in put_down_progress_dict.keys():
			var peer_id: int = int(raw_peer_key)
			var raw_progress: Variant = put_down_progress_dict[raw_peer_key]
			player_put_down_progress[peer_id] = _normalize_put_down_progress(raw_progress)
	var public_melds_raw: Variant = state.get("public_melds", [])
	if typeof(public_melds_raw) == TYPE_ARRAY:
		var public_melds_array: Array = public_melds_raw
		for raw_meld in public_melds_array:
			if typeof(raw_meld) != TYPE_DICTIONARY:
				continue
			var meld_data: Dictionary = (raw_meld as Dictionary).duplicate(true)
			var owner_peer_id: int = int(meld_data.get("owner_peer_id", -1))
			if owner_peer_id != -1:
				var owner_melds_variant: Variant = player_committed_melds.get(owner_peer_id, [])
				var owner_melds: Array = []
				if typeof(owner_melds_variant) == TYPE_ARRAY:
					owner_melds = owner_melds_variant
				owner_melds.append(meld_data)
				player_committed_melds[owner_peer_id] = owner_melds
			public_melds_data.append(meld_data)
	var round_requirement_raw: Variant = state.get("round_requirement", {})
	current_round_requirement_data.clear()
	if typeof(round_requirement_raw) == TYPE_DICTIONARY:
		var round_requirement_dict: Dictionary = round_requirement_raw
		if not round_requirement_dict.is_empty():
			current_round_requirement_data = {
				"round": int(round_requirement_dict.get("round", round_number)),
				"sets_of_3": int(round_requirement_dict.get("sets_of_3", 0)),
				"runs_of_4": int(round_requirement_dict.get("runs_of_4", 0)),
				"runs_of_7": int(round_requirement_dict.get("runs_of_7", 0)),
				"all_cards": bool(round_requirement_dict.get("all_cards", false))
			}
	var all_round_requirements_raw: Variant = state.get("round_requirements", [])
	round_requirements_data.clear()
	if typeof(all_round_requirements_raw) == TYPE_ARRAY:
		for raw_requirement in all_round_requirements_raw as Array:
			if typeof(raw_requirement) != TYPE_DICTIONARY:
				continue
			var requirement_dict: Dictionary = raw_requirement as Dictionary
			round_requirements_data.append({
				"round": int(requirement_dict.get("round", round_requirements_data.size() + 1)),
				"deal_count": int(requirement_dict.get("deal_count", 0)),
				"sets_of_3": int(requirement_dict.get("sets_of_3", 0)),
				"runs_of_4": int(requirement_dict.get("runs_of_4", 0)),
				"runs_of_7": int(requirement_dict.get("runs_of_7", 0)),
				"all_cards": bool(requirement_dict.get("all_cards", false))
			})
	score_sheet_data.clear()
	var score_sheet_raw: Variant = state.get("score_sheet", [])
	if typeof(score_sheet_raw) == TYPE_ARRAY:
		var score_sheet_array: Array = score_sheet_raw
		for raw_round_score in score_sheet_array:
			if typeof(raw_round_score) != TYPE_DICTIONARY:
				continue
			score_sheet_data.append((raw_round_score as Dictionary).duplicate(true))
	latest_round_score_data.clear()
	var latest_round_score_raw: Variant = state.get("latest_round_score", {})
	if typeof(latest_round_score_raw) == TYPE_DICTIONARY:
		var latest_round_score_dict: Dictionary = latest_round_score_raw
		if not latest_round_score_dict.is_empty():
			latest_round_score_data = latest_round_score_dict.duplicate(true)
	round_summary_pending = bool(state.get("round_summary_pending", false))
	pending_round_summary_data.clear()
	var pending_round_summary_raw: Variant = state.get("pending_round_summary", {})
	if typeof(pending_round_summary_raw) == TYPE_DICTIONARY:
		var pending_round_summary_dict: Dictionary = pending_round_summary_raw
		if not pending_round_summary_dict.is_empty():
			pending_round_summary_data = pending_round_summary_dict.duplicate(true)
	round_summary_continue_peer_ids.clear()
	var round_summary_votes_raw: Variant = state.get("round_summary_continue_peer_ids", [])
	if typeof(round_summary_votes_raw) == TYPE_ARRAY:
		var round_summary_votes_array: Array = round_summary_votes_raw
		for raw_peer_id in round_summary_votes_array:
			round_summary_continue_peer_ids.append(int(raw_peer_id))
	game_over = bool(state.get("game_over", false))
	winning_peer_ids.clear()
	var winner_ids_raw: Variant = state.get("winner_peer_ids", [])
	if typeof(winner_ids_raw) == TYPE_ARRAY:
		var winner_ids_array: Array = winner_ids_raw
		for raw_winner_id in winner_ids_array:
			winning_peer_ids.append(int(raw_winner_id))
	var discard_top_data: Variant = state.get("discard_top", {})
	discard_pile.clear()
	if typeof(discard_top_data) == TYPE_DICTIONARY:
		var discard_dict: Dictionary = discard_top_data
		if not discard_dict.is_empty():
			discard_pile.append(Card.from_dict(discard_dict))
	if current_player_peer_id == -1:
		_refresh_current_player_peer_id()
	if TURN_DEBUG:
		print("[TURN_DEBUG][GM][apply_state] local_peer=%s round=%d current_idx=%d current_peer=%s starting_idx=%d order_size=%d order_peer_ids=%s" % [
			str(multiplayer.get_unique_id()),
			round_number,
			current_player_index,
			str(current_player_peer_id),
			starting_player_index,
			player_order.size(),
			str(_player_order_peer_ids())
		])
	if ProjectSettings.get_setting(SNAPSHOT_LOG_SETTING_PATH, false):
		print("Applied game state snapshot. Players: %d Round: %d Current idx: %d" % [players.size(), round_number, current_player_index])

func serialize_hand_for_peer(peer_id: int) -> Array:
	var result: Array = []
	var key: Variant = peer_id
	if not player_hands.has(key):
		for existing_key in player_hands.keys():
			if int(existing_key) == int(peer_id):
				key = existing_key
				break
	if not player_hands.has(key):
		_log_game("No private hand found for peer %s. Known keys: %s" % [str(peer_id), str(player_hands.keys())])
		return result
	for card in player_hands[key]:
		if card is Card:
			result.append(card.to_dict())
	return result

func apply_private_hand(cards_data: Array) -> void:
	if _is_server_authority():
		return
	var my_peer_id: int = Network_Manager.get_local_player_seat_id()
	var cards: Array = []
	for c in cards_data:
		if typeof(c) == TYPE_DICTIONARY:
			cards.append(Card.from_dict(c))
	player_hands[my_peer_id] = cards
	print("Client peer %s received private hand with %d cards." % [str(my_peer_id), cards.size()])

func apply_private_put_down_buffer(cards_data: Array) -> void:
	if _is_server_authority():
		return
	private_put_down_buffer_data.clear()
	for raw in cards_data:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		private_put_down_buffer_data.append((raw as Dictionary).duplicate(true))

func get_private_put_down_buffer() -> Array:
	if _is_server_authority():
		var local_peer_id: int = Network_Manager.get_local_player_seat_id()
		return get_put_down_buffer_for_peer(local_peer_id)
	return private_put_down_buffer_data.duplicate(true)

func _extract_peer_id_from_player_entry(player_entry: Variant) -> int:
	if player_entry is Player:
		return (player_entry as Player).peer_id
	if typeof(player_entry) == TYPE_DICTIONARY and player_entry.has("peer_id"):
		return int(player_entry["peer_id"])
	return -1

func _refresh_current_player_peer_id() -> void:
	if player_order.is_empty():
		current_player_peer_id = -1
		return
	var safe_index: int = clampi(current_player_index, 0, player_order.size() - 1)
	var player_entry: Variant = player_order[safe_index]
	current_player_peer_id = _extract_peer_id_from_player_entry(player_entry)

func _player_order_peer_ids() -> Array:
	var ids: Array = []
	for entry in player_order:
		var pid: int = _extract_peer_id_from_player_entry(entry)
		ids.append(pid)
	return ids

func _sync_put_down_status_for_players() -> void:
	var next_status: Dictionary = {}
	var next_progress: Dictionary = {}
	var next_buffer: Dictionary = {}
	var next_group_buffer: Dictionary = {}
	var next_committed_melds: Dictionary = {}
	for pid in players.keys():
		next_status[pid] = bool(player_put_down_status.get(pid, false))
		next_progress[pid] = _normalize_put_down_progress(player_put_down_progress.get(pid, _build_default_put_down_progress()))
		next_buffer[pid] = get_put_down_buffer_for_peer(pid)
		next_group_buffer[pid] = get_put_down_group_buffer_for_peer(pid)
		var existing_melds_variant: Variant = player_committed_melds.get(pid, [])
		if typeof(existing_melds_variant) == TYPE_ARRAY:
			next_committed_melds[pid] = (existing_melds_variant as Array).duplicate(true)
		else:
			next_committed_melds[pid] = []
	player_put_down_status = next_status
	player_put_down_progress = next_progress
	player_put_down_buffer = next_buffer
	player_put_down_group_buffer = next_group_buffer
	player_committed_melds = next_committed_melds
	if _is_server_authority():
		public_melds_data = serialize_public_melds()

func _round_points_for_peer(peer_id: int) -> int:
	var hand_cards: Array[Card] = get_hand_cards_for_peer(peer_id)
	var total: int = 0
	for card in hand_cards:
		if card == null:
			continue
		var card_points: int = int(card.point_value)
		if card_points <= 0:
			card_points = _score_for_card_number(card.number)
		total += card_points
	return total

func _score_for_card_number(number: int) -> int:
	if card_point_rules != null:
		return card_point_rules.get_points_for_number(number)
	if number == 1:
		return 15
	if number == 2:
		return 20
	if number >= 3 and number <= 9:
		return 5
	if number >= 10 and number <= 13:
		return 10
	return 0

func _add_points_to_player(peer_id: int, points: int) -> void:
	if not players.has(peer_id):
		return
	var player_data: Variant = players[peer_id]
	if player_data is Player:
		var player: Player = player_data as Player
		player.score = int(player.score) + points
		return
	if typeof(player_data) == TYPE_DICTIONARY:
		var player_dict: Dictionary = player_data
		player_dict["score"] = int(player_dict.get("score", 0)) + points
		players[peer_id] = player_dict

func _score_for_peer(peer_id: int) -> int:
	if not players.has(peer_id):
		return 0
	var player_data: Variant = players[peer_id]
	if player_data is Player:
		return int((player_data as Player).score)
	if typeof(player_data) == TYPE_DICTIONARY:
		var player_dict: Dictionary = player_data
		return int(player_dict.get("score", 0))
	return 0

func _calculate_winner_peer_ids() -> Array:
	var winners: Array = []
	var best_score: int = 2147483647
	var peer_ids: Array = players.keys()
	peer_ids.sort()
	for raw_peer_id in peer_ids:
		var peer_id: int = int(raw_peer_id)
		var score: int = _score_for_peer(peer_id)
		if score < best_score:
			best_score = score
			winners = [peer_id]
		elif score == best_score:
			winners.append(peer_id)
	return winners

func _reset_scoring_state() -> void:
	score_sheet_data.clear()
	latest_round_score_data.clear()
	round_summary_pending = false
	pending_round_summary_data.clear()
	round_summary_continue_peer_ids.clear()
	game_over = false
	winning_peer_ids.clear()
	for pid in players.keys():
		var player_data: Variant = players[pid]
		if player_data is Player:
			(player_data as Player).score = 0
		elif typeof(player_data) == TYPE_DICTIONARY:
			var player_dict: Dictionary = player_data
			player_dict["score"] = 0
			players[pid] = player_dict

func _load_card_point_rules(path: String = DEFAULT_CARD_POINT_RULES_PATH) -> void:
	card_point_rules = null
	var loaded_rules: Resource = load(path)
	if loaded_rules is CardPointRules:
		card_point_rules = loaded_rules as CardPointRules
		_log_game("Loaded card point rules from %s." % path)
		return
	printerr("Failed to load card point rules from %s. Falling back to defaults." % path)
	card_point_rules = CardPointRules.new()

func _debug_player1_peer_id() -> int:
	var peer_ids: Array = players.keys()
	if peer_ids.is_empty():
		return -1
	peer_ids.sort()
	return int(peer_ids[0])

func _load_player1_hand_override(path: String = DEFAULT_PLAYER1_HAND_OVERRIDE_PATH) -> void:
	player1_hand_override = null
	var loaded_override: Resource = load(path)
	if loaded_override is Player1HandOverride:
		player1_hand_override = loaded_override as Player1HandOverride
		_log_game("Loaded Player 1 hand override from %s." % path)
		return
	printerr("Failed to load Player 1 hand override from %s. Disabling override." % path)
	player1_hand_override = Player1HandOverride.new()

func _apply_debug_player1_hand_override() -> void:
	if player1_hand_override == null:
		return
	if not bool(player1_hand_override.enabled):
		return
	var player1_peer_id: int = _debug_player1_peer_id()
	if player1_peer_id == -1:
		_log_game("Debug Player 1 hand override enabled, but no Player 1 peer was resolved.")
		return
	var override_cards: Array[Card] = _build_player1_override_cards()
	player_hands[player1_peer_id] = override_cards
	_log_game("Applied debug Player 1 hand override for peer %s with %d cards." % [
		str(player1_peer_id),
		override_cards.size()
	])

func _build_player1_override_cards() -> Array[Card]:
	var cards: Array[Card] = []
	if player1_hand_override == null:
		return cards
	for raw_token in player1_hand_override.player_one_cards:
		var token: String = str(raw_token).strip_edges().to_upper().replace(" ", "")
		if token.is_empty():
			continue
		var parsed_card: Dictionary = _parse_debug_card_token(token)
		if parsed_card.is_empty():
			_log_game("Ignoring invalid debug card token '%s'. Expected like '5D' or 'AH'." % token)
			continue
		var number: int = int(parsed_card.get("number", 0))
		var suit: int = int(parsed_card.get("suit", -1))
		if number <= 0 or suit < 0:
			continue
		cards.append(Card.new(suit, number, _score_for_card_number(number)))
	return cards

func _parse_debug_card_token(token: String) -> Dictionary:
	if token.length() < 2:
		return {}
	var suit_char: String = token.substr(token.length() - 1, 1)
	var rank_text: String = token.substr(0, token.length() - 1)
	var suit_value: int = _parse_debug_suit_char(suit_char)
	var rank_value: int = _parse_debug_rank_text(rank_text)
	if suit_value == -1 or rank_value == -1:
		return {}
	return {
		"suit": suit_value,
		"number": rank_value
	}

func _parse_debug_suit_char(suit_char: String) -> int:
	match suit_char:
		"H":
			return Card.Suit.HEARTS
		"D":
			return Card.Suit.DIAMONDS
		"C":
			return Card.Suit.CLUBS
		"S":
			return Card.Suit.SPADES
		_:
			return -1

func _parse_debug_rank_text(rank_text: String) -> int:
	match rank_text:
		"A":
			return 1
		"J":
			return 11
		"Q":
			return 12
		"K":
			return 13
		_:
			var numeric_rank: int = int(rank_text)
			if numeric_rank >= 1 and numeric_rank <= 13 and str(numeric_rank) == rank_text:
				return numeric_rank
			return -1

func _build_default_put_down_progress() -> Dictionary:
	return {
		"sets_done": 0,
		"runs4_done": 0,
		"runs7_done": 0,
		"set_numbers": [],
		"run_suits": [],
		"run4_suits": [],
		"run7_suits": []
	}

func _normalize_put_down_progress(raw_progress: Variant) -> Dictionary:
	var progress: Dictionary = _build_default_put_down_progress()
	if typeof(raw_progress) != TYPE_DICTIONARY:
		return progress
	var progress_dict: Dictionary = raw_progress
	progress["sets_done"] = maxi(0, int(progress_dict.get("sets_done", 0)))
	progress["runs4_done"] = maxi(0, int(progress_dict.get("runs4_done", 0)))
	progress["runs7_done"] = maxi(0, int(progress_dict.get("runs7_done", 0)))
	progress["set_numbers"] = _to_int_array(progress_dict.get("set_numbers", []))
	progress["run_suits"] = _to_int_array(progress_dict.get("run_suits", []))
	progress["run4_suits"] = _to_int_array(progress_dict.get("run4_suits", []))
	progress["run7_suits"] = _to_int_array(progress_dict.get("run7_suits", []))
	return progress

func _to_int_array(values: Variant) -> Array[int]:
	var result: Array[int] = []
	if typeof(values) != TYPE_ARRAY:
		return result
	var raw_array: Array = values
	for raw in raw_array:
		result.append(int(raw))
	return result

func _ensure_client_state_binding() -> void:
	var gsm: GameStateManager = Game_State_Manager
	if gsm == null:
		_client_state_bind_attempts += 1
		if _client_state_bind_attempts < CLIENT_STATE_BIND_MAX_ATTEMPTS:
			call_deferred("_ensure_client_state_binding")
		elif TURN_DEBUG:
			print("[TURN_DEBUG][GM][bind_state] failed to find Game_State_Manager after %d attempts" % _client_state_bind_attempts)
		return

	if not gsm.game_state_updated.is_connected(apply_game_state):
		gsm.game_state_updated.connect(apply_game_state)
	if TURN_DEBUG:
		print("[TURN_DEBUG][GM][bind_state] connected game_state_updated (attempt=%d local_peer=%s server=%s)" % [
			_client_state_bind_attempts,
			str(multiplayer.get_unique_id()),
			str(multiplayer.is_server() or OS.has_feature("server"))
		])

func _resolve_hand_key_for_peer(peer_id: int) -> Variant:
	var key: Variant = peer_id
	if player_hands.has(key):
		return key
	for existing_key in player_hands.keys():
		if int(existing_key) == int(peer_id):
			return existing_key
	return null

func _card_signature_for_card(card: Card) -> String:
	if card == null:
		return ""
	return "%d|%d|%d" % [int(card.suit), card.number, card.point_value]

func _card_signature_from_dict(card_data: Dictionary) -> String:
	if card_data.is_empty():
		return ""
	var suit: int = int(card_data.get("suit", -1))
	var number: int = int(card_data.get("number", -1))
	var point_value: int = int(card_data.get("point_value", -1))
	if suit < 0 or number < 0 or point_value < 0:
		return ""
	return "%d|%d|%d" % [suit, number, point_value]
