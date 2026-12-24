extends Node

signal player_registry_changed
signal lobby_chat_message_received(sender_name: String, message: String)

signal connection_established
signal connection_error(message: String)
signal session_lost(message: String)

signal map_selection_changed(map_id: String)


# ==========================================
# CONFIGURATION
# ==========================================

const PORT: int = 7000
const MAX_CHAT_LENGTH: int = 200

const GAME_SCENE_PATH: String = "res://scene/maps/Game.tscn"

const DEFAULT_MAP_ID: String = "map1"

const MAP_IDS: Array[String] = [
	"map1",
	"map2"
]

const MAP_DISPLAY_NAMES: Dictionary = {
	"map1": "Map 1",
	"map2": "Map 2"
}

const MAP_SCENE_PATHS: Dictionary = {
	"map1": "res://scene/maps/map1.tscn",
	"map2": "res://scene/maps/map2.tscn"
}


# ==========================================
# SESSION STATE
# ==========================================

var max_players: int = 2
var peer: ENetMultiplayerPeer
var session_active: bool = false

var players: Dictionary = {}
var next_player_slot: int = 1

var selected_map_id: String = DEFAULT_MAP_ID

var match_starting: bool = false
var match_started: bool = false
var loaded_game_peers: Array[int] = []


# ==========================================
# INITIALIZATION
# ==========================================

func get_player_color(player_slot: int) -> Color:
	match player_slot:
		1: return Color("#3498db")
		2: return Color("#e67e22")
		3: return Color("#f1c40f")
		4: return Color("#2ecc71")
		_: return Color.WHITE


func _ready() -> void:
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


# ==========================================
# MAP CONFIGURATION
# ==========================================

func get_map_scene_path(map_id: String) -> String:
	return String(MAP_SCENE_PATHS.get(map_id, MAP_SCENE_PATHS[DEFAULT_MAP_ID]))


func request_map_selection(map_id: String) -> void:
	# Only the host is allowed to choose the map.
	if not session_active or not multiplayer.is_server():
		return

	if not MAP_SCENE_PATHS.has(map_id):
		return

	if selected_map_id == map_id:
		return

	selected_map_id = map_id

	# Changing maps invalidates everyone's previous ready status.
	for peer_id in players:
		var player_data: Dictionary = players[peer_id]
		player_data["ready"] = false
		players[peer_id] = player_data

	broadcast_player_registry()
	receive_map_selection.rpc(map_id)


@rpc("authority", "call_local", "reliable")
func receive_map_selection(map_id: String) -> void:
	if not MAP_SCENE_PATHS.has(map_id):
		return

	selected_map_id = map_id
	map_selection_changed.emit(map_id)

	print("Selected map: ", map_id)


# ==========================================
# SESSION MANAGEMENT
# ==========================================

func host_game(player_limit: int = 2) -> Error:
	if player_limit < 2:
		print("A game needs at least 2 players.")
		return ERR_INVALID_PARAMETER

	if session_active:
		return ERR_ALREADY_IN_USE

	max_players = player_limit
	peer = ENetMultiplayerPeer.new()

	var error = peer.create_server(PORT, max_players - 1)

	if error != OK:
		print("Unable to host: ", error)
		return error

	multiplayer.multiplayer_peer = peer
	session_active = true

	players.clear()
	next_player_slot = 1

	selected_map_id = DEFAULT_MAP_ID
	map_selection_changed.emit(selected_map_id)

	match_starting = false
	match_started = false
	loaded_game_peers.clear()

	register_player(1)
	broadcast_player_registry()

	print("Hosting game on port ", PORT)

	return OK


func join_game(address: String) -> Error:
	if session_active:
		return ERR_ALREADY_IN_USE

	peer = ENetMultiplayerPeer.new()

	var error = peer.create_client(address, PORT)

	if error != OK:
		print("Unable to join: ", error)
		return error

	multiplayer.multiplayer_peer = peer
	session_active = true

	print("Attempting to connect to: ", address)

	return OK


func disconnect_game() -> void:
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()

	peer = null
	session_active = false

	players.clear()
	next_player_slot = 1

	selected_map_id = DEFAULT_MAP_ID
	map_selection_changed.emit(selected_map_id)

	match_starting = false
	match_started = false
	loaded_game_peers.clear()

	player_registry_changed.emit()

	print("Disconnected from multiplayer.")


# ==========================================
# PLAYER REGISTRATION
# ==========================================

func register_player(peer_id: int) -> void:
	if not multiplayer.is_server() or players.has(peer_id):
		return

	var player_slot = next_player_slot
	next_player_slot += 1

	players[peer_id] = {
		"player_name": "Player %d" % player_slot,
		"player_slot": player_slot,
		"team_id": 0,
		"ready": false
	}

	print("Registered player: ", players[peer_id])


func broadcast_player_registry() -> void:
	player_registry_changed.emit()

	if session_active and multiplayer.is_server():
		receive_player_registry.rpc(players)


@rpc("authority", "call_remote", "reliable")
func receive_player_registry(new_players: Dictionary) -> void:
	players = new_players.duplicate(true)

	player_registry_changed.emit()

	print("Updated player registry: ", players)


@rpc("any_peer", "call_remote", "reliable")
func request_player_registry() -> void:
	if not multiplayer.is_server():
		return

	var sender_id = multiplayer.get_remote_sender_id()

	receive_player_registry.rpc_id(sender_id, players)
	receive_map_selection.rpc_id(sender_id, selected_map_id)


# ==========================================
# TEAM SELECTION
# ==========================================

func request_team_choice(team_id: int) -> void:
	if team_id != 1 and team_id != 2:
		return

	if not session_active:
		return

	if multiplayer.is_server():
		assign_player_team(multiplayer.get_unique_id(), team_id)
	else:
		submit_team_choice.rpc_id(1, team_id)


@rpc("any_peer", "call_remote", "reliable")
func submit_team_choice(team_id: int) -> void:
	if not multiplayer.is_server():
		return

	var peer_id = multiplayer.get_remote_sender_id()

	assign_player_team(peer_id, team_id)


func assign_player_team(peer_id: int, team_id: int) -> void:
	if not multiplayer.is_server():
		return

	if team_id != 1 and team_id != 2:
		return

	if not players.has(peer_id):
		return

	var player_data: Dictionary = players[peer_id]

	# Players must become unready before changing teams.
	if player_data["ready"]:
		return

	player_data["team_id"] = team_id
	players[peer_id] = player_data

	broadcast_player_registry()


# ==========================================
# READY SYSTEM
# ==========================================

func request_ready_toggle() -> void:
	var peer_id = multiplayer.get_unique_id()

	if not players.has(peer_id):
		return

	var player_data: Dictionary = players[peer_id]
	var new_ready_state = not bool(player_data["ready"])

	if multiplayer.is_server():
		set_player_ready(peer_id, new_ready_state)
	else:
		submit_ready_state.rpc_id(1, new_ready_state)


@rpc("any_peer", "call_remote", "reliable")
func submit_ready_state(ready_state: bool) -> void:
	if not multiplayer.is_server():
		return

	var peer_id = multiplayer.get_remote_sender_id()

	set_player_ready(peer_id, ready_state)


func set_player_ready(peer_id: int, ready_state: bool) -> void:
	if not multiplayer.is_server():
		return

	if not players.has(peer_id):
		return

	var player_data: Dictionary = players[peer_id]

	# A player must select a team before becoming ready.
	if ready_state and int(player_data["team_id"]) == 0:
		return

	player_data["ready"] = ready_state
	players[peer_id] = player_data

	broadcast_player_registry()


func can_start_match() -> bool:
	if not multiplayer.is_server():
		return false

	if players.size() < 2:
		return false

	var team_one_present = false
	var team_two_present = false

	for player_id in players:
		var player_data: Dictionary = players[player_id]
		var team_id = int(player_data["team_id"])

		if not player_data["ready"]:
			return false

		if team_id == 1:
			team_one_present = true
		elif team_id == 2:
			team_two_present = true
		else:
			return false

	return team_one_present and team_two_present


# ==========================================
# MATCH START REQUEST
# ==========================================

func request_start_match() -> void:
	if not multiplayer.is_server():
		return

	if match_starting or match_started:
		return

	if not can_start_match():
		print("Not everyone is ready, or both teams are not represented.")
		return

	print("Starting match on ", selected_map_id, "...")

	match_starting = true
	loaded_game_peers.clear()

	# Tell every player to load the game scene and the selected map.
	change_to_game_scene.rpc(GAME_SCENE_PATH, selected_map_id)


# ==========================================
# MATCH START
# ==========================================

@rpc("authority", "call_local", "reliable")
func change_to_game_scene(scene_path: String, map_id: String) -> void:
	if not MAP_SCENE_PATHS.has(map_id):
		push_error("Invalid map selected: " + map_id)

		if multiplayer.is_server():
			match_starting = false

		return

	selected_map_id = map_id
	map_selection_changed.emit(map_id)

	var error = get_tree().change_scene_to_file(scene_path)

	if error != OK:
		push_error("Unable to load game scene: " + scene_path)

		if multiplayer.is_server():
			match_starting = false

		return

	# Wait until the new scene and its selected map have entered the tree.
	await get_tree().scene_changed

	print("Game scene loaded on peer: ", multiplayer.get_unique_id())

	if multiplayer.is_server():
		mark_game_scene_loaded(1)
	else:
		report_game_scene_loaded.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func report_game_scene_loaded() -> void:
	if not multiplayer.is_server() or not match_starting:
		return

	var peer_id = multiplayer.get_remote_sender_id()

	if not players.has(peer_id):
		return

	mark_game_scene_loaded(peer_id)


func mark_game_scene_loaded(peer_id: int) -> void:
	if loaded_game_peers.has(peer_id):
		return

	loaded_game_peers.append(peer_id)

	print("Player ", peer_id, " finished loading.")

	# Wait until every connected player has loaded.
	if loaded_game_peers.size() == players.size():
		spawn_match_players()


func spawn_match_players() -> void:
	if not multiplayer.is_server() or match_started:
		return

	var unit_manager = get_unit_manager()

	if unit_manager == null:
		push_error("Unit Manager could not be found in the game scene!")
		return

	match_started = true

	print("Everyone loaded! Spawning player controllers.")

	for peer_id in players:
		var player_data: Dictionary = players[peer_id]

		unit_manager.spawn_player_controller(
			int(peer_id),
			int(player_data["player_slot"]),
			int(player_data["team_id"])
		)

	print("Match started!")


# ==========================================
# LOBBY CHAT
# ==========================================

func send_lobby_chat(message: String) -> void:
	var clean_message = message.strip_edges()

	if clean_message.is_empty():
		return

	if clean_message.length() > MAX_CHAT_LENGTH:
		return

	if not session_active:
		return

	if multiplayer.is_server():
		broadcast_lobby_chat(multiplayer.get_unique_id(), clean_message)
	else:
		submit_lobby_chat.rpc_id(1, clean_message)


@rpc("any_peer", "call_remote", "reliable")
func submit_lobby_chat(message: String) -> void:
	if not multiplayer.is_server():
		return

	var sender_id = multiplayer.get_remote_sender_id()
	var clean_message = message.strip_edges()

	if not players.has(sender_id):
		return

	if clean_message.is_empty() or clean_message.length() > MAX_CHAT_LENGTH:
		return

	broadcast_lobby_chat(sender_id, clean_message)


func broadcast_lobby_chat(sender_id: int, message: String) -> void:
	if not players.has(sender_id):
		return

	var player_data: Dictionary = players[sender_id]
	var sender_name: String = player_data["player_name"]

	receive_lobby_chat.rpc(sender_name, message)


@rpc("authority", "call_local", "reliable")
func receive_lobby_chat(sender_name: String, message: String) -> void:
	lobby_chat_message_received.emit(sender_name, message)


# ==========================================
# NODE REFERENCES
# ==========================================

func get_unit_manager() -> Node:
	var current_scene = get_tree().current_scene

	if current_scene == null:
		return null

	return current_scene.get_node_or_null("Unit Manager")


func get_player_controller(peer_id: int) -> Node:
	var unit_manager = get_unit_manager()

	if unit_manager == null:
		return null

	return unit_manager.get_node_or_null("PlayerController_%d" % peer_id)


# ==========================================
# MULTIPLAYER CALLBACKS
# ==========================================

func _on_peer_connected(id: int) -> void:
	print("Peer connected: ", id)

	if not multiplayer.is_server():
		return

	register_player(id)
	broadcast_player_registry()


func _on_peer_disconnected(id: int) -> void:
	print("Peer disconnected: ", id)

	if not multiplayer.is_server():
		return

	var unit_manager = get_unit_manager()

	if unit_manager != null and unit_manager.has_method("remove_player_controller"):
		unit_manager.remove_player_controller(id)

	players.erase(id)
	broadcast_player_registry()


func _on_connected_to_server() -> void:
	print("Successfully connected to server!")
	print("My Peer ID: ", multiplayer.get_unique_id())

	request_player_registry.rpc_id(1)

	connection_established.emit()


func _on_connection_failed() -> void:
	print("Connection failed!")

	disconnect_game()
	connection_error.emit("Connection failed. Check the IP address and make sure the host is available.")


func _on_server_disconnected() -> void:
	print("Server disconnected!")

	disconnect_game()
	session_lost.emit("The host left the lobby.")
