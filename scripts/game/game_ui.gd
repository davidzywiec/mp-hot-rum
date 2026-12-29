extends Control

@onready var round_number_label : RichTextLabel = $RoundDataContainer/MC/VBCRoundData/RoundNumberContainer/RoundNumberMargin/RoundNumber
@onready var current_player_label : RichTextLabel = $RoundDataContainer/MC/VBCRoundData/CurrentPlayerContainer/CurrentPlayerMargin/CurrentPlayer
@onready var pickup_prompt: CenterContainer = $PickupPrompt
@onready var pickup_prompt_title: Label = $PickupPrompt/Panel/Margin/Content/Title
@onready var pickup_prompt_card: CardView = $PickupPrompt/Panel/Margin/Content/OfferedCard
@onready var pickup_prompt_status: Label = $PickupPrompt/Panel/Margin/Content/Status
@onready var decline_discard_button: Button = $PickupPrompt/Panel/Margin/Content/Actions/DeclineDiscardButton
@onready var take_discard_button: Button = $PickupPrompt/Panel/Margin/Content/Actions/TakeDiscardButton
@onready var turn_pickup_minimize_button: Button = $PickupPrompt/Panel/Margin/Content/MinimizeButton
@onready var meld_board: PanelContainer = $RoundDataContainer/MeldBoard
@onready var meld_board_empty: Label = $RoundDataContainer/MeldBoard/Margin/Content/Empty
@onready var meld_board_scroll: ScrollContainer = $RoundDataContainer/MeldBoard/Margin/Content/Scroll
@onready var meld_board_rows: VBoxContainer = $RoundDataContainer/MeldBoard/Margin/Content/Scroll/Rows
@onready var put_down_draft: PutDownDraftPanel = $PutDownDraftPanel

var hand_scroll: ScrollContainer = null
var hand_container: HBoxContainer = null
var hand_title: Label = null
var hand_goal_label: Label = null
var hand_count_label: Label = null
var score_sheet_button: Button = null
var round_rules_button: Button = null
var debug_end_game_button: Button = null
var put_down_button: Button = null
var discard_selected_button: Button = null
var clear_selection_button: Button = null
var claim_status_label: Label = null
var claim_window_panel: PanelContainer = null
var claim_window_timer_label: Label = null
var claim_window_toggle_button: Button = null
var claim_window_table_header: HBoxContainer = null
var claim_window_rows: VBoxContainer = null
var claim_popup: AcceptDialog = null
var put_down_error_popup: AcceptDialog = null
var staged_panel: PanelContainer = null
var staged_title_label: Label = null
var staged_scroll: ScrollContainer = null
var staged_container: HBoxContainer = null
var pile_title_label: Label = null
var pile_card_holder: CenterContainer = null
var pile_card_view: CardView = null
var round_rules_label: Label = null
var settings_button: Button = null
var settings_overlay: ColorRect = null
var settings_volume_slider: HSlider = null
var settings_volume_label: Label = null
var settings_round_rules: VBoxContainer = null
var turn_pickup_restore_button: Button = null
var game_over_overlay: ColorRect = null
var game_over_title_label: Label = null
var game_over_status_label: Label = null
var game_over_scores_text: RichTextLabel = null
var play_again_game_button: Button = null
var leave_game_button: Button = null
var round_summary_overlay: ColorRect = null
var round_summary_title_label: Label = null
var round_summary_leader_label: Label = null
var round_summary_leader_total_label: Label = null
var round_summary_rows: VBoxContainer = null
var round_summary_status_label: Label = null
var next_round_button: Button = null

const CARD_VIEW_SCENE: PackedScene = preload("res://scenes/game/CardView.tscn")
const BASE_HAND_SPACING: float = 4.0
const HAND_CARD_SPACING: float = 5.0
const STAGED_CARD_SCALE: float = 0.55
const MELD_CARD_SCALE: float = 0.36
const PILE_CARD_SCALE: float = 1.0
const TURN_DEBUG: bool = true
const PUT_DOWN_ERROR_DISPLAY_MS: int = 4500
const MAIN_MENU_SCENE_PATH: String = "res://scenes/menu/main_menu.tscn"
const DEBUG_UI_SETTING_PATH: String = "debug/ui_debug"
const MORNING_DIGEST_THEME: Theme = preload("res://Themes/GameUI.tres")
const MDTheme: GDScript = preload("res://scripts/ui/morning_digest_theme.gd")
const CLAIM_WINDOW_PANEL_EXPANDED_BOTTOM: float = 130.0
const CLAIM_WINDOW_PANEL_MINIMIZED_BOTTOM: float = 60.0

var _touch_card: CardView = null
var _touch_index: int = -1
var _touch_start: Vector2 = Vector2.ZERO
var _move_left: Button
var _move_right: Button
var _dragging_card: CardView = null
var _drag_visual: CardView = null
var _drag_placeholder: PanelContainer = null
var _drag_mouse_offset: Vector2 = Vector2.ZERO
var _selected_cards: Array[CardView] = []
var _put_down_error_text: String = ""
var _put_down_error_until_msec: int = 0
var _displayed_melds: Array[Dictionary] = []
var _meld_add_buttons: Array[Button] = []
var _viewer_add_buttons: Array[Button] = []
var _meld_viewer: ColorRect
var _meld_viewer_rows: VBoxContainer
var _meld_viewer_empty: Label
var _meld_viewer_back: Button
var _view_melds_button: Button
var _meld_viewer_revision: int = 0
var _score_sheet_popup: AcceptDialog = null
var _score_sheet_title_label: Label = null
var _score_sheet_leader_bar: HBoxContainer = null
var _score_sheet_leader_label: Label = null
var _score_sheet_leader_total_label: Label = null
var _score_sheet_table_header: HBoxContainer = null
var _score_sheet_rows: VBoxContainer = null
var _round_rules_popup: AcceptDialog = null
var _round_rules_popup_text: RichTextLabel = null
var _submitted_claim_window_id: int = -1
var _play_again_vote_peer_ids: Array[int] = []
var _next_round_vote_peer_ids: Array[int] = []
var _turn_pickup_minimized: bool = false
var _pickup_prompt_is_claim_offer: bool = false
var _button_style_restore: StyleBoxFlat = null
var _claim_window_table_signature: String = ""
var _claim_window_minimized: bool = false
var _last_claim_window_rows: Array = []
var _round_summary_signature: String = ""

func _ready() -> void:
	theme = MORNING_DIGEST_THEME
	_ensure_settings_menu()
	_resolve_hand_nodes()
	_ensure_meld_viewer()
	if TouchLayout.is_enabled():
		_configure_touch_layout()
	decline_discard_button.pressed.connect(_on_pickup_prompt_pressed.bind(false))
	take_discard_button.pressed.connect(_on_pickup_prompt_pressed.bind(true))
	turn_pickup_minimize_button.pressed.connect(_set_turn_pickup_minimized.bind(true))
	if score_sheet_button != null:
		score_sheet_button.pressed.connect(_on_score_sheet_pressed)
	if round_rules_button != null:
		round_rules_button.pressed.connect(_on_round_rules_pressed)
	if debug_end_game_button != null:
		debug_end_game_button.pressed.connect(_on_debug_end_game_pressed)
	if put_down_button != null:
		put_down_button.pressed.connect(_on_put_down_pressed)
	put_down_draft.membership_changed.connect(_render_local_hand)
	put_down_draft.confirmed.connect(_confirm_put_down_draft)
	if discard_selected_button != null:
		discard_selected_button.pressed.connect(_on_discard_selected_pressed)
	if clear_selection_button != null:
		clear_selection_button.pressed.connect(_on_clear_selection_pressed)
	if turn_pickup_restore_button != null:
		turn_pickup_restore_button.pressed.connect(_set_turn_pickup_minimized.bind(false))
	if claim_window_toggle_button != null:
		claim_window_toggle_button.pressed.connect(_on_claim_window_toggle_pressed)
	if play_again_game_button != null:
		play_again_game_button.pressed.connect(_on_play_again_game_pressed)
	if leave_game_button != null:
		leave_game_button.pressed.connect(_on_leave_game_pressed)
	if next_round_button != null:
		next_round_button.pressed.connect(_on_next_round_pressed)
	_update_action_buttons_state()
	_update_claim_status_label()
	_update_claim_window_table()
	staged_panel.visibility_changed.connect(_update_meld_board_layout)
	staged_panel.item_rect_changed.connect(_update_meld_board_layout)
	claim_status_label.item_rect_changed.connect(_update_meld_board_layout)
	_update_meld_board_layout()
	_refresh_meld_board()
	_update_pile_view()
	_update_round_rules_ui()
	_refresh_settings_round_rules()
	_update_round_summary_overlay()
	_update_game_over_overlay()
	_update_debug_controls_visibility()
	_apply_card_button_theme_to_tree(self)
	_view_melds_button.add_theme_stylebox_override("normal", MDTheme.make_button_style(MDTheme.ACCENT_BLUE_BG, MDTheme.ACCENT_BLUE))
	if claim_window_toggle_button != null:
		claim_window_toggle_button.custom_minimum_size.y = 44 if TouchLayout.is_enabled() else 0
		claim_window_toggle_button.add_theme_font_size_override("font_size", 18 if TouchLayout.is_enabled() else 13)
	var claim_title: Label = get_node("RoundDataContainer/ClaimWindowPanel/Margin/VB/Header/TitleLabel") as Label
	claim_title.add_theme_font_size_override("font_size", 20 if TouchLayout.is_enabled() else 16)
	_debug_turn_state("ready")
	SignalManager.round_updated.connect(update_round_ui)
	Game_State_Manager.game_state_updated.connect(_on_game_state_updated)
	Game_State_Manager.private_hand_updated.connect(_on_private_hand_updated)
	Game_State_Manager.private_put_down_buffer_updated.connect(_on_private_put_down_buffer_updated)
	Game_State_Manager.pile_claimed_notification.connect(_on_pile_claimed_notification)
	Game_State_Manager.put_down_error.connect(_on_put_down_error)
	set_process(true)
	if multiplayer.is_server() or OS.has_feature("server"):
		pull_round_ui()
	_render_local_hand()

func _on_game_state_updated(state: Dictionary) -> void:
	GameManager.apply_game_state(state)
	if put_down_draft.visible and not _can_local_put_down():
		put_down_draft.clear()
		_render_local_hand()
	var claim_last_passed_peer_id: int = int(state.get("claim_last_passed_peer_id", -1))
	if claim_last_passed_peer_id != -1:
		_mark_claim_window_passed(claim_last_passed_peer_id)
	_update_play_again_votes_from_state(state)
	_update_next_round_votes_from_state(state)
	if not GameManager.round_summary_pending:
		_next_round_vote_peer_ids.clear()
	if not GameManager.game_over:
		_play_again_vote_peer_ids.clear()
	_debug_turn_state("game_state_updated_pre")
	pull_round_ui()
	_update_action_buttons_state()
	_update_claim_status_label()
	_update_claim_window_table()
	_update_pile_view()
	_update_round_rules_ui()
	_refresh_settings_round_rules()
	_update_round_summary_overlay()
	_update_game_over_overlay()
	_update_staged_put_down_ui()
	_refresh_meld_board()
	_refresh_score_sheet_if_open()
	_debug_turn_state("game_state_updated_post")

func pull_round_ui() -> void:
	var round: int = GameManager.round_number
	var current_player_name: String = GameManager.get_player_name(GameManager.current_player_index)
	if GameManager.round_summary_pending:
		current_player_name = "End of Round"
	if GameManager.game_over:
		current_player_name = _game_over_status_text()
	update_round_ui(round, current_player_name)


func update_round_ui(round: int, current_player_name: String) -> void:
	print("Updating round UI: Round %d, Current Player: %s" % [round, current_player_name])
	var safe_player_name: String = current_player_name.replace("[", "\\[").replace("]", "\\]")
	round_number_label.clear()
	round_number_label.parse_bbcode("[color=#8C8C8E][font_size=12][b]#  ROUND[/b][/font_size][/color]\n[color=#2C2C2E][font_size=28][b]%d[/b][/font_size][/color]" % round)
	
	current_player_label.clear()
	current_player_label.parse_bbcode("[color=#8C8C8E][font_size=12][b]CURRENT TURN[/b][/font_size][/color]\n[color=#2C2C2E][font_size=18][b]%s[/b][/font_size][/color]" % safe_player_name)
	_update_action_buttons_state()
	_update_claim_status_label()
	_update_pile_view()
	_update_round_rules_ui()
	_update_round_summary_overlay()
	_update_game_over_overlay()
	_refresh_score_sheet_if_open()
	_debug_turn_state("update_round_ui")

func _on_private_hand_updated(_cards: Array) -> void:
	_render_local_hand()
	_update_staged_put_down_ui()

func _on_private_put_down_buffer_updated(_cards_data: Array) -> void:
	_update_staged_put_down_ui()

func _render_local_hand() -> void:
	if not _ensure_hand_nodes():
		return
	_reset_drag_state()
	_clear_selected_cards(false)
	for child in hand_container.get_children():
		child.queue_free()
	var my_peer_id: int = Network_Manager.get_local_player_seat_id()
	if not GameManager.player_hands.has(my_peer_id):
		if hand_title != null:
			hand_title.text = "Your Hand"
		if hand_count_label != null:
			hand_count_label.text = "0 cards"
		return
	var cards: Array = GameManager.player_hands[my_peer_id]
	if hand_title != null:
		hand_title.text = "Your Hand"
	if hand_count_label != null:
		hand_count_label.text = "%d cards" % cards.size()
	var drafted_cards: Array[Card] = put_down_draft.get_cards()
	for c in cards:
		if not (c is Card):
			continue
		var card_view: CardView = CARD_VIEW_SCENE.instantiate() as CardView
		if card_view == null:
			continue
		hand_container.add_child(card_view)
		card_view.set_card(c)
		card_view.apply_scale_ratio(1.0)
		for index in drafted_cards.size():
			if drafted_cards[index].to_dict() == c.to_dict():
				drafted_cards.remove_at(index)
				card_view.set_meta("in_put_down_draft", true)
				card_view.modulate.a = 0.4
				break
		card_view.gui_input.connect(_on_card_gui_input.bind(card_view))
	hand_container.add_theme_constant_override("separation", int(HAND_CARD_SPACING))
	if hand_scroll != null:
		hand_scroll.scroll_horizontal = 0
	_update_action_buttons_state()
	_update_claim_status_label()
	_update_pile_view()
	_update_round_rules_ui()
	_update_staged_put_down_ui()

func _configure_touch_layout() -> void:
	var touch_theme: Theme = MORNING_DIGEST_THEME.duplicate() as Theme
	touch_theme.default_font_size = 24
	theme = touch_theme
	$RoundDataContainer.theme = touch_theme
	var controls: Control = $RoundDataContainer/BottomControlsBar
	var hand_panel: Control = $RoundDataContainer/HandAreaPanel
	hand_panel.offset_top = -250.0
	hand_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	controls.offset_top = -326.0
	controls.offset_bottom = -254.0
	var status: Control = $RoundDataContainer/ClaimStatusLabel
	status.offset_top = -384.0
	status.offset_bottom = -336.0
	var staged: Control = $RoundDataContainer/StagedAreaPanel
	staged.offset_top = -464.0
	staged.offset_bottom = -388.0
	var round_data: Control = $RoundDataContainer/MC
	round_data.offset_left = -302.0
	var draft: Control = $PutDownDraftPanel
	draft.offset_left = -620.0
	draft.offset_right = 620.0
	draft.offset_top = 12.0
	draft.offset_bottom = -270.0
	var header: HBoxContainer = $RoundDataContainer/HandAreaPanel/ContentMargin/HandAreaVB/Header
	_move_left = Button.new()
	_move_right = Button.new()
	for button in [_move_left, _move_right]:
		header.add_child(button)
		_style_card_button(button)
		button.custom_minimum_size.x = 110.0
		button.disabled = true
	_move_left.text = "Left"
	_move_right.text = "Right"
	_move_left.pressed.connect(_move_selected_card.bind(-1))
	_move_right.pressed.connect(_move_selected_card.bind(1))
	hand_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO

func _move_selected_card(direction: int) -> void:
	_prune_selected_cards()
	if _selected_cards.size() != 1 or hand_container == null:
		return
	var card: CardView = _selected_cards[0]
	var destination: int = card.get_index() + direction
	if destination < 0 or destination >= hand_container.get_child_count():
		return
	hand_container.move_child(card, destination)
	_apply_hand_order_to_game_state()
	hand_scroll.ensure_control_visible(card)
	_update_action_buttons_state()

func _input(event: InputEvent) -> void:
	if _meld_viewer != null and _meld_viewer.visible and event is InputEventKey:
		var key: InputEventKey = event as InputEventKey
		if key.pressed and not key.echo and key.keycode == KEY_ESCAPE:
			_close_meld_viewer()
			get_viewport().set_input_as_handled()
			return
		if key.pressed and key.keycode == KEY_TAB:
			var controls: Array[Button] = [_meld_viewer_back]
			for button in _viewer_add_buttons:
				if button.visible and not button.disabled:
					controls.append(button)
			var index: int = controls.find(get_viewport().gui_get_focus_owner())
			var direction: int = -1 if key.shift_pressed else 1
			controls[posmod(index + direction, controls.size())].grab_focus()
			get_viewport().set_input_as_handled()
			return
	if _touch_card == null or not event is InputEventScreenTouch:
		return
	var touch: InputEventScreenTouch = event as InputEventScreenTouch
	if touch.index != _touch_index or touch.pressed:
		return
	var card: CardView = _touch_card
	_touch_card = null
	_touch_index = -1
	if is_instance_valid(card) and touch.position.distance_to(_touch_start) < 24.0:
		_toggle_selected_card(card)

func _on_card_gui_input(event: InputEvent, card_view: CardView) -> void:
	if TouchLayout.is_enabled():
		if event is InputEventScreenTouch:
			var touch: InputEventScreenTouch = event as InputEventScreenTouch
			if touch.pressed and _touch_card == null:
				_touch_card = card_view
				_touch_index = touch.index
				_touch_start = card_view.get_global_transform_with_canvas() * touch.position
		return
	if _dragging_card != null:
		return
	if event is InputEventMouseButton:
		var mouse_button: InputEventMouseButton = event as InputEventMouseButton
		if mouse_button.button_index == MOUSE_BUTTON_LEFT and mouse_button.pressed and mouse_button.shift_pressed:
			_toggle_selected_card(card_view)
			get_viewport().set_input_as_handled()
			return
		if mouse_button.button_index == MOUSE_BUTTON_LEFT and mouse_button.pressed:
			_begin_card_drag(card_view, mouse_button.global_position)
			get_viewport().set_input_as_handled()

func _unhandled_input(event: InputEvent) -> void:
	if _dragging_card == null:
		return
	if event is InputEventMouseMotion:
		var mouse_motion: InputEventMouseMotion = event as InputEventMouseMotion
		_update_card_drag(mouse_motion.global_position)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		var mouse_button: InputEventMouseButton = event as InputEventMouseButton
		if mouse_button.button_index == MOUSE_BUTTON_LEFT and not mouse_button.pressed:
			_finish_card_drag(mouse_button.global_position)
			get_viewport().set_input_as_handled()

func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey:
		return
	var key_event: InputEventKey = event as InputEventKey
	if key_event.keycode != KEY_ESCAPE or not key_event.pressed or key_event.echo:
		return
	if _meld_viewer != null and _meld_viewer.visible:
		_close_meld_viewer()
		get_viewport().set_input_as_handled()
		return
	if settings_overlay == null:
		return
	_toggle_settings_menu()
	get_viewport().set_input_as_handled()

func _ensure_settings_menu() -> void:
	if settings_button != null:
		return
	settings_button = Button.new()
	settings_button.name = "SettingsButton"
	settings_button.text = "Menu"
	settings_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	settings_button.pressed.connect(_toggle_settings_menu)
	var round_data_container: VBoxContainer = get_node_or_null("RoundDataContainer/MC/VBCRoundData") as VBoxContainer
	if round_data_container == null:
		push_error("Settings menu button requires RoundDataContainer/MC/VBCRoundData.")
		return
	round_data_container.add_child(settings_button)
	round_data_container.move_child(settings_button, 0)
	MDTheme.apply_button(settings_button, 18)

	settings_overlay = ColorRect.new()
	settings_overlay.name = "SettingsOverlay"
	settings_overlay.color = Color(0.035, 0.055, 0.07, 0.72)
	settings_overlay.visible = false
	settings_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	settings_overlay.z_index = 200
	settings_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(settings_overlay)

	var center: CenterContainer = CenterContainer.new()
	center.name = "Center"
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	settings_overlay.add_child(center)

	var panel: PanelContainer = PanelContainer.new()
	panel.name = "Panel"
	panel.custom_minimum_size = Vector2(580.0, 560.0)
	panel.theme = MORNING_DIGEST_THEME
	center.add_child(panel)

	var margin: MarginContainer = MarginContainer.new()
	margin.name = "Margin"
	margin.add_theme_constant_override("margin_left", 24)
	margin.add_theme_constant_override("margin_top", 20)
	margin.add_theme_constant_override("margin_right", 24)
	margin.add_theme_constant_override("margin_bottom", 20)
	panel.add_child(margin)

	var content: VBoxContainer = VBoxContainer.new()
	content.name = "Content"
	content.add_theme_constant_override("separation", 12)
	margin.add_child(content)

	var header: HBoxContainer = HBoxContainer.new()
	header.name = "Header"
	content.add_child(header)
	var title: Label = Label.new()
	title.text = "Game Menu"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 24)
	header.add_child(title)
	var close_button: Button = Button.new()
	close_button.name = "CloseButton"
	close_button.text = "Close"
	close_button.pressed.connect(_close_settings_menu)
	header.add_child(close_button)
	MDTheme.apply_button(close_button, 16)

	var sound_row: HBoxContainer = HBoxContainer.new()
	sound_row.name = "SoundRow"
	sound_row.add_theme_constant_override("separation", 12)
	content.add_child(sound_row)
	var sound_label: Label = Label.new()
	sound_label.text = "Sound volume"
	sound_label.custom_minimum_size.x = 130.0
	sound_row.add_child(sound_label)
	settings_volume_slider = HSlider.new()
	settings_volume_slider.name = "VolumeSlider"
	settings_volume_slider.min_value = 0.0
	settings_volume_slider.max_value = 100.0
	settings_volume_slider.step = 1.0
	settings_volume_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	settings_volume_slider.value = PlayerSettings.get_master_volume() * 100.0
	settings_volume_slider.value_changed.connect(_on_settings_volume_changed)
	sound_row.add_child(settings_volume_slider)
	settings_volume_label = Label.new()
	settings_volume_label.name = "VolumeLabel"
	settings_volume_label.custom_minimum_size.x = 44.0
	settings_volume_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	sound_row.add_child(settings_volume_label)
	_update_settings_volume_label(settings_volume_slider.value)

	var rules_title: Label = Label.new()
	rules_title.text = "Round Rules"
	rules_title.add_theme_font_size_override("font_size", 20)
	content.add_child(rules_title)
	var rules_scroll: ScrollContainer = ScrollContainer.new()
	rules_scroll.name = "RulesScroll"
	rules_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rules_scroll.custom_minimum_size.y = 300.0
	content.add_child(rules_scroll)
	settings_round_rules = VBoxContainer.new()
	settings_round_rules.name = "RoundRules"
	settings_round_rules.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	settings_round_rules.add_theme_constant_override("separation", 10)
	rules_scroll.add_child(settings_round_rules)

	var quit_button: Button = Button.new()
	quit_button.name = "QuitButton"
	quit_button.text = "Quit to Main Menu"
	quit_button.pressed.connect(_on_leave_game_pressed)
	content.add_child(quit_button)
	MDTheme.apply_button(quit_button, 18)
	_refresh_settings_round_rules()

func _toggle_settings_menu() -> void:
	if settings_overlay == null:
		return
	settings_overlay.visible = not settings_overlay.visible
	if settings_overlay.visible:
		_refresh_settings_round_rules()
		settings_volume_slider.grab_focus()
	else:
		settings_button.grab_focus()

func _close_settings_menu() -> void:
	if settings_overlay == null:
		return
	settings_overlay.visible = false
	settings_button.grab_focus()

func _on_settings_volume_changed(value: float) -> void:
	PlayerSettings.set_master_volume(value / 100.0)
	_update_settings_volume_label(value)

func _update_settings_volume_label(value: float) -> void:
	if settings_volume_label != null:
		settings_volume_label.text = "%d%%" % roundi(value)

func _refresh_settings_round_rules() -> void:
	if settings_round_rules == null:
		return
	for child in settings_round_rules.get_children():
		child.queue_free()
	var requirements: Array = GameManager.round_requirements_data
	if requirements.is_empty():
		var current_requirement: Dictionary = GameManager.get_current_round_requirement_dict()
		if not current_requirement.is_empty():
			requirements = [current_requirement]
	if requirements.is_empty():
		var unavailable: Label = Label.new()
		unavailable.text = "Round rules are not available yet."
		settings_round_rules.add_child(unavailable)
		return
	for raw_requirement in requirements:
		if typeof(raw_requirement) != TYPE_DICTIONARY:
			continue
		var requirement: Dictionary = raw_requirement as Dictionary
		var round_number: int = int(requirement.get("round", 0))
		var details: Array[String] = []
		var deal_count: int = int(requirement.get("deal_count", 0))
		if deal_count > 0:
			details.append("Deal %d cards" % deal_count)
		details.append_array(_put_down_requirement_details(requirement))
		if details.is_empty():
			details.append("No meld requirement")
		var round_label: Label = Label.new()
		round_label.name = "RoundRule%d" % round_number
		round_label.text = "Round %d\n%s" % [round_number, " · ".join(details)]
		round_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		round_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		settings_round_rules.add_child(round_label)

func _put_down_requirement_details(requirement: Dictionary) -> Array[String]:
	var details: Array[String] = []
	var sets_required: int = int(requirement.get("sets_of_3", 0))
	if sets_required > 0:
		details.append("%d %s of 3" % [sets_required, "set" if sets_required == 1 else "sets"])
	var runs_of_four: int = int(requirement.get("runs_of_4", 0))
	if runs_of_four > 0:
		details.append("%d %s of 4" % [runs_of_four, "run" if runs_of_four == 1 else "runs"])
	var runs_of_seven: int = int(requirement.get("runs_of_7", 0))
	if runs_of_seven > 0:
		details.append("%d %s of 7" % [runs_of_seven, "run" if runs_of_seven == 1 else "runs"])
	if bool(requirement.get("all_cards", false)):
		details.append("Use all cards to go out")
	return details

func _begin_card_drag(card_view: CardView, mouse_global: Vector2) -> void:
	if hand_container == null:
		return
	if card_view == null:
		return
	if card_view.get_parent() != hand_container:
		return
	_dragging_card = card_view
	_drag_mouse_offset = mouse_global - card_view.global_position

	var original_index: int = card_view.get_index()
	hand_container.remove_child(card_view)
	_create_drag_placeholder(card_view)
	hand_container.move_child(_drag_placeholder, original_index)
	_create_drag_visual(card_view)
	set_process_unhandled_input(true)
	_update_card_drag(mouse_global)

func _update_card_drag(mouse_global: Vector2) -> void:
	if _dragging_card == null:
		return
	if _drag_visual != null:
		_drag_visual.global_position = mouse_global - _drag_mouse_offset
	_move_placeholder_to_mouse(mouse_global.x)

func _finish_card_drag(mouse_global: Vector2) -> void:
	if _dragging_card == null:
		return
	_update_card_drag(mouse_global)

	var target_index: int = 0
	if _drag_placeholder != null and _drag_placeholder.get_parent() == hand_container:
		target_index = _drag_placeholder.get_index()
		hand_container.remove_child(_drag_placeholder)
		_drag_placeholder.queue_free()
	_drag_placeholder = null

	hand_container.add_child(_dragging_card)
	var clamped_index: int = clampi(target_index, 0, hand_container.get_child_count() - 1)
	hand_container.move_child(_dragging_card, clamped_index)

	if _drag_visual != null:
		_drag_visual.queue_free()
	_drag_visual = null
	_dragging_card = null
	_drag_mouse_offset = Vector2.ZERO
	set_process_unhandled_input(false)
	_apply_hand_order_to_game_state()

func _create_drag_visual(source_card: CardView) -> void:
	var drag_visual: CardView = CARD_VIEW_SCENE.instantiate() as CardView
	if drag_visual == null:
		return
	drag_visual.top_level = true
	drag_visual.mouse_filter = Control.MOUSE_FILTER_IGNORE
	drag_visual.z_index = 100
	drag_visual.modulate = Color(1.0, 1.0, 1.0, 0.78)
	drag_visual.set_card(source_card.get_card())
	drag_visual.apply_scale_ratio(1.0)
	add_child(drag_visual)
	_drag_visual = drag_visual

func _create_drag_placeholder(source_card: CardView) -> void:
	if hand_container == null:
		return
	var placeholder: PanelContainer = PanelContainer.new()
	placeholder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	placeholder.custom_minimum_size = source_card.get_combined_minimum_size()
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = MDTheme.ACCENT_BLUE_BG
	style.border_color = MDTheme.ACCENT_BLUE
	style.set_border_width_all(2)
	style.set_corner_radius_all(8)
	placeholder.add_theme_stylebox_override("panel", style)
	hand_container.add_child(placeholder)
	_drag_placeholder = placeholder

func _move_placeholder_to_mouse(mouse_global_x: float) -> void:
	if hand_container == null:
		return
	if _drag_placeholder == null:
		return
	if _drag_placeholder.get_parent() != hand_container:
		return

	hand_container.remove_child(_drag_placeholder)
	var target_index: int = hand_container.get_child_count()
	for i in range(hand_container.get_child_count()):
		var child: Node = hand_container.get_child(i)
		if not (child is Control):
			continue
		var child_control: Control = child as Control
		var center_x: float = child_control.global_position.x + (child_control.size.x * 0.5)
		if mouse_global_x < center_x:
			target_index = i
			break
	hand_container.add_child(_drag_placeholder)
	hand_container.move_child(_drag_placeholder, target_index)

func _apply_hand_order_to_game_state() -> void:
	if hand_container == null:
		return
	var my_peer_id: int = Network_Manager.get_local_player_seat_id()
	if not GameManager.player_hands.has(my_peer_id):
		return
	var reordered_cards: Array[Card] = []
	var serialized_cards: Array = []
	for child in hand_container.get_children():
		if child is CardView:
			var card_view: CardView = child as CardView
			var card_data: Card = card_view.get_card()
			if card_data != null:
				reordered_cards.append(card_data)
				serialized_cards.append(card_data.to_dict())
	GameManager.player_hands[my_peer_id] = reordered_cards

	# Send reorder to authoritative server so order is persisted.
	if not multiplayer.is_server() and not OS.has_feature("server"):
		if multiplayer.multiplayer_peer != null:
			Network_Manager.rpc_id(1, "register_hand_reorder", serialized_cards)

func _reset_drag_state() -> void:
	if _drag_visual != null:
		_drag_visual.queue_free()
	_drag_visual = null
	if _drag_placeholder != null:
		if hand_container != null and _drag_placeholder.get_parent() == hand_container:
			hand_container.remove_child(_drag_placeholder)
		_drag_placeholder.queue_free()
	_drag_placeholder = null
	if _dragging_card != null and _dragging_card.get_parent() == null:
		_dragging_card.queue_free()
	_dragging_card = null
	_drag_mouse_offset = Vector2.ZERO
	set_process_unhandled_input(false)

func _ensure_hand_nodes() -> bool:
	if hand_container != null and hand_title != null:
		return true
	_resolve_hand_nodes()
	return hand_container != null and hand_title != null

func _resolve_hand_nodes() -> void:
	var round_data: Node = get_node_or_null("RoundDataContainer")
	if round_data == null:
		return

	hand_title = get_node_or_null("RoundDataContainer/HandAreaPanel/ContentMargin/HandAreaVB/Header/HandTitle") as Label
	hand_goal_label = get_node_or_null("RoundDataContainer/HandAreaPanel/ContentMargin/HandAreaVB/Header/HandGoalLabel") as Label
	hand_count_label = get_node_or_null("RoundDataContainer/HandAreaPanel/ContentMargin/HandAreaVB/Header/HandCountLabel") as Label
	score_sheet_button = get_node_or_null("RoundDataContainer/BottomControlsBar/ActionBar/ScoreSheetButton") as Button
	round_rules_button = get_node_or_null("RoundDataContainer/BottomControlsBar/ActionBar/RoundRulesButton") as Button
	debug_end_game_button = get_node_or_null("RoundDataContainer/BottomControlsBar/ActionBar/DebugEndGameButton") as Button
	put_down_button = get_node_or_null("RoundDataContainer/BottomControlsBar/ActionBar/PutDownButton") as Button
	discard_selected_button = get_node_or_null("RoundDataContainer/BottomControlsBar/ActionBar/DiscardSelectedButton") as Button
	clear_selection_button = get_node_or_null("RoundDataContainer/BottomControlsBar/ActionBar/ClearSelectionButton") as Button
	claim_status_label = get_node_or_null("RoundDataContainer/ClaimStatusLabel") as Label
	claim_window_panel = get_node_or_null("RoundDataContainer/ClaimWindowPanel") as PanelContainer
	claim_window_timer_label = get_node_or_null("RoundDataContainer/ClaimWindowPanel/Margin/VB/Header/TimerLabel") as Label
	claim_window_toggle_button = get_node_or_null("RoundDataContainer/ClaimWindowPanel/Margin/VB/Header/ToggleButton") as Button
	claim_window_table_header = get_node_or_null("RoundDataContainer/ClaimWindowPanel/Margin/VB/TableHeader") as HBoxContainer
	claim_window_rows = get_node_or_null("RoundDataContainer/ClaimWindowPanel/Margin/VB/Rows") as VBoxContainer
	staged_panel = get_node_or_null("RoundDataContainer/StagedAreaPanel") as PanelContainer
	staged_title_label = get_node_or_null("RoundDataContainer/StagedAreaPanel/VB/StagedAreaTitle") as Label
	staged_scroll = get_node_or_null("RoundDataContainer/StagedAreaPanel/VB/StagedAreaScroll") as ScrollContainer
	staged_container = get_node_or_null("RoundDataContainer/StagedAreaPanel/VB/StagedAreaScroll/StagedAreaContainer") as HBoxContainer
	pile_title_label = get_node_or_null("RoundDataContainer/PileContainer/PileTitle") as Label
	pile_card_holder = get_node_or_null("RoundDataContainer/PileContainer/PileCardHolder") as CenterContainer
	round_rules_label = get_node_or_null("RoundDataContainer/RoundRulesPanel/RoundRulesLabel") as Label
	turn_pickup_restore_button = get_node_or_null("RoundDataContainer/BottomControlsBar/ActionBar/TurnPickupRestoreButton") as Button
	game_over_overlay = get_node_or_null("RoundDataContainer/GameOverOverlay") as ColorRect
	game_over_title_label = get_node_or_null("RoundDataContainer/GameOverOverlay/Center/Panel/VB/TitleLabel") as Label
	game_over_status_label = get_node_or_null("RoundDataContainer/GameOverOverlay/Center/Panel/VB/StatusLabel") as Label
	game_over_scores_text = get_node_or_null("RoundDataContainer/GameOverOverlay/Center/Panel/VB/ScoresText") as RichTextLabel
	play_again_game_button = get_node_or_null("RoundDataContainer/GameOverOverlay/Center/Panel/VB/Buttons/PlayAgainButton") as Button
	leave_game_button = get_node_or_null("RoundDataContainer/GameOverOverlay/Center/Panel/VB/Buttons/LeaveGameButton") as Button
	round_summary_overlay = get_node_or_null("RoundDataContainer/RoundSummaryOverlay") as ColorRect
	round_summary_title_label = get_node_or_null("RoundDataContainer/RoundSummaryOverlay/Center/Panel/Margin/VB/TitleLabel") as Label
	round_summary_leader_label = get_node_or_null("RoundDataContainer/RoundSummaryOverlay/Center/Panel/Margin/VB/LeaderBar/LeaderLabel") as Label
	round_summary_leader_total_label = get_node_or_null("RoundDataContainer/RoundSummaryOverlay/Center/Panel/Margin/VB/LeaderBar/LeaderTotalLabel") as Label
	round_summary_rows = get_node_or_null("RoundDataContainer/RoundSummaryOverlay/Center/Panel/Margin/VB/Rows") as VBoxContainer
	round_summary_status_label = get_node_or_null("RoundDataContainer/RoundSummaryOverlay/Center/Panel/Margin/VB/StatusLabel") as Label
	next_round_button = get_node_or_null("RoundDataContainer/RoundSummaryOverlay/Center/Panel/Margin/VB/NextRoundButton") as Button

	hand_scroll = get_node_or_null("RoundDataContainer/HandAreaPanel/ContentMargin/HandAreaVB/HandScroll") as ScrollContainer
	hand_container = get_node_or_null("RoundDataContainer/HandAreaPanel/ContentMargin/HandAreaVB/HandScroll/HandContainer") as HBoxContainer

	# Backward-compatible fallback if a scene still uses direct HandContainer.
	if hand_title == null:
		hand_title = get_node_or_null("RoundDataContainer/HandTitle") as Label
	if score_sheet_button == null:
		score_sheet_button = get_node_or_null("RoundDataContainer/ActionBar/ScoreSheetButton") as Button
	if round_rules_button == null:
		round_rules_button = get_node_or_null("RoundDataContainer/ActionBar/RoundRulesButton") as Button
	if debug_end_game_button == null:
		debug_end_game_button = get_node_or_null("RoundDataContainer/ActionBar/DebugEndGameButton") as Button
	if put_down_button == null:
		put_down_button = get_node_or_null("RoundDataContainer/ActionBar/PutDownButton") as Button
	if discard_selected_button == null:
		discard_selected_button = get_node_or_null("RoundDataContainer/ActionBar/DiscardSelectedButton") as Button
	if clear_selection_button == null:
		clear_selection_button = get_node_or_null("RoundDataContainer/ActionBar/ClearSelectionButton") as Button
	if hand_scroll == null:
		hand_scroll = get_node_or_null("RoundDataContainer/HandScroll") as ScrollContainer
	if hand_container == null:
		hand_container = get_node_or_null("RoundDataContainer/HandScroll/HandContainer") as HBoxContainer
	if hand_container == null:
		hand_container = get_node_or_null("RoundDataContainer/HandContainer") as HBoxContainer

func _update_staged_put_down_ui() -> void:
	if staged_panel == null or staged_title_label == null or staged_container == null:
		return
	for child in staged_container.get_children():
		child.queue_free()
	var staged_cards_data: Array = GameManager.get_private_put_down_buffer()
	var staged_count: int = staged_cards_data.size()
	staged_title_label.text = "Staging Area (%d)" % staged_count
	if staged_count <= 0:
		staged_panel.visible = false
		return
	staged_panel.visible = true
	staged_container.add_theme_constant_override("separation", int(BASE_HAND_SPACING))
	for raw in staged_cards_data:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var card_dict: Dictionary = raw
		var card: Card = Card.from_dict(card_dict)
		if card == null:
			continue
		var card_view: CardView = CARD_VIEW_SCENE.instantiate() as CardView
		if card_view == null:
			continue
		card_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card_view.set_card(card)
		card_view.apply_scale_ratio(STAGED_CARD_SCALE)
		staged_container.add_child(card_view)
	if staged_scroll != null:
		staged_scroll.scroll_horizontal = 0

func _toggle_selected_card(card_view: CardView) -> void:
	if card_view == null or card_view.has_meta("in_put_down_draft"):
		return
	if not _can_local_select_cards():
		return
	_prune_selected_cards()
	if card_view.is_selected():
		card_view.set_selected(false)
		_selected_cards.erase(card_view)
	else:
		card_view.set_selected(true)
		_selected_cards.append(card_view)
	_update_action_buttons_state()
	_update_claim_status_label()

func _prune_selected_cards() -> void:
	var next_selected: Array[CardView] = []
	for selected_card in _selected_cards:
		if not is_instance_valid(selected_card):
			continue
		if selected_card.get_parent() != hand_container:
			continue
		if not selected_card.is_selected():
			continue
		next_selected.append(selected_card)
	_selected_cards = next_selected

func _clear_selected_cards(update_ui: bool = true) -> void:
	for selected_card in _selected_cards:
		if is_instance_valid(selected_card):
			selected_card.set_selected(false)
	_selected_cards.clear()
	if update_ui:
		_update_action_buttons_state()
		_update_claim_status_label()

func _selected_cards_payload() -> Array:
	_prune_selected_cards()
	var payload: Array = []
	for selected_card in _selected_cards:
		if not is_instance_valid(selected_card):
			continue
		var card_data: Card = selected_card.get_card()
		if card_data == null:
			continue
		payload.append(card_data.to_dict())
	return payload

func _update_pile_view() -> void:
	if pile_title_label == null or pile_card_holder == null:
		return
	var top_card: Card = GameManager.get_discard_top_card()
	if top_card == null:
		pile_title_label.text = "Pile (empty)"
		if pile_card_view != null:
			pile_card_view.visible = false
		return
	pile_title_label.text = "Pile"
	var pile_view: CardView = _ensure_pile_card_view()
	if pile_view == null:
		return
	pile_view.visible = true
	pile_view.set_card(top_card)
	pile_view.apply_scale_ratio(PILE_CARD_SCALE)

func _ensure_pile_card_view() -> CardView:
	if pile_card_holder == null:
		return null
	if pile_card_view != null and is_instance_valid(pile_card_view):
		return pile_card_view
	var existing_node: Node = pile_card_holder.get_node_or_null("PileCardView")
	if existing_node is CardView:
		pile_card_view = existing_node as CardView
		return pile_card_view
	var new_pile_card_view: CardView = CARD_VIEW_SCENE.instantiate() as CardView
	if new_pile_card_view == null:
		return null
	new_pile_card_view.name = "PileCardView"
	new_pile_card_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pile_card_holder.add_child(new_pile_card_view)
	pile_card_view = new_pile_card_view
	return pile_card_view

func _update_round_rules_ui() -> void:
	if hand_goal_label != null:
		var requirement: Dictionary = GameManager.get_current_round_requirement_dict()
		hand_goal_label.visible = not requirement.is_empty()
		if hand_goal_label.visible:
			var details: Array[String] = _put_down_requirement_details(requirement)
			if details.is_empty():
				details.append("No meld requirement")
			hand_goal_label.text = "Put Down: %s" % " · ".join(details)
	if round_rules_label != null:
		round_rules_label.text = _build_round_rules_text()
	_refresh_round_rules_popup_if_open()

func _build_round_rules_text() -> String:
	var round_num: int = int(GameManager.round_number)
	var requirement: Dictionary = GameManager.get_current_round_requirement_dict()
	if GameManager.game_over:
		return "Game Over\nOpen Score Sheet for final standings."
	if requirement.is_empty():
		return "Round %d Requirements\nWaiting for rules from server..." % round_num

	var sets_required: int = int(requirement.get("sets_of_3", 0))
	var runs4_required: int = int(requirement.get("runs_of_4", 0))
	var runs7_required: int = int(requirement.get("runs_of_7", 0))
	var all_cards_required: bool = bool(requirement.get("all_cards", false))
	var local_peer_id: int = Network_Manager.get_local_player_seat_id()
	var progress: Dictionary = GameManager.get_put_down_progress_for_peer(local_peer_id)
	var set_numbers: Array[int] = _variant_to_int_array(progress.get("set_numbers", []))
	var run4_suits: Array[int] = _variant_to_int_array(progress.get("run4_suits", []))
	var run7_suits: Array[int] = _variant_to_int_array(progress.get("run7_suits", []))

	var slot_lines: Array[String] = []
	for i in range(sets_required):
		var set_line: String = "[ ] Set of 3 #%d" % [i + 1]
		if i < set_numbers.size():
			set_line = "[x] Set of 3 #%d (%s)" % [i + 1, _rank_text(set_numbers[i])]
		slot_lines.append(set_line)
	for i in range(runs4_required):
		var run4_line: String = "[ ] Run of 4 #%d" % [i + 1]
		if i < run4_suits.size():
			run4_line = "[x] Run of 4 #%d (%s)" % [i + 1, _suit_text(run4_suits[i])]
		slot_lines.append(run4_line)
	for i in range(runs7_required):
		var run7_line: String = "[ ] Run of 7 #%d" % [i + 1]
		if i < run7_suits.size():
			run7_line = "[x] Run of 7 #%d (%s)" % [i + 1, _suit_text(run7_suits[i])]
		slot_lines.append(run7_line)
	if slot_lines.is_empty():
		slot_lines.append("No meld slots required")

	var slots_text: String = ""
	for i in range(slot_lines.size()):
		if i > 0:
			slots_text += "\n"
		slots_text += slot_lines[i]

	var all_cards_text: String = "No"
	if all_cards_required:
		all_cards_text = "Yes"
	var put_down_status_text: String = "Pending"
	if local_peer_id > 0 and GameManager.has_player_put_down(local_peer_id):
		put_down_status_text = "Complete"

	return "Round %d Put Down Slots\n%s\nFill all slots and confirm Put Down in one turn.\nRules: no duplicate set rank, no duplicate run suit\nAll cards required: %s\nWild cards: 2s\nYour put down: %s" % [
		round_num,
		slots_text,
		all_cards_text,
		put_down_status_text
	]

func _variant_to_int_array(values: Variant) -> Array[int]:
	var result: Array[int] = []
	if typeof(values) != TYPE_ARRAY:
		return result
	var raw_array: Array = values
	for raw in raw_array:
		result.append(int(raw))
	return result

func _build_score_sheet_text() -> String:
	var lines: Array[String] = ["Score Sheet (lowest total wins)"]
	var score_sheet: Array = GameManager.get_score_sheet_data()
	if score_sheet.is_empty():
		lines.append("No round scores yet.")
	else:
		lines.append("Rounds:")
		for raw_round in score_sheet:
			if typeof(raw_round) != TYPE_DICTIONARY:
				continue
			var round_entry: Dictionary = raw_round
			var round_num: int = int(round_entry.get("round", 0))
			var row_parts: Array[String] = []
			var rows_raw: Variant = round_entry.get("rows", [])
			if typeof(rows_raw) == TYPE_ARRAY:
				var rows: Array = rows_raw
				for raw_row in rows:
					if typeof(raw_row) != TYPE_DICTIONARY:
						continue
					var row: Dictionary = raw_row
					row_parts.append("%s +%d" % [
						str(row.get("name", "Unknown")),
						int(row.get("round_points", 0))
					])
			if row_parts.is_empty():
				continue
			lines.append("R%d: %s" % [round_num, ", ".join(row_parts)])
	var totals: Array = _sorted_score_totals()
	if not totals.is_empty():
		lines.append("Totals:")
		for raw_total in totals:
			if typeof(raw_total) != TYPE_DICTIONARY:
				continue
			var total_row: Dictionary = raw_total
			lines.append("%s: %d" % [
				str(total_row.get("name", "Unknown")),
				int(total_row.get("score", 0))
			])
	if GameManager.game_over:
		lines.append(_game_over_status_text())
	return "\n".join(lines)

func _sorted_score_totals() -> Array:
	var totals: Array = []
	var peer_ids: Array = GameManager.players.keys()
	peer_ids.sort()
	for raw_peer_id in peer_ids:
		var peer_id: int = int(raw_peer_id)
		totals.append({
			"peer_id": peer_id,
			"name": _player_name_from_peer_id(peer_id),
			"score": _player_score_from_peer_id(peer_id)
		})
	totals.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var score_a: int = int(a.get("score", 0))
		var score_b: int = int(b.get("score", 0))
		if score_a == score_b:
			return str(a.get("name", "")) < str(b.get("name", ""))
		return score_a < score_b
	)
	return totals

func _game_over_status_text() -> String:
	var winner_ids: Array = GameManager.get_winning_peer_ids()
	if winner_ids.is_empty():
		return "Game Over"
	var winner_names: Array[String] = []
	for raw_winner_id in winner_ids:
		winner_names.append(_player_name_from_peer_id(int(raw_winner_id)))
	if winner_names.size() == 1:
		return "Winner: %s" % winner_names[0]
	return "Winners: %s" % ", ".join(winner_names)

func _update_play_again_votes_from_state(state: Dictionary) -> void:
	_play_again_vote_peer_ids.clear()
	var raw_votes: Variant = state.get("play_again_peer_ids", [])
	if typeof(raw_votes) != TYPE_ARRAY:
		return
	var raw_votes_array: Array = raw_votes
	for raw_peer_id in raw_votes_array:
		_play_again_vote_peer_ids.append(int(raw_peer_id))

func _local_has_play_again_vote() -> bool:
	var local_peer_id: int = Network_Manager.get_local_player_seat_id()
	if local_peer_id <= 0:
		return false
	return _play_again_vote_peer_ids.has(local_peer_id)

func _update_next_round_votes_from_state(state: Dictionary) -> void:
	_next_round_vote_peer_ids.clear()
	var raw_votes: Variant = state.get("round_summary_continue_peer_ids", [])
	if typeof(raw_votes) != TYPE_ARRAY:
		return
	var raw_votes_array: Array = raw_votes
	for raw_peer_id in raw_votes_array:
		_next_round_vote_peer_ids.append(int(raw_peer_id))

func _local_has_next_round_vote() -> bool:
	var local_peer_id: int = Network_Manager.get_local_player_seat_id()
	if local_peer_id <= 0:
		return false
	return _next_round_vote_peer_ids.has(local_peer_id)

func _update_game_over_overlay() -> void:
	if game_over_overlay == null:
		return
	var is_game_over: bool = GameManager.game_over
	if is_game_over:
		_close_meld_viewer()
	game_over_overlay.visible = is_game_over
	if not is_game_over:
		if play_again_game_button != null:
			play_again_game_button.disabled = false
		return

	if game_over_title_label != null:
		game_over_title_label.text = _game_over_status_text()
	if game_over_scores_text != null:
		game_over_scores_text.clear()
		game_over_scores_text.add_text(_build_score_sheet_text())
		game_over_scores_text.scroll_to_line(0)

	var total_players: int = int(GameManager.players.size())
	var vote_count: int = int(_play_again_vote_peer_ids.size())
	var local_voted: bool = _local_has_play_again_vote()
	if play_again_game_button != null:
		play_again_game_button.disabled = local_voted or total_players < 2
	if game_over_status_label != null:
		if total_players < 2:
			game_over_status_label.text = "Only one player connected. Returning to start screen..."
		elif vote_count >= total_players:
			game_over_status_label.text = "All players ready. Restarting game..."
		elif local_voted:
			game_over_status_label.text = "Waiting for other players... (%d/%d ready)" % [vote_count, total_players]
		else:
			game_over_status_label.text = "Press Play Again when you are ready. (%d/%d ready)" % [vote_count, total_players]

func _update_round_summary_overlay() -> void:
	if round_summary_overlay == null or round_summary_rows == null:
		return
	var should_show: bool = GameManager.round_summary_pending and not GameManager.game_over
	if should_show:
		_close_meld_viewer()
	round_summary_overlay.visible = should_show
	if not should_show:
		_round_summary_signature = ""
		if next_round_button != null:
			next_round_button.disabled = false
		return

	var summary: Dictionary = GameManager.pending_round_summary_data
	if summary.is_empty():
		summary = GameManager.get_latest_round_score_data()
	var completed_round: int = int(summary.get("round", GameManager.round_number))
	if round_summary_title_label != null:
		round_summary_title_label.text = "End of Round - Round %d" % completed_round
	var total_players: int = int(GameManager.players.size())
	var vote_count: int = int(_next_round_vote_peer_ids.size())
	var local_voted: bool = _local_has_next_round_vote()
	if round_summary_status_label != null:
		if local_voted:
			round_summary_status_label.text = "Waiting for other players... (%d/%d ready)" % [vote_count, total_players]
		else:
			round_summary_status_label.text = "Ready for next round: %d/%d" % [vote_count, total_players]
	if next_round_button != null:
		next_round_button.disabled = local_voted or total_players <= 0

	var rows: Array = _sorted_round_summary_rows(summary)
	_update_round_summary_leader(rows)
	var next_signature: String = _round_summary_signature_for_rows(completed_round, rows, Network_Manager.get_local_player_seat_id(), vote_count, local_voted)
	if next_signature == _round_summary_signature:
		return
	_round_summary_signature = next_signature
	for child in round_summary_rows.get_children():
		child.queue_free()
	for raw_row in rows:
		if typeof(raw_row) != TYPE_DICTIONARY:
			continue
		round_summary_rows.add_child(_build_round_summary_row(raw_row as Dictionary, Network_Manager.get_local_player_seat_id()))

func _sorted_round_summary_rows(summary: Dictionary) -> Array:
	var rows: Array = []
	var rows_raw: Variant = summary.get("rows", [])
	if typeof(rows_raw) == TYPE_ARRAY:
		var rows_array: Array = rows_raw
		for raw_row in rows_array:
			if typeof(raw_row) == TYPE_DICTIONARY:
				rows.append((raw_row as Dictionary).duplicate(true))
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var total_a: int = int(a.get("total_points", 0))
		var total_b: int = int(b.get("total_points", 0))
		if total_a == total_b:
			return str(a.get("name", "")) < str(b.get("name", ""))
		return total_a < total_b
	)
	return rows

func _update_round_summary_leader(rows: Array) -> void:
	_set_round_leader(rows, round_summary_leader_label, round_summary_leader_total_label)

func _set_round_leader(rows: Array, leader_label: Label, leader_total_label: Label) -> void:
	if rows.is_empty():
		if leader_label != null:
			leader_label.text = "Round Leader -"
		if leader_total_label != null:
			leader_total_label.text = "0 pts total"
		return
	var leader: Dictionary = rows[0]
	if leader_label != null:
		leader_label.text = "Round Leader - %s" % str(leader.get("name", "Unknown"))
	if leader_total_label != null:
		leader_total_label.text = "%d pts total" % int(leader.get("total_points", 0))

func _round_summary_signature_for_rows(round_number: int, rows: Array, highlighted_peer_id: int, vote_count: int, local_voted: bool) -> String:
	var parts: Array[String] = [str(round_number), str(highlighted_peer_id), str(vote_count), str(local_voted)]
	for raw_row in rows:
		if typeof(raw_row) != TYPE_DICTIONARY:
			continue
		var row: Dictionary = raw_row
		parts.append("%s:%s:%s:%s" % [
			str(row.get("peer_id", "")),
			str(row.get("name", "")),
			str(row.get("round_points", "")),
			str(row.get("total_points", ""))
		])
	return "|".join(parts)

func _build_round_summary_row(row_data: Dictionary, highlighted_peer_id: int) -> HBoxContainer:
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var peer_id: int = int(row_data.get("peer_id", -1))
	var name_label: RichTextLabel = RichTextLabel.new()
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.fit_content = true
	name_label.scroll_active = false
	name_label.bbcode_enabled = true
	var player_name: String = _escape_bbcode(str(row_data.get("name", "Unknown")))
	if peer_id == highlighted_peer_id:
		name_label.parse_bbcode("[b]%s[/b]" % player_name)
	else:
		name_label.parse_bbcode(player_name)
	MDTheme.apply_rich_text_label(name_label)
	row.add_child(name_label)
	row.add_child(_build_round_summary_number_label(int(row_data.get("round_points", 0)), 130))
	row.add_child(_build_round_summary_number_label(int(row_data.get("total_points", 0)), 110))
	return row

func _build_round_summary_number_label(value: int, width: int) -> Label:
	var label: Label = Label.new()
	label.custom_minimum_size = Vector2(width, 0)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.text = str(value)
	_style_claim_table_label(label, MorningDigestTheme.TEXT_PRIMARY)
	return label

func _escape_bbcode(text: String) -> String:
	return text.replace("[", "\\[").replace("]", "\\]")

func _update_action_buttons_state() -> void:
	_prune_selected_cards()
	var round_interactions_blocked: bool = _round_interactions_blocked()
	var can_put_down: bool = _can_local_put_down()
	var selected_count: int = _selected_cards.size()
	if _move_left != null and _move_right != null:
		var index: int = _selected_cards[0].get_index() if selected_count == 1 else -1
		_move_left.disabled = index <= 0
		_move_right.disabled = index < 0 or index >= hand_container.get_child_count() - 1

	if put_down_button != null:
		put_down_button.text = "Add to Draft" if put_down_draft.visible else "Draft Melds"
		put_down_button.disabled = put_down_draft.is_confirming() or not (can_put_down and selected_count > 0)
	if discard_selected_button != null:
		discard_selected_button.disabled = round_interactions_blocked or not (_can_local_discard_card() and selected_count == 1)
	if clear_selection_button != null:
		clear_selection_button.disabled = selected_count <= 0
	if debug_end_game_button != null:
		debug_end_game_button.disabled = round_interactions_blocked
	_update_meld_add_buttons()
	_update_pickup_prompt()

func _round_interactions_blocked() -> bool:
	return GameManager.game_over or GameManager.round_summary_pending

func _can_local_put_down() -> bool:
	if _round_interactions_blocked():
		return false
	if not _is_local_players_turn():
		return false
	if GameManager.claim_window_active:
		return false
	if not GameManager.turn_pickup_completed:
		return false
	if GameManager.turn_discard_completed:
		return false
	var local_peer_id: int = Network_Manager.get_local_player_seat_id()
	return not GameManager.has_player_put_down(local_peer_id)

func _can_local_add_to_meld_state() -> bool:
	if _round_interactions_blocked():
		return false
	if not _is_local_players_turn():
		return false
	if GameManager.claim_window_active:
		return false
	if not GameManager.turn_pickup_completed:
		return false
	if GameManager.turn_discard_completed:
		return false
	var local_peer_id: int = Network_Manager.get_local_player_seat_id()
	return GameManager.has_player_put_down(local_peer_id)

func _can_local_select_cards() -> bool:
	return _can_local_put_down() or _can_local_add_to_meld_state()

func _can_local_discard_card() -> bool:
	if _round_interactions_blocked() or put_down_draft.is_confirming():
		return false
	if not _is_local_players_turn():
		return false
	if GameManager.claim_window_active:
		return false
	if not GameManager.turn_pickup_completed:
		return false
	return not GameManager.turn_discard_completed

func _is_local_players_turn() -> bool:
	if _round_interactions_blocked():
		return false
	var local_peer_id: int = Network_Manager.get_local_player_seat_id()
	if local_peer_id <= 0:
		return false
	var current_turn_peer_id: int = GameManager.get_current_player_peer_id()
	return current_turn_peer_id != -1 and current_turn_peer_id == local_peer_id

func _can_respond_to_claim_offer() -> bool:
	if _round_interactions_blocked() or not GameManager.claim_window_active:
		return false
	if _submitted_claim_window_id == GameManager.claim_window_id or GameManager.get_claim_offer_seconds_remaining() <= 0.0:
		return false
	var local_peer_id: int = Network_Manager.get_local_player_seat_id()
	if local_peer_id <= 0 or GameManager.claim_offer_peer_id != local_peer_id:
		return false
	return GameManager.claim_eligible_peer_ids.has(local_peer_id)

func _update_pickup_prompt() -> void:
	var turn_pickup_available: bool = _can_start_turn_pickup()
	if not turn_pickup_available:
		_turn_pickup_minimized = false
	if turn_pickup_restore_button != null:
		turn_pickup_restore_button.visible = turn_pickup_available and _turn_pickup_minimized
	var offered_card: Card = GameManager.get_discard_top_card()
	var is_claim_offer: bool = offered_card != null and _can_respond_to_claim_offer()
	if not is_claim_offer and (not turn_pickup_available or _turn_pickup_minimized):
		pickup_prompt.hide()
		return
	var opening: bool = not pickup_prompt.visible or _pickup_prompt_is_claim_offer != is_claim_offer
	_pickup_prompt_is_claim_offer = is_claim_offer
	pickup_prompt_title.text = "Pick up the discard?" if is_claim_offer else "Your Turn"
	pickup_prompt_card.visible = offered_card != null
	if offered_card != null:
		pickup_prompt_card.set_card(offered_card)
	pickup_prompt_status.visible = is_claim_offer or offered_card == null
	if not is_claim_offer:
		pickup_prompt_status.text = "Discard Pile is empty." if offered_card == null else ""
	decline_discard_button.text = "Pass" if is_claim_offer else "Draw from Deck"
	take_discard_button.text = "Pick Up" if is_claim_offer else "Pick Up Discard"
	decline_discard_button.disabled = false
	take_discard_button.disabled = offered_card == null
	turn_pickup_minimize_button.visible = not is_claim_offer
	pickup_prompt.show()
	if _meld_viewer != null and _meld_viewer.visible:
		_close_meld_viewer()
	if opening and is_claim_offer:
		for popup in [claim_popup, put_down_error_popup, _round_rules_popup, _score_sheet_popup]:
			if popup != null and popup.visible:
				popup.hide()
		if settings_overlay != null and settings_overlay.visible:
			_close_settings_menu()
		decline_discard_button.grab_focus()
	_update_claim_offer_countdown()

func _update_claim_offer_countdown() -> void:
	if pickup_prompt.visible and _pickup_prompt_is_claim_offer:
		var remaining: int = ceili(GameManager.get_claim_offer_seconds_remaining())
		if remaining > 0:
			pickup_prompt_status.text = "%ds to decide" % remaining
		else:
			pickup_prompt.hide()

func _can_start_turn_pickup() -> bool:
	return not GameManager.claim_window_active and not GameManager.turn_pickup_completed and _is_local_players_turn()

func _set_turn_pickup_minimized(minimized: bool) -> void:
	_turn_pickup_minimized = minimized and _can_start_turn_pickup()
	_update_pickup_prompt()
	if _turn_pickup_minimized and turn_pickup_restore_button != null:
		turn_pickup_restore_button.grab_focus()
	elif pickup_prompt.visible and not _pickup_prompt_is_claim_offer:
		decline_discard_button.grab_focus()

func _on_pickup_prompt_pressed(take_discard: bool) -> void:
	if not pickup_prompt.visible:
		return
	if _pickup_prompt_is_claim_offer:
		_submit_claim_offer(take_discard)
	elif _can_start_turn_pickup():
		_submit_turn_pickup(take_discard)

func _submit_turn_pickup(take_discard: bool) -> void:
	if decline_discard_button.disabled or (take_discard and take_discard_button.disabled):
		return
	decline_discard_button.disabled = true
	take_discard_button.disabled = true
	if multiplayer.is_server() or OS.has_feature("server"):
		if Network_Manager.handler is ServerHandler:
			var local_peer_id: int = Network_Manager.get_local_player_seat_id()
			var server: ServerHandler = Network_Manager.handler
			if take_discard:
				server.register_take_from_pile(local_peer_id)
			else:
				server.register_draw_from_deck(local_peer_id)
	elif multiplayer.multiplayer_peer != null:
		var request: StringName = &"register_take_from_pile" if take_discard else &"register_draw_from_deck"
		Network_Manager.rpc_id(1, request)
	_update_pickup_prompt.call_deferred()

func _submit_claim_offer(pick_up: bool) -> void:
	if not _can_respond_to_claim_offer():
		return
	var claim_window_id: int = GameManager.claim_window_id
	var local_peer_id: int = Network_Manager.get_local_player_seat_id()
	_submitted_claim_window_id = claim_window_id
	pickup_prompt.hide()
	if not pick_up:
		_mark_claim_window_passed(local_peer_id)
	if multiplayer.is_server() or OS.has_feature("server"):
		if Network_Manager.handler is ServerHandler:
			var server: ServerHandler = Network_Manager.handler
			if pick_up:
				server.register_claim_pile(local_peer_id, claim_window_id)
			else:
				server.register_pass_pile(local_peer_id, claim_window_id)
	elif multiplayer.multiplayer_peer != null:
		var request: StringName = &"register_claim_pile" if pick_up else &"register_pass_pile"
		Network_Manager.rpc_id(1, request, claim_window_id)

func _request_discard_card(card_view: CardView) -> void:
	if card_view == null:
		return
	if not _can_local_discard_card():
		return
	var card_data: Card = card_view.get_card()
	if card_data == null:
		return
	var card_dict: Dictionary = card_data.to_dict()
	if multiplayer.is_server() or OS.has_feature("server"):
		if Network_Manager.handler is ServerHandler:
			var local_peer_id: int = Network_Manager.get_local_player_seat_id()
			(Network_Manager.handler as ServerHandler).register_discard_card(local_peer_id, card_dict)
	else:
		if multiplayer.multiplayer_peer != null:
			Network_Manager.rpc_id(1, "register_discard_card", card_dict)

func _on_discard_selected_pressed() -> void:
	if not _can_local_discard_card():
		_update_action_buttons_state()
		return
	var payload: Array = _selected_cards_payload()
	if payload.size() != 1:
		_update_action_buttons_state()
		return
	var card_variant: Variant = payload[0]
	if typeof(card_variant) != TYPE_DICTIONARY:
		_update_action_buttons_state()
		return
	var card_dict: Dictionary = card_variant
	if multiplayer.is_server() or OS.has_feature("server"):
		if Network_Manager.handler is ServerHandler:
			var local_peer_id: int = Network_Manager.get_local_player_seat_id()
			(Network_Manager.handler as ServerHandler).register_discard_card(local_peer_id, card_dict)
	else:
		if multiplayer.multiplayer_peer != null:
			Network_Manager.rpc_id(1, "register_discard_card", card_dict)
	_update_action_buttons_state()

func _on_put_down_pressed() -> void:
	_put_down_error_text = ""
	_put_down_error_until_msec = 0
	if not _can_local_put_down():
		_update_action_buttons_state()
		return
	_prune_selected_cards()
	var cards: Array[Card] = []
	for card_view in _selected_cards:
		cards.append(card_view.get_card())
	if cards.is_empty():
		return
	var local_peer_id: int = Network_Manager.get_local_player_seat_id()
	put_down_draft.add_selected(cards, GameManager.get_current_round_requirement_dict(), GameManager.get_hand_size_for_peer(local_peer_id))

func _confirm_put_down_draft(groups: Array) -> void:
	if not _can_local_put_down():
		put_down_draft.allow_retry()
		return
	_update_action_buttons_state()
	if multiplayer.is_server() or OS.has_feature("server"):
		if Network_Manager.handler is ServerHandler:
			var local_peer_id: int = Network_Manager.get_local_player_seat_id()
			(Network_Manager.handler as ServerHandler).confirm_put_down(local_peer_id, GameManager.round_number, groups)
	elif multiplayer.multiplayer_peer != null:
		Network_Manager.rpc_id(1, "confirm_put_down", GameManager.round_number, groups)

func _on_clear_selection_pressed() -> void:
	_clear_selected_cards()

func _on_score_sheet_pressed() -> void:
	_ensure_score_sheet_popup()
	_refresh_score_sheet_popup()
	if _score_sheet_popup != null:
		_score_sheet_popup.popup_centered(Vector2i(760, 460))

func _on_round_rules_pressed() -> void:
	_ensure_round_rules_popup()
	_refresh_round_rules_popup()
	if _round_rules_popup != null:
		_round_rules_popup.popup_centered(Vector2i(760, 420))

func _on_debug_end_game_pressed() -> void:
	if GameManager.game_over:
		return
	if debug_end_game_button != null:
		debug_end_game_button.disabled = true
	if multiplayer.is_server() or OS.has_feature("server"):
		if Network_Manager.handler is ServerHandler:
			var local_peer_id: int = Network_Manager.get_local_player_seat_id()
			(Network_Manager.handler as ServerHandler).register_debug_end_game(local_peer_id)
	else:
		if multiplayer.multiplayer_peer != null:
			Network_Manager.rpc_id(1, "register_debug_end_game")
	_update_action_buttons_state()

func _on_play_again_game_pressed() -> void:
	if not GameManager.game_over:
		return
	if play_again_game_button != null:
		play_again_game_button.disabled = true
	if multiplayer.is_server() or OS.has_feature("server"):
		if Network_Manager.handler is ServerHandler:
			var local_peer_id: int = Network_Manager.get_local_player_seat_id()
			(Network_Manager.handler as ServerHandler).register_play_again_vote(local_peer_id, true)
	else:
		if multiplayer.multiplayer_peer != null:
			Network_Manager.rpc_id(1, "register_play_again", true)
	_update_game_over_overlay()

func _on_next_round_pressed() -> void:
	if not GameManager.round_summary_pending:
		_update_round_summary_overlay()
		return
	if _local_has_next_round_vote():
		_update_round_summary_overlay()
		return
	if next_round_button != null:
		next_round_button.disabled = true
	if multiplayer.is_server() or OS.has_feature("server"):
		if Network_Manager.handler is ServerHandler:
			var local_peer_id: int = Network_Manager.get_local_player_seat_id()
			(Network_Manager.handler as ServerHandler).register_next_round(local_peer_id)
	else:
		if multiplayer.multiplayer_peer != null:
			Network_Manager.rpc_id(1, "register_next_round")
	_update_round_summary_overlay()

func _on_leave_game_pressed() -> void:
	_disconnect_and_return_to_menu()

func _refresh_score_sheet_if_open() -> void:
	if _score_sheet_popup == null:
		return
	if not _score_sheet_popup.visible:
		return
	_refresh_score_sheet_popup()

func _refresh_round_rules_popup_if_open() -> void:
	if _round_rules_popup == null:
		return
	if not _round_rules_popup.visible:
		return
	_refresh_round_rules_popup()

func _disconnect_and_return_to_menu() -> void:
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	if Network_Manager.handler != null:
		Network_Manager.handler.queue_free()
		Network_Manager.handler = null
	get_tree().change_scene_to_file(MAIN_MENU_SCENE_PATH)

func _update_debug_controls_visibility() -> void:
	if debug_end_game_button == null:
		return
	debug_end_game_button.visible = bool(ProjectSettings.get_setting(DEBUG_UI_SETTING_PATH, false))

func _ensure_score_sheet_popup() -> void:
	if _score_sheet_popup != null:
		return
	var popup: AcceptDialog = AcceptDialog.new()
	popup.title = "Score Sheet"
	popup.exclusive = false
	_style_popup(popup)
	var content: VBoxContainer = VBoxContainer.new()
	content.custom_minimum_size = Vector2(720, 360)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 10)
	popup.add_child(content)

	var title_label: Label = Label.new()
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_label.add_theme_color_override("font_color", MDTheme.TEXT_PRIMARY)
	content.add_child(title_label)

	var leader_bar: HBoxContainer = HBoxContainer.new()
	leader_bar.add_theme_constant_override("separation", 8)
	content.add_child(leader_bar)
	var leader_label: Label = Label.new()
	leader_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	leader_label.add_theme_color_override("font_color", MDTheme.TEXT_PRIMARY)
	leader_bar.add_child(leader_label)
	var leader_total_label: Label = Label.new()
	leader_total_label.custom_minimum_size = Vector2(130, 0)
	leader_total_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	leader_total_label.add_theme_color_override("font_color", MDTheme.TEXT_PRIMARY)
	leader_bar.add_child(leader_total_label)

	var table_header: HBoxContainer = HBoxContainer.new()
	table_header.add_theme_constant_override("separation", 8)
	content.add_child(table_header)
	var player_header: Label = Label.new()
	player_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	player_header.text = "Player Name"
	player_header.add_theme_color_override("font_color", MDTheme.TEXT_PRIMARY)
	table_header.add_child(player_header)
	var round_points_header: Label = Label.new()
	round_points_header.custom_minimum_size = Vector2(130, 0)
	round_points_header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	round_points_header.text = "Points this round"
	round_points_header.add_theme_color_override("font_color", MDTheme.TEXT_PRIMARY)
	table_header.add_child(round_points_header)
	var total_points_header: Label = Label.new()
	total_points_header.custom_minimum_size = Vector2(110, 0)
	total_points_header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	total_points_header.text = "Total Points"
	total_points_header.add_theme_color_override("font_color", MDTheme.TEXT_PRIMARY)
	table_header.add_child(total_points_header)

	var rows: VBoxContainer = VBoxContainer.new()
	rows.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rows.add_theme_constant_override("separation", 4)
	content.add_child(rows)
	add_child(popup)
	_apply_card_button_theme_to_tree(popup)
	_score_sheet_popup = popup
	_score_sheet_title_label = title_label
	_score_sheet_leader_bar = leader_bar
	_score_sheet_leader_label = leader_label
	_score_sheet_leader_total_label = leader_total_label
	_score_sheet_table_header = table_header
	_score_sheet_rows = rows

func _ensure_round_rules_popup() -> void:
	if _round_rules_popup != null:
		return
	var popup: AcceptDialog = AcceptDialog.new()
	popup.title = "Current Round Rules"
	popup.exclusive = false
	_style_popup(popup)
	var rules_text: RichTextLabel = RichTextLabel.new()
	rules_text.custom_minimum_size = Vector2(720, 320)
	rules_text.scroll_active = true
	rules_text.bbcode_enabled = false
	rules_text.fit_content = false
	rules_text.selection_enabled = true
	rules_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	MDTheme.apply_rich_text_label(rules_text)
	popup.add_child(rules_text)
	add_child(popup)
	_apply_card_button_theme_to_tree(popup)
	_round_rules_popup = popup
	_round_rules_popup_text = rules_text

func _refresh_round_rules_popup() -> void:
	if _round_rules_popup_text == null:
		return
	_round_rules_popup_text.clear()
	_round_rules_popup_text.add_text(_build_round_rules_text())
	_round_rules_popup_text.scroll_to_line(0)

func _refresh_score_sheet_popup() -> void:
	if _score_sheet_rows == null:
		return
	var summary: Dictionary = GameManager.get_latest_round_score_data()
	var has_completed_round: bool = not summary.is_empty()
	if _score_sheet_title_label != null:
		if has_completed_round:
			_score_sheet_title_label.text = "Score Sheet - Round %d" % int(summary.get("round", GameManager.round_number))
		else:
			_score_sheet_title_label.text = "Score Sheet"
	if _score_sheet_leader_bar != null:
		_score_sheet_leader_bar.visible = has_completed_round
	if _score_sheet_table_header != null:
		_score_sheet_table_header.visible = has_completed_round
	for child in _score_sheet_rows.get_children():
		child.queue_free()
	if not has_completed_round:
		var empty_label: Label = Label.new()
		empty_label.text = "No completed Rounds yet."
		empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty_label.add_theme_color_override("font_color", MDTheme.TEXT_PRIMARY)
		_score_sheet_rows.add_child(empty_label)
		return
	var rows: Array = _sorted_round_summary_rows(summary)
	_set_round_leader(rows, _score_sheet_leader_label, _score_sheet_leader_total_label)
	for raw_row in rows:
		if typeof(raw_row) != TYPE_DICTIONARY:
			continue
		_score_sheet_rows.add_child(_build_round_summary_row(raw_row as Dictionary, Network_Manager.get_local_player_seat_id()))

func _update_meld_board_layout() -> void:
	var bottom_edge: float = claim_status_label.position.y
	if staged_panel.visible:
		bottom_edge = minf(bottom_edge, staged_panel.position.y)
	var play_area: Control = meld_board.get_parent() as Control
	meld_board.offset_bottom = bottom_edge - play_area.size.y - 8.0

func _refresh_meld_board() -> void:
	var melds: Array[Dictionary] = []
	for raw_meld in GameManager.get_public_melds():
		if not raw_meld is Dictionary or int(raw_meld.get("meld_id", -1)) < 0:
			continue
		var meld_data: Dictionary = raw_meld
		meld_data["owner_name"] = _player_name_from_peer_id(int(meld_data.get("owner_peer_id", -1)))
		melds.append(meld_data)
	if melds == _displayed_melds:
		return
	_displayed_melds = melds
	_meld_add_buttons.clear()
	for row in meld_board_rows.get_children():
		meld_board_rows.remove_child(row)
		row.queue_free()
	meld_board_empty.visible = melds.is_empty()
	meld_board_scroll.visible = not melds.is_empty()
	for meld_data in melds:
		_add_meld_board_row(meld_data)
	if _meld_viewer != null and _meld_viewer.visible:
		_refresh_meld_viewer()
	_update_meld_add_buttons()

func _add_meld_board_row(meld_data: Dictionary, in_viewer: bool = false) -> void:
	var panel: PanelContainer = PanelContainer.new()
	MDTheme.apply_panel_container(panel)
	var content: VBoxContainer = VBoxContainer.new()
	content.add_theme_constant_override("separation", 4)
	panel.add_child(content)
	var header: HBoxContainer = HBoxContainer.new()
	content.add_child(header)

	var owner: Label = Label.new()
	owner.text = "%s · %s" % [meld_data["owner_name"], _meld_type_text(meld_data)]
	if in_viewer:
		owner.add_theme_font_size_override("font_size", 28)
	owner.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	owner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(owner)

	var add_button: Button = Button.new()
	add_button.name = "AddSelectedButton"
	add_button.set_meta("meld_id", int(meld_data["meld_id"]))
	add_button.text = "Add Selected"
	add_button.pressed.connect(_on_add_selected_to_meld_pressed.bind(int(meld_data["meld_id"])))
	_style_card_button(add_button)
	header.add_child(add_button)
	if in_viewer:
		_viewer_add_buttons.append(add_button)
		add_button.pressed.connect(_close_meld_viewer)
	else:
		_meld_add_buttons.append(add_button)

	var cards: HFlowContainer = HFlowContainer.new()
	cards.add_theme_constant_override("h_separation", 4)
	cards.add_theme_constant_override("v_separation", 4)
	content.add_child(cards)
	var raw_cards: Variant = meld_data.get("cards_data", [])
	if raw_cards is Array:
		for raw_card in raw_cards:
			if not raw_card is Dictionary:
				continue
			var card_view: CardView = CARD_VIEW_SCENE.instantiate() as CardView
			card_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
			card_view.set_card(Card.from_dict(raw_card))
			card_view.apply_scale_ratio(1.0 if in_viewer else MELD_CARD_SCALE)
			cards.add_child(card_view)
	if in_viewer:
		_meld_viewer_rows.add_child(panel)
	else:
		meld_board_rows.add_child(panel)

func _meld_type_text(meld_data: Dictionary) -> String:
	var group_type: String = str(meld_data.get("group_type", ""))
	match group_type:
		PutDownValidator.GROUP_SET_3:
			return "Set"
		PutDownValidator.GROUP_RUN_4:
			return "Run (4+)"
		PutDownValidator.GROUP_RUN_7:
			return "Run (7+)"
		_:
			return "Meld"

func _update_meld_add_buttons() -> void:
	var can_add: bool = _can_local_add_to_meld_state()
	for button in _meld_add_buttons + _viewer_add_buttons:
		button.visible = can_add
		button.disabled = not can_add or _selected_cards.size() != 1
	_update_meld_viewer_focus()

func _on_add_selected_to_meld_pressed(meld_id: int) -> void:
	if not _can_local_add_to_meld_state():
		return
	var payload: Array = _selected_cards_payload()
	if payload.size() != 1:
		_on_put_down_error("Select exactly one card to add to a meld.")
		return
	var card_variant: Variant = payload[0]
	if typeof(card_variant) != TYPE_DICTIONARY:
		_on_put_down_error("Selected card payload is invalid.")
		return
	var card_dict: Dictionary = card_variant
	if multiplayer.is_server() or OS.has_feature("server"):
		if Network_Manager.handler is ServerHandler:
			var local_peer_id: int = Network_Manager.get_local_player_seat_id()
			(Network_Manager.handler as ServerHandler).register_add_to_meld(local_peer_id, meld_id, card_dict)
	else:
		if multiplayer.multiplayer_peer != null:
			Network_Manager.rpc_id(1, "register_add_to_meld", meld_id, card_dict)

func _process(_delta: float) -> void:
	_update_claim_offer_countdown()
	_update_claim_status_label()
	_update_claim_window_table()
	_update_turn_pickup_restore_indicator()

func _update_claim_status_label() -> void:
	if claim_status_label == null:
		return
	if GameManager.game_over:
		claim_status_label.text = _game_over_status_text()
		return
	if GameManager.claim_window_active:
		claim_status_label.text = ""
		return
	if not GameManager.claim_window_active:
		var now_msec: int = int(Time.get_ticks_msec())
		if now_msec <= _put_down_error_until_msec and not _put_down_error_text.is_empty():
			claim_status_label.text = _put_down_error_text
			return
		if _can_local_put_down():
			var requirement: Dictionary = GameManager.get_current_round_requirement_dict()
			var progress: Dictionary = GameManager.get_put_down_progress_for_peer(Network_Manager.get_local_player_seat_id())
			var required_slots: int = int(requirement.get("sets_of_3", 0)) + int(requirement.get("runs_of_4", 0)) + int(requirement.get("runs_of_7", 0))
			var filled_slots: int = int(progress.get("sets_done", 0)) + int(progress.get("runs4_done", 0)) + int(progress.get("runs7_done", 0))
			var selected_count: int = _selected_cards_payload().size()
			if selected_count > 0:
				claim_status_label.text = "Selected %d cards. Draft them into Melds." % selected_count
			else:
				claim_status_label.text = ("Fill slots %d/%d. Tap cards, then choose Draft Melds. (2s are wild)" if TouchLayout.is_enabled() else "Fill slots %d/%d. Shift+click cards to select them, then choose Draft Melds. (2s are wild)") % [
					filled_slots,
					required_slots
				]
		elif _can_local_discard_card():
			if GameManager.has_player_put_down(Network_Manager.get_local_player_seat_id()):
				claim_status_label.text = "Select 1 card, then press Discard Sel. You can also add to melds."
			else:
				claim_status_label.text = "Select 1 card, then press Discard Sel."
		elif _is_local_players_turn() and not GameManager.turn_pickup_completed:
			claim_status_label.text = "Pick up a card to begin your turn."
		else:
			claim_status_label.text = ""
		return

func _update_claim_window_table() -> void:
	if claim_window_panel == null or claim_window_rows == null:
		return
	if GameManager.round_summary_pending or GameManager.game_over:
		claim_window_panel.visible = false
		_claim_window_table_signature = ""
		return
	var rows: Array = _claim_window_rows_for_display()
	var should_show: bool = GameManager.claim_window_active or not rows.is_empty()
	claim_window_panel.visible = should_show
	if not should_show:
		_claim_window_table_signature = ""
		return
	_update_claim_window_panel_layout()
	if claim_window_timer_label != null:
		if GameManager.claim_window_active:
			var remaining: int = maxi(0, ceili(GameManager.claim_deadline_unix - Time.get_unix_time_from_system()))
			claim_window_timer_label.text = "%ds" % remaining
		else:
			claim_window_timer_label.text = "Resolved"
	var next_signature: String = _claim_status_rows_signature(rows)
	if next_signature == _claim_window_table_signature:
		return
	_claim_window_table_signature = next_signature
	for child in claim_window_rows.get_children():
		child.queue_free()
	for raw_row in rows:
		if typeof(raw_row) != TYPE_DICTIONARY:
			continue
		var row: Dictionary = raw_row
		claim_window_rows.add_child(_build_claim_status_row(str(row.get("name", "Unknown")), str(row.get("status", GameManager.CLAIM_STATUS_PASSED))))

func _claim_window_rows_for_display() -> Array:
	if not GameManager.claim_status_rows.is_empty():
		_last_claim_window_rows = GameManager.claim_status_rows.duplicate(true)
		return GameManager.claim_status_rows
	if not GameManager.claim_window_active:
		return _last_claim_window_rows
	var rows: Array = []
	var peer_ids: Array = []
	for raw_peer_id in GameManager.players.keys():
		peer_ids.append(int(raw_peer_id))
	peer_ids.sort()
	for raw_peer_id in peer_ids:
		var peer_id: int = int(raw_peer_id)
		var status: String = GameManager.CLAIM_STATUS_PASSED
		if GameManager.claim_eligible_peer_ids.has(peer_id):
			status = GameManager.CLAIM_STATUS_PENDING
			if GameManager.claim_passed_peer_ids.has(peer_id):
				status = GameManager.CLAIM_STATUS_PASSED
			elif GameManager.claim_offer_peer_id == peer_id:
				status = GameManager.CLAIM_STATUS_OFFERED
		rows.append({
			"peer_id": peer_id,
			"name": _player_name_from_peer_id(peer_id),
			"status": status
		})
	if not rows.is_empty():
		_last_claim_window_rows = rows.duplicate(true)
	return rows

func _update_claim_window_panel_layout() -> void:
	if claim_window_panel == null:
		return
	claim_window_panel.offset_bottom = CLAIM_WINDOW_PANEL_MINIMIZED_BOTTOM if _claim_window_minimized else CLAIM_WINDOW_PANEL_EXPANDED_BOTTOM
	if claim_window_table_header != null:
		claim_window_table_header.visible = not _claim_window_minimized
	if claim_window_rows != null:
		claim_window_rows.visible = not _claim_window_minimized
	if claim_window_toggle_button != null:
		claim_window_toggle_button.text = "Maximize" if _claim_window_minimized else "Minimize"

func _on_claim_window_toggle_pressed() -> void:
	_claim_window_minimized = not _claim_window_minimized
	_update_claim_window_panel_layout()

func _claim_status_rows_signature(rows: Array) -> String:
	var parts: Array[String] = []
	for raw_row in rows:
		if typeof(raw_row) != TYPE_DICTIONARY:
			continue
		var row: Dictionary = raw_row
		parts.append("%s:%s:%s" % [
			str(row.get("peer_id", "")),
			str(row.get("name", "")),
			str(row.get("status", ""))
		])
	return "|".join(parts)

func _build_claim_status_row(player_name: String, status: String) -> HBoxContainer:
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var name_label: Label = Label.new()
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.clip_text = true
	name_label.text = player_name
	_style_claim_table_label(name_label, MorningDigestTheme.TEXT_PRIMARY)
	row.add_child(name_label)
	var status_label: Label = Label.new()
	status_label.custom_minimum_size = Vector2(112, 0)
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	status_label.clip_text = true
	status_label.text = status
	_style_claim_table_label(status_label, _claim_status_color(status))
	row.add_child(status_label)
	return row

func _style_claim_table_label(label: Label, color: Color) -> void:
	label.add_theme_color_override("font_color", color)
	label.add_theme_font_size_override("font_size", 17 if TouchLayout.is_enabled() else 13)

func _claim_status_color(status: String) -> Color:
	if status == GameManager.CLAIM_STATUS_CLAIMED:
		return MorningDigestTheme.ACCENT_GREEN
	if status == GameManager.CLAIM_STATUS_AUTO_PASSED:
		return Color(0.580, 0.450, 0.140, 1.0)
	if status == GameManager.CLAIM_STATUS_OFFERED:
		return MorningDigestTheme.ACCENT_GREEN
	if status == GameManager.CLAIM_STATUS_PENDING:
		return MorningDigestTheme.ACCENT_BLUE
	return Color(0.430, 0.430, 0.440, 1.0)

func _update_turn_pickup_restore_indicator() -> void:
	if turn_pickup_restore_button == null:
		return
	if not turn_pickup_restore_button.visible:
		turn_pickup_restore_button.modulate = Color.WHITE
		MDTheme.apply_button(turn_pickup_restore_button)
		return
	var pulse: float = 0.5 + 0.5 * sin(float(Time.get_ticks_msec()) / 180.0)
	turn_pickup_restore_button.modulate = Color(0.82 + (0.18 * pulse), 0.91 + (0.09 * pulse), 1.0, 1.0)
	_ensure_turn_pickup_restore_style()
	_button_style_restore.border_color = Color(0.290, 0.620, 1.0, 0.60 + (0.35 * pulse))
	_button_style_restore.shadow_color = Color(0.290, 0.620, 1.0, 0.14 + (0.22 * pulse))
	_button_style_restore.shadow_size = 6 + int(5.0 * pulse)
	turn_pickup_restore_button.add_theme_stylebox_override("normal", _button_style_restore)
	turn_pickup_restore_button.add_theme_stylebox_override("hover", _button_style_restore)
	turn_pickup_restore_button.add_theme_stylebox_override("focus", _button_style_restore)

func _ensure_turn_pickup_restore_style() -> void:
	if _button_style_restore != null:
		return
	_button_style_restore = MDTheme.make_button_style(
		MDTheme.ACCENT_BLUE_BG,
		MDTheme.ACCENT_BLUE_BORDER
	)
	_button_style_restore.border_width_left = 2
	_button_style_restore.border_width_top = 2
	_button_style_restore.border_width_right = 2
	_button_style_restore.border_width_bottom = 2

func _apply_card_button_theme_to_tree(root: Node) -> void:
	if root == null:
		return
	if root == debug_end_game_button:
		return
	if root is Button:
		_style_card_button(root as Button)
	for child in root.get_children():
		_apply_card_button_theme_to_tree(child)

func _style_popup(popup: AcceptDialog) -> void:
	if popup == null:
		return
	popup.theme = MORNING_DIGEST_THEME
	popup.add_theme_stylebox_override("panel", MDTheme.make_panel_style())

func _style_card_button(button: Button) -> void:
	if button == null:
		return
	MDTheme.apply_button(button)
	TouchLayout.style_button(button)

func _on_pile_claimed_notification(claimant_peer_id: int, card_data: Dictionary, extra_card_drawn: bool) -> void:
	_mark_claim_window_claimed(claimant_peer_id)
	_ensure_claim_popup()
	if claim_popup == null:
		return
	var claimant_name: String = _player_name_from_peer_id(claimant_peer_id)
	var card_text: String = _card_dict_to_text(card_data)
	var extra_text: String = ""
	if extra_card_drawn:
		extra_text = " They also drew an extra card from the deck."
	claim_popup.dialog_text = "%s claimed %s from the pile.%s" % [claimant_name, card_text, extra_text]
	claim_popup.popup_centered(Vector2i(520, 180))

func _mark_claim_window_claimed(claimant_peer_id: int) -> void:
	var rows: Array = _claim_window_rows_for_display().duplicate(true)
	if rows.is_empty():
		return
	var updated_rows: Array = []
	for raw_row in rows:
		if typeof(raw_row) != TYPE_DICTIONARY:
			continue
		var row: Dictionary = (raw_row as Dictionary).duplicate(true)
		var peer_id: int = int(row.get("peer_id", -1))
		if peer_id == claimant_peer_id:
			row["status"] = GameManager.CLAIM_STATUS_CLAIMED
		elif str(row.get("status", "")) == GameManager.CLAIM_STATUS_PENDING or str(row.get("status", "")) == GameManager.CLAIM_STATUS_OFFERED:
			row["status"] = GameManager.CLAIM_STATUS_PASSED
		updated_rows.append(row)
	GameManager.claim_status_rows = updated_rows.duplicate(true)
	_last_claim_window_rows = updated_rows.duplicate(true)
	_claim_window_table_signature = ""
	_update_claim_window_table()

func _mark_claim_window_passed(passed_peer_id: int) -> void:
	var rows: Array = _claim_window_rows_for_display().duplicate(true)
	if rows.is_empty():
		return
	var updated_rows: Array = []
	for raw_row in rows:
		if typeof(raw_row) != TYPE_DICTIONARY:
			continue
		var row: Dictionary = (raw_row as Dictionary).duplicate(true)
		if int(row.get("peer_id", -1)) == passed_peer_id:
			row["status"] = GameManager.CLAIM_STATUS_PASSED
		updated_rows.append(row)
	GameManager.claim_status_rows = updated_rows.duplicate(true)
	_last_claim_window_rows = updated_rows.duplicate(true)
	_claim_window_table_signature = ""
	_update_claim_window_table()

func _on_put_down_error(message: String) -> void:
	_close_meld_viewer()
	put_down_draft.allow_retry()
	_update_action_buttons_state()
	var clean_message: String = message.strip_edges()
	if clean_message.is_empty():
		return
	_put_down_error_text = clean_message
	_put_down_error_until_msec = int(Time.get_ticks_msec()) + PUT_DOWN_ERROR_DISPLAY_MS
	_ensure_put_down_error_popup()
	if put_down_error_popup != null:
		put_down_error_popup.dialog_text = clean_message
		put_down_error_popup.popup_centered(Vector2i(560, 180))
	_update_claim_status_label()

func _ensure_claim_popup() -> void:
	if claim_popup != null:
		return
	var popup: AcceptDialog = AcceptDialog.new()
	popup.title = "Pile Claimed"
	popup.exclusive = true
	_style_popup(popup)
	add_child(popup)
	_apply_card_button_theme_to_tree(popup)
	claim_popup = popup

func _ensure_put_down_error_popup() -> void:
	if put_down_error_popup != null:
		return
	var popup: AcceptDialog = AcceptDialog.new()
	popup.title = "Invalid Put Down"
	popup.exclusive = true
	_style_popup(popup)
	add_child(popup)
	_apply_card_button_theme_to_tree(popup)
	put_down_error_popup = popup

func _player_name_from_peer_id(peer_id: int) -> String:
	if GameManager.players.has(peer_id):
		var player_data: Variant = GameManager.players[peer_id]
		if player_data is Player:
			return (player_data as Player).get_display_name()
		if typeof(player_data) == TYPE_DICTIONARY and player_data.has("name"):
			var player_dict: Dictionary = player_data
			var player_name: String = str(player_dict["name"])
			return Player.get_display_name_for_state(player_name, bool(player_dict.get("ai_controlled", false)))
	return "Player %s" % str(peer_id)

func _player_score_from_peer_id(peer_id: int) -> int:
	if not GameManager.players.has(peer_id):
		return 0
	var player_data: Variant = GameManager.players[peer_id]
	if player_data is Player:
		return int((player_data as Player).score)
	if typeof(player_data) == TYPE_DICTIONARY:
		var player_dict: Dictionary = player_data
		return int(player_dict.get("score", 0))
	return 0

func _card_dict_to_text(card_data: Dictionary) -> String:
	if card_data.is_empty():
		return "an unknown card"
	var card: Card = Card.from_dict(card_data)
	return _card_to_short_text(card)

func _card_to_short_text(card: Card) -> String:
	if card == null:
		return "unknown card"
	var rank: String = _rank_text(card.number)
	var suit: String = _suit_text(card.suit)
	return "%s%s" % [rank, suit]

func _rank_text(number: int) -> String:
	match number:
		1:
			return "A"
		11:
			return "J"
		12:
			return "Q"
		13:
			return "K"
		_:
			return str(number)

func _suit_text(suit: int) -> String:
	match suit:
		Card.Suit.HEARTS:
			return "H"
		Card.Suit.DIAMONDS:
			return "D"
		Card.Suit.CLUBS:
			return "C"
		Card.Suit.SPADES:
			return "S"
		_:
			return "?"

func _debug_turn_state(context: String) -> void:
	if not TURN_DEBUG:
		return
	var local_peer_id: int = Network_Manager.get_local_player_seat_id()
	var current_turn_peer_id: int = GameManager.get_current_player_peer_id()
	var current_idx: int = int(GameManager.current_player_index)
	var order_size: int = int(GameManager.player_order.size())
	var turn_pickup_completed: bool = GameManager.turn_pickup_completed
	var turn_discard_completed: bool = GameManager.turn_discard_completed
	var has_put_down: bool = GameManager.has_player_put_down(local_peer_id)
	print("[TURN_DEBUG][UI][%s] local_peer=%s current_turn_peer=%s current_idx=%d order_size=%d pickup_done=%s discard_done=%s put_down=%s server=%s" % [
		context,
		str(local_peer_id),
		str(current_turn_peer_id),
		current_idx,
		order_size,
		str(turn_pickup_completed),
		str(turn_discard_completed),
		str(has_put_down),
		str(multiplayer.is_server() or OS.has_feature("server"))
	])


func _ensure_meld_viewer() -> void:
	_view_melds_button = $RoundDataContainer/MC/VBCRoundData/ViewMeldsButton
	var status_controls: VBoxContainer = _view_melds_button.get_parent() as VBoxContainer
	status_controls.move_child(_view_melds_button, 1)
	_style_card_button(_view_melds_button)
	_view_melds_button.pressed.connect(_open_meld_viewer)

	_meld_viewer = ColorRect.new()
	_meld_viewer.name = "MeldViewer"
	_meld_viewer.color = MDTheme.BG_PAGE
	_meld_viewer.z_index = 200
	add_child(_meld_viewer)
	_meld_viewer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_meld_viewer.hide()

	var content: VBoxContainer = VBoxContainer.new()
	content.name = "Content"
	_meld_viewer.add_child(content)
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	content.offset_left = 24
	content.offset_top = 16
	content.offset_right = -24
	content.offset_bottom = -16
	content.add_theme_constant_override("separation", 12)

	var header: HBoxContainer = HBoxContainer.new()
	header.name = "Header"
	content.add_child(header)
	var title: Label = Label.new()
	title.text = "Meld Viewer"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 32)
	header.add_child(title)
	_meld_viewer_back = Button.new()
	_meld_viewer_back.name = "BackButton"
	_meld_viewer_back.text = "Back to Game"
	_style_card_button(_meld_viewer_back)
	_meld_viewer_back.pressed.connect(_close_meld_viewer)
	header.add_child(_meld_viewer_back)

	_meld_viewer_empty = Label.new()
	_meld_viewer_empty.text = "No melds are down yet."
	_meld_viewer_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_meld_viewer_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_meld_viewer_empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_child(_meld_viewer_empty)

	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	content.add_child(scroll)
	_meld_viewer_rows = VBoxContainer.new()
	_meld_viewer_rows.name = "Rows"
	_meld_viewer_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_meld_viewer_rows.add_theme_constant_override("separation", 12)
	scroll.add_child(_meld_viewer_rows)


func _open_meld_viewer() -> void:
	if _round_interactions_blocked() or pickup_prompt.visible:
		return
	_refresh_meld_viewer()
	_meld_viewer.show()
	_meld_viewer_back.grab_focus()


func _update_meld_viewer_focus() -> void:
	if _meld_viewer_back == null:
		return
	var controls: Array[Button] = [_meld_viewer_back]
	for button in _viewer_add_buttons:
		if button.visible and not button.disabled:
			controls.append(button)
	for index in controls.size():
		var button: Button = controls[index]
		var next: Button = controls[(index + 1) % controls.size()]
		var previous: Button = controls[posmod(index - 1, controls.size())]
		button.focus_next = button.get_path_to(next)
		button.focus_previous = button.get_path_to(previous)
		button.focus_neighbor_left = button.get_path_to(previous)
		button.focus_neighbor_right = button.get_path_to(next)
		button.focus_neighbor_top = button.get_path_to(previous)
		button.focus_neighbor_bottom = button.get_path_to(next)


func _close_meld_viewer() -> void:
	if _meld_viewer == null or not _meld_viewer.visible:
		return
	_meld_viewer.hide()
	if _view_melds_button.is_visible_in_tree():
		_view_melds_button.grab_focus()


func _refresh_meld_viewer() -> void:
	_meld_viewer_revision += 1
	var scroll: ScrollContainer = _meld_viewer_rows.get_parent() as ScrollContainer
	var scroll_position: int = scroll.scroll_vertical
	var focused_meld_id: int = -1
	if _meld_viewer.visible:
		var focused: Control = get_viewport().gui_get_focus_owner()
		if focused != null and _viewer_add_buttons.has(focused):
			focused_meld_id = int(focused.get_meta("meld_id", -1))
	_viewer_add_buttons.clear()
	for row in _meld_viewer_rows.get_children():
		_meld_viewer_rows.remove_child(row)
		row.queue_free()
	_meld_viewer_empty.visible = _displayed_melds.is_empty()
	(_meld_viewer_rows.get_parent() as ScrollContainer).visible = not _displayed_melds.is_empty()
	for meld_data in _displayed_melds:
		_add_meld_board_row(meld_data, true)
	_update_meld_add_buttons()
	if _meld_viewer.visible:
		_restore_meld_viewer_scroll(scroll_position, focused_meld_id, _meld_viewer_revision)


func _restore_meld_viewer_scroll(position: int, focused_meld_id: int, revision: int) -> void:
	await get_tree().process_frame
	if not _meld_viewer.visible or revision != _meld_viewer_revision:
		return
	if focused_meld_id >= 0:
		var focus_target: Button = _meld_viewer_back
		for button in _viewer_add_buttons:
			if int(button.get_meta("meld_id", -1)) == focused_meld_id and button.visible and not button.disabled:
				focus_target = button
				break
		focus_target.grab_focus()
	(_meld_viewer_rows.get_parent() as ScrollContainer).scroll_vertical = position
