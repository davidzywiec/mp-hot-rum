extends Node

const SERVER_URL_ARGUMENT_PREFIX: String = "--server-url="

var hosted_server_url: String = ""

func _ready() -> void:
	hosted_server_url = server_url_from_arguments(OS.get_cmdline_user_args())

func server_url_from_arguments(arguments: PackedStringArray) -> String:
	for argument in arguments:
		if argument.begins_with(SERVER_URL_ARGUMENT_PREFIX):
			return argument.trim_prefix(SERVER_URL_ARGUMENT_PREFIX).strip_edges()
	return ""
