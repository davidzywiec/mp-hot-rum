extends Node

func _ready() -> void:
	GameManager.players = {1: {"name": "Ada"}}
	GameManager.current_player_peer_id = 1
	GameManager.turn_pickup_completed = true
	GameManager.player_put_down_status = {1: true}
	GameManager.player_hands = {1: [Card.new(Card.Suit.HEARTS, 7, 5)]}
	var game_ui: Control = load("res://scenes/game/GameUI.tscn").instantiate() as Control
	add_child(game_ui)
	await get_tree().process_frame
	Game_State_Manager.private_hand_updated.emit([])
	await get_tree().process_frame
	var hand: Node = game_ui.get_node("RoundDataContainer/HandAreaPanel/ContentMargin/HandAreaVB/HandScroll/HandContainer")
	var card: CardView = hand.get_child(0) as CardView
	var click: InputEventMouseButton = InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.shift_pressed = true
	card.gui_input.emit(click)
	if not card.is_selected():
		_fail("Hand selection failed")
		return

	var open_button: Button = game_ui.get_node("RoundDataContainer/MC/VBCRoundData/ViewMeldsButton") as Button
	open_button.pressed.emit()
	var viewer: Control = game_ui.get_node("MeldViewer") as Control
	if not viewer.visible or not viewer.get_node("Content").visible:
		_fail("Viewer did not open")
		return
	var rows: VBoxContainer = viewer.get_node("Content/Scroll/Rows") as VBoxContainer
	if rows.get_child_count() != 0:
		_fail("Expected empty viewer")
		return

	GameManager.player_committed_melds = {1: [{
		"meld_id": 1, "owner_peer_id": 1, "group_type": PutDownValidator.GROUP_SET_3,
		"cards_data": [Card.new(Card.Suit.CLUBS, 7, 5).to_dict(),
			Card.new(Card.Suit.DIAMONDS, 7, 5).to_dict(),
			Card.new(Card.Suit.SPADES, 7, 5).to_dict()]
	}]}
	Game_State_Manager.game_state_updated.emit({})
	await get_tree().process_frame
	if rows.get_child_count() != 1:
		_fail("Viewer did not update with public Melds")
		return
	var labels: Array[Node] = rows.get_child(0).find_children("*", "Label", true, false)
	var has_set_label: bool = false
	for label in labels:
		if label is Label and (label as Label).text == "Ada · Set":
			has_set_label = true
	if not has_set_label:
		_fail("Viewer did not show owner and Set type")
		return
	var add_button: Button = rows.find_child("AddSelectedButton", true, false) as Button
	if add_button == null or not add_button.visible or add_button.disabled:
		_fail("Add Selected unavailable for eligible selection")
		return
	var melds: Array = GameManager.player_committed_melds[1]
	for id in range(2, 10):
		var meld: Dictionary = (melds[0] as Dictionary).duplicate(true)
		meld["meld_id"] = id
		melds.append(meld)
	Game_State_Manager.game_state_updated.emit({})
	await get_tree().process_frame
	await get_tree().process_frame
	var scroll: ScrollContainer = viewer.get_node("Content/Scroll") as ScrollContainer
	scroll.scroll_vertical = 250
	await get_tree().process_frame
	var previous_scroll: int = scroll.scroll_vertical
	var extra: Dictionary = (melds[0] as Dictionary).duplicate(true)
	extra["meld_id"] = 10
	melds.append(extra)
	Game_State_Manager.game_state_updated.emit({})
	await get_tree().process_frame
	await get_tree().process_frame
	if previous_scroll <= 0 or absi(scroll.scroll_vertical - previous_scroll) > 2:
		_fail("Live update reset viewer scroll")
		return
	(viewer.get_node("Content/Header/BackButton") as Button).pressed.emit()
	if viewer.visible or not card.is_selected():
		_fail("Closing viewer lost selection")
		return
	open_button.pressed.emit()
	GameManager.turn_pickup_completed = false
	Game_State_Manager.game_state_updated.emit({})
	await get_tree().process_frame
	var prompt: Control = game_ui.get_node("PickupPrompt") as Control
	if viewer.visible or not prompt.visible:
		_fail("Pickup prompt did not take priority")
		return
	GameManager.turn_pickup_completed = true
	Game_State_Manager.game_state_updated.emit({})
	open_button.pressed.emit()
	GameManager.claim_window_active = true
	GameManager.claim_window_id = 42
	GameManager.claim_offer_peer_id = 1
	GameManager.claim_eligible_peer_ids = [1]
	GameManager.claim_offer_deadline_msec = Time.get_ticks_msec() + 30000
	GameManager.discard_pile.append(Card.new(Card.Suit.CLUBS, 4, 5))
	Game_State_Manager.game_state_updated.emit({})
	await get_tree().process_frame
	if viewer.visible or not prompt.visible or not (game_ui.get_node("PickupPrompt/Panel/Margin/Content/Actions/TakeDiscardButton") as Button).visible:
		_fail("Claim offer did not take priority")
		return
	var claim_panel: Control = game_ui.get_node("RoundDataContainer/ClaimWindowPanel") as Control
	var toggle: Button = claim_panel.get_node("Margin/VB/Header/ToggleButton") as Button
	if not claim_panel.visible or claim_panel.position.distance_to(Vector2(10, 10)) > 1:
		_fail("Claim Window is not at the top left")
		return
	toggle.pressed.emit()
	await get_tree().process_frame
	if (claim_panel.get_node("Margin/VB/Rows") as Control).visible:
		_fail("Claim Window did not minimize")
		return
	GameManager.claim_window_active = false
	GameManager.discard_pile.clear()
	Game_State_Manager.game_state_updated.emit({})
	open_button.pressed.emit()
	GameManager.game_over = true
	Game_State_Manager.game_state_updated.emit({})
	await get_tree().process_frame
	if viewer.visible:
		_fail("Viewer remained open at Game End")
		return
	print("[MELD_VIEWER][PASS] Selection, live updates, actions, prompt priority and Game End")
	get_tree().quit()

func _fail(message: String) -> void:
	printerr("[MELD_VIEWER][FAIL] ", message)
	get_tree().quit(1)
