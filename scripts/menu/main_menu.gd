extends Control

# --- UI Node References ---
@onready var join_btn: Button = $MarginContainer/VBoxContainer/JoinBtn
@onready var ip_line_edit: LineEdit = $MarginContainer/VBoxContainer/IPLine
@onready var room_code_edit: LineEdit = $MarginContainer/VBoxContainer/RoomCode
@onready var create_btn: Button = $MarginContainer/VBoxContainer/CreateBtn
@onready var status_label: Label = $StatusLabel
@onready var username_line_edit: LineEdit = $MarginContainer/VBoxContainer/UserName

# --- Lobby Scene to Load After Successful Connection ---
@export var lobby_scene: PackedScene = preload("res://scenes/lobby/lobby_ui.tscn")

var room_request: HTTPRequest
var busy: bool = false
var checking_room_code: String = ""

const MORNING_DIGEST_THEME: Theme = preload("res://Themes/GameUI.tres")
const MDTheme: GDScript = preload("res://scripts/ui/morning_digest_theme.gd")

func _ready() -> void:
	theme = MORNING_DIGEST_THEME
	_apply_card_button_theme_to_tree(self)
	_apply_line_edit_theme_to_tree(self)
	if not Network_Manager.last_server_address.is_empty():
		ip_line_edit.text = Network_Manager.last_server_address.split("?")[0]
		room_code_edit.text = Network_Manager.current_room_code
	if not WebBuildConfig.hosted_server_url.is_empty():
		ip_line_edit.text = WebBuildConfig.hosted_server_url
		ip_line_edit.editable = false
		ip_line_edit.placeholder_text = "Hosted game server"
	if not Network_Manager.local_player_name.is_empty():
		username_line_edit.text = Network_Manager.local_player_name
	# Connect UI buttons to their handlers
	join_btn.pressed.connect(join_server)
	create_btn.pressed.connect(_create_game)
	room_request = HTTPRequest.new()
	add_child(room_request)
	room_request.request_completed.connect(_on_room_created)

	# Connect to signals emitted by networking logic
	SignalManager.failed_connection.connect(connection_failed)
	SignalManager.server_connected.connect(connection_success)
	Game_State_Manager.lobby_admission_result.connect(_on_lobby_admission_result)

	# Initialize status label to be hidden and empty
	status_label.text = ""
	status_label.visible = not Network_Manager.reconnect_token.is_empty()
	if status_label.visible:
		status_label.text = "Connection lost. Join your room again to reconnect."
	if TouchLayout.is_enabled():
		status_label.anchor_top = 0.0
		status_label.anchor_bottom = 0.0
		status_label.offset_top = 430.0
		status_label.offset_bottom = 500.0
	status_label.add_theme_color_override("font_color", MDTheme.TEXT_PRIMARY)
	status_label.add_theme_font_size_override("font_size", 18)

func _process(_delta: float) -> void:
	# Disable the Join button if the username field is empty or only spaces
	var room_mode: bool = _uses_rooms()
	room_code_edit.visible = room_mode
	create_btn.visible = room_mode
	var missing_name: bool = username_line_edit.text.strip_edges().is_empty()
	join_btn.disabled = busy or missing_name or (room_mode and room_code_edit.text.strip_edges().is_empty())
	create_btn.disabled = busy or missing_name

# --- Called when the Join button is pressed ---
func join_server():
	var ip: String = ip_line_edit.text.strip_edges()
	var username: String = username_line_edit.text.strip_edges()

	# Validate input before trying to connect
	if ip and username:
		status_label.text = "Connecting..."
		status_label.visible = true
		Network_Manager.local_player_name = username
		if _uses_rooms():
			var code: String = room_code_edit.text.strip_edges().to_upper()
			if code.length() != 16 or not code.is_valid_hex_number(false):
				status_label.text = "Enter the 16-character room code."
				return
			_check_room(code)
		else:
			Network_Manager.current_room_code = ""
			Network_Manager.reconnect_token = ""
			Network_Manager.join_server(ip)
	else:
		status_label.text = "Please enter both username and server address."
		status_label.visible = true

func _uses_rooms() -> bool:
	var address: String = ip_line_edit.text.strip_edges()
	return address.begins_with("ws://") or address.begins_with("wss://")

func _room_base() -> String:
	return ip_line_edit.text.strip_edges().split("?")[0]

func _room_http_base() -> String:
	return _room_base().trim_suffix("/game").replace("wss://", "https://").replace("ws://", "http://")

func _check_room(code: String) -> void:
	if not _room_base().ends_with("/game"):
		status_label.text = "The server URL must end in /game."
		status_label.visible = true
		return
	checking_room_code = code
	busy = true
	status_label.text = "Checking room..."
	status_label.visible = true
	if room_request.request(_room_http_base() + "/rooms/" + code) != OK:
		checking_room_code = ""
		busy = false
		status_label.text = "Could not check room. Please try again."

func _join_room(code: String) -> void:
	var endpoint: String = _room_base() + "?room=" + code
	if Network_Manager.last_server_address != endpoint:
		Network_Manager.reconnect_token = ""
		Network_Manager.local_player_seat_id = -1
	Network_Manager.current_room_code = code
	Network_Manager.local_player_name = username_line_edit.text.strip_edges()
	busy = true
	status_label.text = "Connecting..."
	status_label.visible = true
	Network_Manager.join_server(endpoint)

func _create_game() -> void:
	var address: String = _room_base()
	if not address.ends_with("/game"):
		status_label.text = "The server URL must end in /game."
		status_label.visible = true
		return
	var rooms_url: String = address.trim_suffix("/game").replace("wss://", "https://").replace("ws://", "http://") + "/rooms"
	busy = true
	status_label.text = "Creating Game..."
	status_label.visible = true
	if room_request.request(rooms_url, PackedStringArray(), HTTPClient.METHOD_POST) != OK:
		busy = false
		status_label.text = "Could not create Game. Please try again."

func _on_room_created(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	busy = false
	if not checking_room_code.is_empty():
		var code: String = checking_room_code
		checking_room_code = ""
		if result == HTTPRequest.RESULT_SUCCESS and response_code == 200:
			_join_room(code)
		else:
			status_label.text = "Room is full." if response_code == 409 else "Room expired or could not be found." if response_code == 404 or response_code == 410 else "Could not check room. Please try again."
		return
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		status_label.text = "Too many creation attempts. Try again shortly." if response_code == 429 else "Room capacity reached. Try again later." if response_code == 503 else "Could not create Game. Please try again."
		return
	var response: Variant = JSON.parse_string(body.get_string_from_utf8())
	if not response is Dictionary or not str(response.get("code", "")).length() == 16:
		status_label.text = "Invalid room response."
		return
	room_code_edit.text = str(response.code)
	_join_room(str(response.code))

# --- Triggered when connection fails (from ClientHandler) ---
func connection_failed():
	busy = false
	if not status_label.text.contains("Lobby full"):
		status_label.text = "❌ Could not connect to the hosted game server. Please try again." if not WebBuildConfig.hosted_server_url.is_empty() else "❌ Error connecting."
	status_label.visible = true

# --- Triggered on successful connection (from ClientHandler or server peer registration) ---
func connection_success(_user_id = null):
	status_label.text = "Joining Lobby..."
	status_label.visible = true

	# Send the username to the server for player registration
	Network_Manager.local_player_name = username_line_edit.text.strip_edges()
	Network_Manager.rpc_id(1, "register_player", Network_Manager.local_player_name, multiplayer.get_unique_id(), Network_Manager.reconnect_token)
	print("Emitting username:", username_line_edit.text)


func _on_lobby_admission_result(accepted: bool, reason: String, _seat_peer_id: int, _reconnect_token: String, reconnected: bool) -> void:
	if not accepted:
		busy = false
		status_label.text = reason if not reason.is_empty() else "Could not join Lobby."
		status_label.visible = true
		return
	status_label.text = "✅ Connected!"
	if reconnected:
		get_tree().change_scene_to_file("res://scenes/game/MainGame.tscn")
	else:
		change_to_lobby()

# --- Helper to change scenes to the main lobby UI ---
func change_to_lobby():
	get_tree().change_scene_to_packed(lobby_scene)

func _apply_card_button_theme_to_tree(root: Node) -> void:
	if root == null:
		return
	if root is Button:
		_style_card_button(root as Button)
	for child in root.get_children():
		_apply_card_button_theme_to_tree(child)

func _style_card_button(button: Button) -> void:
	if button == null:
		return
	MDTheme.apply_button(button, 18)
	TouchLayout.style_button(button)

func _apply_line_edit_theme_to_tree(root: Node) -> void:
	if root == null:
		return
	if root is LineEdit:
		_style_line_edit(root as LineEdit)
	for child in root.get_children():
		_apply_line_edit_theme_to_tree(child)

func _style_line_edit(line_edit: LineEdit) -> void:
	if line_edit == null:
		return
	MDTheme.apply_line_edit(line_edit, 20)
	line_edit.custom_minimum_size = Vector2(maxf(line_edit.custom_minimum_size.x, 320.0), 44.0)
	TouchLayout.style_menu_input(line_edit)
