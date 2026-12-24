extends Control
class_name MainMenu


# ==========================================
# CONFIGURATION
# ==========================================

const LOBBY_SCENE_PATH: String = "res://scene/core/lobby.tscn"
const DEFAULT_PLAYER_LIMIT: int = 4
const CONNECTION_TIMEOUT: float = 15.0

var is_connecting: bool = false
var connection_attempt_id: int = 0

# ==========================================
# NODE REFERENCES
# ==========================================

@onready var host_button: Button = $CenterContainer/MainVbox/HostButton
@onready var join_button: Button = $CenterContainer/MainVbox/JoinButton
@onready var address_input: LineEdit = $CenterContainer/MainVbox/AddressInput
@onready var connection_status: Label = $CenterContainer/MainVbox/ConnectionStatus
@onready var exit_button: Button = $CenterContainer/MainVbox/ExitButton


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	host_button.pressed.connect(_on_host_pressed)
	join_button.pressed.connect(_on_join_pressed)
	exit_button.pressed.connect(_on_exit_pressed)

	address_input.text_submitted.connect(_on_address_submitted)

	NetworkManager.connection_established.connect(_on_connection_established)
	NetworkManager.connection_error.connect(_on_connection_error)

	connection_status.text = ""


# ==========================================
# HOST GAME
# ==========================================

func _on_host_pressed() -> void:
	connection_status.text = "Starting server..."
	set_connection_controls_enabled(false)

	var error = NetworkManager.host_game(DEFAULT_PLAYER_LIMIT)

	if error != OK:
		connection_status.text = "Unable to host: " + error_string(error)
		set_connection_controls_enabled(true)
		return

	print("Server successfully created!")

	open_lobby()


# ==========================================
# JOIN GAME
# ==========================================

func _on_join_pressed() -> void:
	join_server()


func _on_address_submitted(_text: String) -> void:
	join_server()


func join_server() -> void:
	var address = address_input.text.strip_edges()

	if address.is_empty():
		connection_status.text = "Enter an IP address first."
		return

	connection_status.text = "Connecting to " + address + "..."
	set_connection_controls_enabled(false)

	var error = NetworkManager.join_game(address)

	if error != OK:
		connection_status.text = "Unable to connect: " + error_string(error)
		set_connection_controls_enabled(true)
		return

	is_connecting = true
	connection_attempt_id += 1

	wait_for_connection_timeout(connection_attempt_id)
func wait_for_connection_timeout(attempt_id: int) -> void:
	await get_tree().create_timer(CONNECTION_TIMEOUT).timeout

	if attempt_id != connection_attempt_id or not is_connecting:
		return

	is_connecting = false

	NetworkManager.disconnect_game()

	connection_status.text = "Connection timed out. Check the IP address and make sure the host is running."

	set_connection_controls_enabled(true)
# ==========================================
# CONNECTION CALLBACKS
# ==========================================

func _on_connection_established() -> void:
	connection_attempt_id += 1
	is_connecting = false

	connection_status.text = "Connected! Loading lobby..."
	open_lobby()


func _on_connection_error(message: String) -> void:
	connection_attempt_id += 1
	is_connecting = false

	connection_status.text = message
	set_connection_controls_enabled(true)
# ==========================================
# SCENE TRANSITION
# ==========================================

func open_lobby() -> void:
	var error = get_tree().change_scene_to_file(LOBBY_SCENE_PATH)

	if error != OK:
		connection_status.text = "Unable to load lobby: " + error_string(error)
		NetworkManager.disconnect_game()
		set_connection_controls_enabled(true)


# ==========================================
# BUTTON HELPERS
# ==========================================

func set_connection_controls_enabled(enabled: bool) -> void:
	host_button.disabled = not enabled
	join_button.disabled = not enabled
	address_input.editable = enabled


func _on_exit_pressed() -> void:
	get_tree().quit()
