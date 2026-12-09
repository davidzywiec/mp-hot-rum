# Player.gd
extends Resource
class_name Player

var peer_id: int = 0
var connection_peer_id: int = 0
var is_connected: bool = true
var ai_controlled: bool = false
var ai_control_difficulty: String = "Easy"
var reconnect_token: String = ""
var name: String
var ready: bool = false
var is_ai: bool = false
var difficulty: String = ""
var cards : Array = [] # could later be changed to Array[Card]
var current_phase: int = 1
var score: int = 0

func get_display_name() -> String:
	return get_display_name_for_state(name, ai_controlled)

static func get_display_name_for_state(player_name: String, is_ai_controlled: bool) -> String:
	return "%s (AI)" % player_name if is_ai_controlled else player_name


func to_dict() -> Dictionary:
	return {
		"peer_id": peer_id,
		"name": name,
		"ready": ready,
		"is_ai": is_ai,
		"difficulty": difficulty,
		"cards": cards,
		"current_phase": current_phase,
		"score": score
	}

func to_public_dict() -> Dictionary:
	return {
		"peer_id": peer_id,
		"name": name,
		"ready": ready,
		"is_ai": is_ai,
		"is_connected": is_connected,
		"ai_controlled": ai_controlled,
		"difficulty": ai_control_difficulty if ai_controlled else difficulty,
		"current_phase": current_phase,
		"score": score
	}
