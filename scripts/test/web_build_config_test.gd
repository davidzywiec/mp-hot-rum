extends SceneTree

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	await process_frame
	var config_script: Script = load("res://scripts/web/web_build_config.gd") as Script
	if config_script == null:
		_fail("Expected the Web build configuration script to exist.")
		return

	var config: Node = config_script.new() as Node
	var configured_url: String = str(config.call(
		"server_url_from_arguments",
		PackedStringArray(["--other-flag", "--server-url=wss://game.example.test:7001"])
	))
	if configured_url != "wss://game.example.test:7001":
		_fail("Expected the Web server URL argument to be read unchanged; got '%s'." % configured_url)
		return

	var missing_url: String = str(config.call(
		"server_url_from_arguments",
		PackedStringArray(["--other-flag"])
	))
	if not missing_url.is_empty():
		_fail("Expected the Web server URL to be empty when it is not configured.")
		return
	config.free()

	var web_config: Node = root.get_node("WebBuildConfig")
	if str(web_config.get("hosted_server_url")) != "wss://game.example.test:7001":
		_fail("Expected WebBuildConfig to read --server-url from Godot's user arguments; got '%s'." % str(web_config.get("hosted_server_url")))
		return

	print("[WEB_BUILD_CONFIG_TEST][PASS]")
	quit(0)

func _fail(message: String) -> void:
	printerr("[WEB_BUILD_CONFIG_TEST][FAIL] %s" % message)
	quit(1)
