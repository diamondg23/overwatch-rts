extends Control
class_name LobbyUI


const MAIN_MENU_SCENE_PATH: String = "res://scene/core/main_menu.tscn"


var is_leaving_lobby: bool = false

var map_selector: OptionButton


# ==========================================
# NODE REFERENCES
# ==========================================

@onready var player_count: Label = $MarginContainer/MainVbox/Header/PlayerCount
@onready var player_list: VBoxContainer = $MarginContainer/MainVbox/MainContent/PlayerPanel/PlayerList

@onready var chat_messages: RichTextLabel = $MarginContainer/MainVbox/MainContent/ChatPanel/ChatVbox/ChatMessages
@onready var chat_input: LineEdit = $MarginContainer/MainVbox/MainContent/ChatPanel/ChatVbox/ChatInputRow/ChatInput
@onready var send_button: Button = $MarginContainer/MainVbox/MainContent/ChatPanel/ChatVbox/ChatInputRow/SendButton

@onready var team_1_button: Button = $MarginContainer/MainVbox/BottomBar/Team1Button
@onready var team_2_button: Button = $MarginContainer/MainVbox/BottomBar/Team2Button
@onready var ready_button: Button = $MarginContainer/MainVbox/BottomBar/ReadyButton
@onready var start_button: Button = $MarginContainer/MainVbox/BottomBar/StartButton
@onready var leave_button: Button = $MarginContainer/MainVbox/BottomBar/LeaveButton

@onready var bottom_bar: Container = $MarginContainer/MainVbox/BottomBar


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	NetworkManager.player_registry_changed.connect(_refresh_lobby)
	NetworkManager.lobby_chat_message_received.connect(_on_lobby_chat_message_received)
	NetworkManager.map_selection_changed.connect(_on_map_selection_changed)

	team_1_button.pressed.connect(_on_team_1_pressed)
	team_2_button.pressed.connect(_on_team_2_pressed)
	ready_button.pressed.connect(_on_ready_pressed)
	start_button.pressed.connect(_on_start_pressed)
	leave_button.pressed.connect(_on_leave_pressed)

	NetworkManager.session_lost.connect(_on_session_lost)
	send_button.pressed.connect(_on_send_pressed)
	chat_input.text_submitted.connect(_on_chat_input_submitted)

	chat_input.max_length = NetworkManager.MAX_CHAT_LENGTH

	_create_map_selector()

	# Only the host can start a match.
	start_button.visible = multiplayer.is_server()

	_refresh_lobby()


# ==========================================
# MAP SELECTION
# ==========================================

func _create_map_selector() -> void:
	var map_row := HBoxContainer.new()
	map_row.name = "MapSelection"

	var map_label := Label.new()
	map_label.text = "Map:"
	map_row.add_child(map_label)

	map_selector = OptionButton.new()
	map_selector.name = "MapSelector"
	map_selector.custom_minimum_size = Vector2(130.0, 0.0)

	for map_id in NetworkManager.MAP_IDS:
		map_selector.add_item(NetworkManager.MAP_DISPLAY_NAMES[map_id])
		map_selector.set_item_metadata(map_selector.item_count - 1, map_id)

	map_selector.item_selected.connect(_on_map_selected)
	map_row.add_child(map_selector)

	# Put map selection at the beginning of the existing bottom bar.
	bottom_bar.add_child(map_row)
	bottom_bar.move_child(map_row, 0)


func _on_map_selected(index: int) -> void:
	if not multiplayer.is_server():
		return

	var map_id: String = String(map_selector.get_item_metadata(index))
	NetworkManager.request_map_selection(map_id)


func _on_map_selection_changed(_map_id: String) -> void:
	_refresh_map_selection()


func _refresh_map_selection() -> void:
	if map_selector == null:
		return

	var selected_index = NetworkManager.MAP_IDS.find(NetworkManager.selected_map_id)

	if selected_index >= 0:
		map_selector.select(selected_index)

	# Clients can see the selection but cannot change it.
	map_selector.disabled = not multiplayer.is_server()


# ==========================================
# PLAYER LIST
# ==========================================

func _refresh_lobby() -> void:
	# Remove the old player entries.
	for child in player_list.get_children():
		child.queue_free()

	# Update the player count.
	player_count.text = "%d/%d Players" % [
		NetworkManager.players.size(),
		NetworkManager.max_players
	]

	# Sort player IDs so the list stays in a consistent order.
	var peer_ids: Array = NetworkManager.players.keys()
	peer_ids.sort()

	# Create a label for each player.
	for peer_id in peer_ids:
		var player_data: Dictionary = NetworkManager.players[peer_id]

		var player_name: String = player_data["player_name"]
		var team_id: int = int(player_data["team_id"])
		var is_ready: bool = bool(player_data["ready"])

		var team_text = "Unassigned"

		if team_id == 1:
			team_text = "Team 1"
		elif team_id == 2:
			team_text = "Team 2"

		var ready_text = "Ready" if is_ready else "Not Ready"
		var host_text = " (Host)" if int(peer_id) == 1 else ""

		var player_label = Label.new()
		player_label.text = "%s%s\n%s | %s" % [
			player_name,
			host_text,
			team_text,
			ready_text
		]

		player_list.add_child(player_label)

	# Update the local player's controls.
	_refresh_player_controls()
	_refresh_map_selection()


func _refresh_player_controls() -> void:
	var my_peer_id = multiplayer.get_unique_id()

	if not NetworkManager.players.has(my_peer_id):
		return

	var player_data: Dictionary = NetworkManager.players[my_peer_id]

	var team_id: int = int(player_data["team_id"])
	var is_ready: bool = bool(player_data["ready"])

	team_1_button.disabled = is_ready or team_id == 1
	team_2_button.disabled = is_ready or team_id == 2

	ready_button.disabled = team_id == 0
	ready_button.text = "Unready" if is_ready else "Ready"

	# Only the host can see and use the Start button.
	start_button.visible = multiplayer.is_server()

	if multiplayer.is_server():
		start_button.disabled = not NetworkManager.can_start_match()


# ==========================================
# TEAM SELECTION
# ==========================================

func _on_team_1_pressed() -> void:
	NetworkManager.request_team_choice(1)


func _on_team_2_pressed() -> void:
	NetworkManager.request_team_choice(2)


# ==========================================
# READY SYSTEM
# ==========================================

func _on_ready_pressed() -> void:
	NetworkManager.request_ready_toggle()


# ==========================================
# MATCH START
# ==========================================

func _on_start_pressed() -> void:
	NetworkManager.request_start_match()


# ==========================================
# LEAVE LOBBY
# ==========================================

func _on_leave_pressed() -> void:
	if is_leaving_lobby:
		return

	is_leaving_lobby = true
	leave_button.disabled = true

	NetworkManager.disconnect_game()

	return_to_main_menu()


func _on_session_lost(message: String) -> void:
	if is_leaving_lobby:
		return

	print(message)

	is_leaving_lobby = true
	return_to_main_menu()


func return_to_main_menu() -> void:
	var error = get_tree().change_scene_to_file(MAIN_MENU_SCENE_PATH)

	if error != OK:
		push_error("Unable to return to main menu: " + error_string(error))


# ==========================================
# LOBBY CHAT
# ==========================================

func _on_send_pressed() -> void:
	_send_chat_message(chat_input.text)


func _on_chat_input_submitted(message: String) -> void:
	_send_chat_message(message)


func _send_chat_message(message: String) -> void:
	NetworkManager.send_lobby_chat(message)
	chat_input.clear()


func _on_lobby_chat_message_received(sender_name: String, message: String) -> void:
	chat_messages.push_bold()
	chat_messages.add_text(sender_name + ": ")
	chat_messages.pop()

	chat_messages.add_text(message + "\n")

	chat_messages.scroll_to_line(chat_messages.get_line_count())
