extends PanelContainer
class_name PutDownDraftPanel

signal membership_changed
signal confirmed(groups: Array)

const MDTheme: GDScript = preload("res://scripts/ui/morning_digest_theme.gd")
const RANKS: Array[String] = ["", "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K"]
const SUITS: Array[String] = ["♥", "♦", "♣", "♠"]

@onready var rows: VBoxContainer = $Margin/Content/Scroll/Rows
@onready var status: Label = $Margin/Content/Status
@onready var arrange_button: Button = $Margin/Content/Actions/AutoArrange
@onready var return_button: Button = $Margin/Content/Actions/ReturnCard
@onready var cancel_button: Button = $Margin/Content/Actions/Cancel
@onready var confirm_button: Button = $Margin/Content/Actions/Confirm

var draft: PutDownDraft = PutDownDraft.new()
var _requirement: Dictionary = {}
var _hand_size: int = 0
var _selected: Card
var _pending: bool = false

func _ready() -> void:
	arrange_button.pressed.connect(_auto_arrange)
	return_button.pressed.connect(_return_selected)
	cancel_button.pressed.connect(func() -> void:
		clear()
		membership_changed.emit()
	)
	confirm_button.pressed.connect(_confirm)
	MDTheme.apply_panel_container(self)

func add_selected(cards: Array[Card], requirement: Dictionary, hand_size: int) -> void:
	if _pending:
		return
	_requirement = requirement
	_hand_size = hand_size
	if visible:
		draft.unassigned.append_array(cards)
	else:
		draft.arrange(cards, requirement)
		show()
	_refresh()
	membership_changed.emit()

func get_cards() -> Array[Card]:
	var cards: Array[Card] = []
	for group in draft.groups:
		cards.append_array(group)
	cards.append_array(draft.unassigned)
	return cards

func is_confirming() -> bool:
	return _pending

func clear() -> void:
	draft = PutDownDraft.new()
	_selected = null
	_pending = false
	hide()

func allow_retry() -> void:
	if visible:
		_pending = false
		_refresh()

func _auto_arrange() -> void:
	draft.arrange(get_cards(), _requirement)
	_selected = null
	_refresh()

func _refresh() -> void:
	for row in rows.get_children():
		rows.remove_child(row)
		row.queue_free()
	for index in draft.groups.size():
		var slot: String = draft.slots[index]
		var cards: Array = draft.groups[index]
		var size: int = PutDownDraft.minimum_size(slot)
		var run_start: int = 0 if size == 3 else PutDownDraft.run_start(cards)
		var label: String = "Set (3+)" if size == 3 else "Run (%d+)" % size
		_add_row(label, cards, run_start)
	if not draft.unassigned.is_empty() or _selected != null:
		_add_row("Unassigned", draft.unassigned)
	var validation: Dictionary = PutDownDraft.validate_layout(draft.groups, _requirement, _hand_size)
	confirm_button.disabled = _pending or not draft.unassigned.is_empty() or not validation["ok"]
	arrange_button.disabled = _pending
	return_button.disabled = _pending or _selected == null
	cancel_button.disabled = _pending
	if _pending:
		status.text = "Confirming Put Down…"
	elif not draft.unassigned.is_empty():
		status.text = "Place the unassigned cards in a Meld or return them to your Hand."
	elif not validation["ok"]:
		status.text = validation["reason"]
	else:
		status.text = "Ready to confirm. You can still rearrange the draft."

func _add_row(title: String, cards: Array, run_start: int = 0) -> void:
	var row: HBoxContainer = HBoxContainer.new()
	var label: Label = Label.new()
	label.text = title
	label.custom_minimum_size.x = 100
	row.add_child(label)
	var items: HFlowContainer = HFlowContainer.new()
	items.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(items)
	for index in cards.size():
		var card: Card = cards[index]
		var button: Button = Button.new()
		button.text = RANKS[card.number] + SUITS[card.suit]
		var run_rank: int = run_start + index
		if card.number == 2 and run_start > 0 and run_rank <= 13:
			button.text += " → " + RANKS[run_rank]
		button.toggle_mode = true
		button.set_pressed_no_signal(card == _selected)
		button.disabled = _pending
		button.pressed.connect(_on_card_pressed.bind(cards, card))
		MDTheme.apply_button(button)
		TouchLayout.style_button(button)
		items.add_child(button)
	var append_button: Button = Button.new()
	append_button.text = "Move here"
	append_button.disabled = _pending or _selected == null
	append_button.pressed.connect(_move_selected.bind(cards, null))
	MDTheme.apply_button(append_button)
	TouchLayout.style_button(append_button)
	items.add_child(append_button)
	rows.add_child(row)

func _on_card_pressed(destination: Array, card: Card) -> void:
	if _selected == null:
		_selected = card
	elif _selected == card:
		_selected = null
	else:
		_move_selected(destination, card)
		return
	_refresh()

func _move_selected(destination: Array, before: Card) -> void:
	var card: Card = _selected
	if card == null:
		return
	_remove_selected()
	if before == null:
		destination.append(card)
	else:
		destination.insert(destination.find(before), card)
	_refresh()

func _remove_selected() -> void:
	for group in draft.groups:
		group.erase(_selected)
	draft.unassigned.erase(_selected)
	_selected = null

func _return_selected() -> void:
	_remove_selected()
	if get_cards().is_empty():
		clear()
	else:
		_refresh()
	membership_changed.emit()

func _confirm() -> void:
	if confirm_button.disabled:
		return
	var groups: Array[Array] = []
	for group in draft.groups:
		var cards: Array[Dictionary] = []
		for card in group:
			cards.append(card.to_dict())
		groups.append(cards)
	_pending = true
	_refresh()
	confirmed.emit(groups)
