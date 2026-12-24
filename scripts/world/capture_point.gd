extends Node2D
class_name CapturePoint


# ==========================================
# SIGNALS
# ==========================================

signal ownership_changed(old_team_id: int, new_team_id: int)


# ==========================================
# CAPTURE CONFIGURATION
# ==========================================

@export var capture_time: float = 3.0

@export_group("Benefits")

@export var grants_vision: bool = true
@export var vision_radius: int = 10

@export var grants_unit_capacity: bool = true
@export var unit_capacity_bonus: int = 5

@export var can_spawn_units: bool = true

@export var income_bonus_per_cycle: int = 5

# ==========================================
# OWNERSHIP AND CAPTURE STATE
# ==========================================

@export var owner_team_id: int = 0:
	set(value):
		if owner_team_id == value:
			return

		var old_team_id = owner_team_id
		owner_team_id = value

		if is_node_ready():
			update_visuals()
			ownership_changed.emit(old_team_id, value)


@export var owner_player_id: int = 0:
	set(value):
		if owner_player_id == value:
			return

		owner_player_id = value

		if is_node_ready():
			update_visuals()


var capturing_team_id: int = 0
var capture_progress: float = 0.0
var is_contested: bool = false

const PROGRESS_SYNC_INTERVAL: float = 0.1
var progress_sync_timer: float = 0.0


# ==========================================
# NODE REFERENCES
# ==========================================

@onready var visual: Sprite2D = $Image
@onready var capture_area: Area2D = $CaptureArea
@onready var spawn_points: Node2D = $SpawnPoints
@onready var capture_progress_bar: ProgressBar = $CaptureProgress


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	capture_area.monitoring = true
	capture_area.add_to_group("capture_point_area")

	capture_progress_bar.min_value = 0
	capture_progress_bar.max_value = capture_time
	capture_progress_bar.value = 0
	capture_progress_bar.hide()

	update_visuals()


# ==========================================
# CAPTURE PROCESSING
# ==========================================

func _physics_process(delta: float) -> void:
	if NetworkManager.session_active and not multiplayer.is_server():
		return

	var team_counts = get_occupying_team_counts()

	update_capture_state(team_counts, delta)

	# Synchronize capture progress with clients.
	if NetworkManager.session_active:
		progress_sync_timer += delta

		if progress_sync_timer >= PROGRESS_SYNC_INTERVAL:
			progress_sync_timer = 0.0
			sync_capture_state.rpc(capturing_team_id, capture_progress, is_contested)

	update_capture_display()


func get_occupying_team_counts() -> Dictionary:
	var team_counts: Dictionary = {}

	for area in capture_area.get_overlapping_areas():
		if not area is Unit:
			continue

		var unit = area as Unit

		if not is_instance_valid(unit) or unit.is_queued_for_deletion():
			continue

		var team = unit.get_team_id()

		if team <= 0:
			continue

		team_counts[team] = int(team_counts.get(team, 0)) + 1

	return team_counts


func get_capturing_player_id(team_id: int) -> int:
	var player_counts: Dictionary = {}

	for area in capture_area.get_overlapping_areas():
		if not area is Unit:
			continue

		var unit = area as Unit

		if not is_instance_valid(unit) or unit.is_queued_for_deletion():
			continue

		if unit.get_team_id() != team_id:
			continue

		var peer_id: int = unit.owner_peer_id

		# Fallback to the owning controller if necessary.
		if peer_id <= 0 and unit.get_parent() is TroopController:
			peer_id = (unit.get_parent() as TroopController).player_peer_id

		if peer_id <= 0:
			continue

		player_counts[peer_id] = int(player_counts.get(peer_id, 0)) + 1

	# Find the player with the most units inside the capture area.
	var best_peer_id: int = 0
	var best_count: int = -1

	for peer_id in player_counts:
		var count: int = int(player_counts[peer_id])

		if count > best_count:
			best_count = count
			best_peer_id = int(peer_id)

		elif count == best_count and int(peer_id) < best_peer_id:
			best_peer_id = int(peer_id)

	return best_peer_id


func update_capture_state(team_counts: Dictionary, delta: float) -> void:
	var present_teams = team_counts.keys()

	# Nobody is inside the capture area.
	if present_teams.is_empty():
		reset_capture()
		return

	# Multiple teams are fighting over the node.
	if present_teams.size() > 1:
		is_contested = true
		return

	is_contested = false

	var attacking_team: int = present_teams[0]

	# The current owner is defending their node.
	if attacking_team == owner_team_id:
		reset_capture()
		return

	# A different team is capturing the node.
	if capturing_team_id != attacking_team:
		capturing_team_id = attacking_team
		capture_progress = 0.0

	capture_progress += delta

	# Capture completed.
	if capture_progress >= capture_time:
		var capturing_player = get_capturing_player_id(attacking_team)
		set_owner_team(attacking_team, capturing_player)


func reset_capture() -> void:
	capturing_team_id = 0
	capture_progress = 0.0
	is_contested = false


# ==========================================
# OWNERSHIP MANAGEMENT
# ==========================================

func set_owner_team(new_team_id: int, capturing_player_id: int = 0) -> void:
	if NetworkManager.session_active and not multiplayer.is_server():
		return

	if new_team_id < 0 or owner_team_id == new_team_id:
		return

	# Remember which individual player captured the point.
	if new_team_id == 0:
		owner_player_id = 0
	else:
		owner_player_id = capturing_player_id

	# MultiplayerSynchronizer replicates both properties.
	owner_team_id = new_team_id

	reset_capture()

	print(
		name,
		" captured by team ",
		new_team_id,
		" and player ",
		owner_player_id
	)


# ==========================================
# CAPTURE PROGRESS SYNCHRONIZATION
# ==========================================

@rpc("authority", "call_local", "unreliable")
func sync_capture_state(team_id: int, progress: float, contested: bool) -> void:
	capturing_team_id = team_id
	capture_progress = progress
	is_contested = contested

	update_capture_display()


# ==========================================
# VISUAL UPDATES
# ==========================================

func update_visuals() -> void:
	if owner_team_id == 0 or owner_player_id <= 0:
		visual.modulate = Color.WHITE
		return

	# Find the player in the synchronized player registry.
	if not NetworkManager.players.has(owner_player_id):
		visual.modulate = Color.WHITE
		return

	var player_data: Dictionary = NetworkManager.players[owner_player_id]
	var player_slot: int = int(player_data["player_slot"])

	visual.modulate = NetworkManager.get_player_color(player_slot)


func update_capture_display() -> void:
	capture_progress_bar.max_value = capture_time
	capture_progress_bar.value = capture_progress
	capture_progress_bar.visible = capturing_team_id != 0


# ==========================================
# SPAWN LOCATION ACCESS
# ==========================================

func get_spawn_positions() -> Array[Vector2]:
	var positions: Array[Vector2] = []

	for marker in spawn_points.get_children():
		if marker is Marker2D:
			positions.append(marker.global_position)

	return positions
