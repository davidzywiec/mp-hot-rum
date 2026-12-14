extends RefCounted
class_name PutDownDraft

var slots: Array[String] = []
var groups: Array[Array] = []
var unassigned: Array[Card] = []
var _best_score: Vector2i = Vector2i(-1, -1)
var _working: Array[Array] = []
var _run_candidate_cache: Dictionary = {}

static func required_slots(requirement: Dictionary) -> Array[String]:
	var result: Array[String] = []
	for index in range(int(requirement.get("runs_of_7", 0))):
		result.append(PutDownValidator.GROUP_RUN_7)
	for index in range(int(requirement.get("runs_of_4", 0))):
		result.append(PutDownValidator.GROUP_RUN_4)
	for index in range(int(requirement.get("sets_of_3", 0))):
		result.append(PutDownValidator.GROUP_SET_3)
	return result

func arrange(cards: Array[Card], requirement: Dictionary) -> void:
	slots = required_slots(requirement)
	groups.clear()
	_working.clear()
	for slot in slots:
		_working.append([])
	_best_score = Vector2i(-1, -1)
	_search(0, cards, [], slots.count(PutDownValidator.GROUP_SET_3))
	_working.clear()
	_run_candidate_cache.clear()

func _search(index: int, available: Array[Card], run_suits: Array[int], substitutions_left: int) -> bool:
	if index == slots.size():
		return _save_candidate(available)
	var slot: String = slots[index]
	if slot == PutDownValidator.GROUP_SET_3:
		var sets: Dictionary = {}
		var wilds: Array[Card] = []
		for card in available:
			if card.number == 2:
				wilds.append(card)
			else:
				if not sets.has(card.number):
					sets[card.number] = []
				sets[card.number].append(card)
		var natural_groups: Array = sets.values()
		if index == slots.size() - 1:
			# With no slots left to reserve wilds for, the largest Set uses the most cards.
			natural_groups.sort_custom(func(a: Array, b: Array) -> bool: return a.size() > b.size())
		for naturals in natural_groups:
			var group: Array = naturals.duplicate()
			var needed: int = maxi(0, 3 - group.size())
			if needed > wilds.size():
				continue
			group.append_array(wilds.slice(0, needed))
			_working[index] = group
			var exact: bool = _search(index + 1, _without_cards(available, group), run_suits, substitutions_left)
			if exact or index == slots.size() - 1:
				_working[index] = []
				return exact
	else:
		for candidate in _run_candidates(available, minimum_size(slot), run_suits, substitutions_left):
			var group: Array = candidate["cards"]
			_working[index] = group
			run_suits.append(_natural_suit(group))
			var exact: bool = _search(index + 1, _without_cards(available, group), run_suits, candidate["substitutions_left"])
			run_suits.pop_back()
			if exact:
				return true
	_working[index] = []
	return _search(index + 1, available, run_suits, substitutions_left)

func _save_candidate(available: Array[Card]) -> bool:
	var filled: int = 0
	var set_index: int = -1
	for index in _working.size():
		if _working[index].is_empty():
			continue
		filled += 1
		if set_index == -1 and slots[index] == PutDownValidator.GROUP_SET_3:
			set_index = index
	var remaining_count: int = available.size()
	if set_index >= 0:
		for card in available:
			if card.number == 2:
				remaining_count -= 1
	var score := Vector2i(-remaining_count, filled)
	if _best_score.y == -1 or score.x > _best_score.x or (score.x == _best_score.x and score.y > _best_score.y):
		_best_score = score
		groups.assign(_working)
		unassigned.assign(available)
		if set_index >= 0:
			groups[set_index] = groups[set_index].duplicate()
			for card in available:
				if card.number == 2:
					groups[set_index].append(card)
					unassigned.erase(card)
	return remaining_count == 0 and filled == slots.size()

func _run_candidates(available: Array[Card], minimum: int, used_suits: Array[int], substitutions_left: int) -> Array[Dictionary]:
	var natural_by_suit: Dictionary = {}
	var wilds: Array[Card] = []
	for card in available:
		if card.number == 2:
			wilds.append(card)
		elif not used_suits.has(card.suit):
			if not natural_by_suit.has(card.suit):
				natural_by_suit[card.suit] = {}
			if not natural_by_suit[card.suit].has(card.number):
				natural_by_suit[card.suit][card.number] = card
	var result: Array[Dictionary] = []
	for suit in natural_by_suit:
		# Unused suits keep their natural cards, and earlier Runs consume wilds in order.
		var key := Vector4i(suit, minimum, wilds.size(), substitutions_left)
		if not _run_candidate_cache.has(key):
			var natural: Dictionary = natural_by_suit[suit]
			var candidates: Array[Dictionary] = []
			for length in range(mini(13, natural.size() + wilds.size()), minimum - 1, -1):
				for start in range(1, 15 - length):
					_fill_run(candidates, natural, wilds, start, length, [], 0, substitutions_left)
			_run_candidate_cache[key] = candidates
		result.append_array(_run_candidate_cache[key])
	return result

static func _fill_run(result: Array[Dictionary], natural: Dictionary, wilds: Array[Card], start: int, length: int, group: Array, used_wilds: int, substitutions_left: int) -> void:
	if group.size() == length:
		if _natural_suit(group) >= 0 and _preferred_run_start(group) == start:
			result.append({"cards": group.duplicate(), "substitutions_left": substitutions_left})
		return
	var rank: int = start + group.size()
	var has_natural: bool = natural.has(rank)
	if has_natural:
		group.append(natural[rank])
		_fill_run(result, natural, wilds, start, length, group, used_wilds, substitutions_left)
		group.pop_back()
	# A Set needs only one natural. Every other reserved natural can trade places
	# with the wild that replaced it in the Run without reducing the cards played.
	var substitution_cost: int = int(has_natural)
	if used_wilds < wilds.size() and substitutions_left >= substitution_cost:
		group.append(wilds[used_wilds])
		_fill_run(result, natural, wilds, start, length, group, used_wilds + 1, substitutions_left - substitution_cost)
		group.pop_back()

static func _preferred_run_start(cards: Array) -> int:
	var low: int = 14
	var high: int = 0
	for card in cards:
		if card.number != 2:
			low = mini(low, card.number)
			high = maxi(high, card.number)
	# The natural span uses its internal wilds first. Give each extra wild to the end with more room.
	for extra in range(cards.size() - (high - low + 1)):
		if low - 1 > 13 - high:
			low -= 1
		else:
			high += 1
	return low

static func _without_cards(available: Array[Card], used: Array) -> Array[Card]:
	var remaining: Array[Card] = available.duplicate()
	for card in used:
		remaining.erase(card)
	return remaining

static func _natural_suit(cards: Array) -> int:
	for card in cards:
		if card.number != 2:
			return card.suit
	return -1

static func minimum_size(slot: String) -> int:
	match slot:
		PutDownValidator.GROUP_SET_3:
			return 3
		PutDownValidator.GROUP_RUN_4:
			return 4
		_:
			return 7

static func run_start(cards: Array) -> int:
	for index in cards.size():
		if cards[index].number != 2:
			return cards[index].number - index
	return 0

static func validate_group(cards: Array[Card], slot: String) -> Dictionary:
	if cards.size() < minimum_size(slot):
		return {"ok": false, "reason": "This Meld needs more cards."}
	if slot == PutDownValidator.GROUP_SET_3:
		return PutDownValidator.validate_set_cards(cards)
	var start: int = run_start(cards)
	var suit: int = _natural_suit(cards)
	if start < 1 or start + cards.size() - 1 > 13 or suit < 0:
		return {"ok": false, "reason": "The Run must stay between Ace and King and include a natural card."}
	for index in cards.size():
		var card: Card = cards[index]
		if card.number != 2 and (card.suit != suit or card.number != start + index):
			return {"ok": false, "reason": "Arrange the Run in rank order, with wild 2s in the missing ranks."}
	return {"ok": true, "run_suit": suit}

static func validate_layout(layout: Array, requirement: Dictionary, hand_size: int) -> Dictionary:
	var required: Array[String] = required_slots(requirement)
	if required.is_empty() or required.size() != layout.size():
		return {"ok": false, "reason": "The draft must fill the current Round's Meld slots."}
	var set_ranks: Array[int] = []
	var run_suits: Array[int] = []
	var validated: Array[Dictionary] = []
	var count: int = 0
	for index in required.size():
		var cards: Array[Card] = []
		cards.assign(layout[index])
		var result: Dictionary = validate_group(cards, required[index])
		if not result["ok"]:
			return result
		var rank: int = int(result.get("set_number", -1))
		var suit: int = int(result.get("run_suit", -1))
		if rank >= 0:
			if set_ranks.has(rank):
				return {"ok": false, "reason": "Each Set must have a different rank."}
			set_ranks.append(rank)
		else:
			if run_suits.has(suit):
				return {"ok": false, "reason": "Each Run must have a different suit."}
			run_suits.append(suit)
		result["group_type"] = required[index]
		validated.append(result)
		count += cards.size()
	if requirement.get("all_cards", false) and count != hand_size:
		return {"ok": false, "reason": "This Round requires you to Put Down your entire Hand."}
	return {"ok": true, "groups": validated}
