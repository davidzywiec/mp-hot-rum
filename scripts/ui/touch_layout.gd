extends RefCounted
class_name TouchLayout

static var _enabled: int = -1

static func is_enabled() -> bool:
	if _enabled == -1:
		_enabled = 1 if OS.has_feature("web") and bool(JavaScriptBridge.eval("window.hotRumTouchLayout === true")) else 0
	return _enabled == 1

static func style_button(button: Button) -> void:
	if not is_enabled():
		return
	button.custom_minimum_size.y = maxf(button.custom_minimum_size.y, 68.0)
	button.add_theme_font_size_override("font_size", 25)

static func style_menu_input(input: LineEdit) -> void:
	if not is_enabled():
		return
	input.custom_minimum_size.y = maxf(input.custom_minimum_size.y, 70.0)
	input.add_theme_font_size_override("font_size", 28)
