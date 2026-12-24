extends Node2D
class_name UnitProductionController

signal spawn_point_changed(capture_point: CapturePoint)


# ==========================================
# SELECTED SPAWN LOCATION
# ==========================================

var selected_spawn_point: CapturePoint = null


# ==========================================
# NODE REFERENCES
# ==========================================

@onready var player_controller: TroopController = get_parent()
@onready var capture_point_manager: CapturePointManager = MapContext.get_capture_point_manager()
@onready var tile_map: TileMapLayer = MapContext.get_tile_map()
@onready var grid_manager = $"../../../Grid Manager"
@onready var movement_traffic_manager: MovementTrafficManager = grid_manager.movement_traffic_manager


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	capture_point_manager.capture_point_ownership_changed.connect(_on_capture_point_ownership_changed)


func _draw() -> void:
	if not is_instance_valid(selected_spawn_point):
		return

	if selected_spawn_point.is_queued_for_deletion():
		return

	var circle_position = to_local(selected_spawn_point.global_position)

	draw_arc(
		circle_position,
		45,
		0.0,
		TAU,
		64,
		Color(0.2, 0.7, 1.0, 0.9),
		2.0,
		true
	)
# ==========================================
# SPAWN LOCATION SELECTION
# ==========================================

func select_spawn_point(capture_point: CapturePoint) -> bool:
	if not is_instance_valid(capture_point) or capture_point.is_queued_for_deletion():
		return false

	if capture_point.owner_team_id != player_controller.team_id:
		print("You don't own this capture point!")
		return false

	selected_spawn_point = capture_point
	spawn_point_changed.emit(capture_point)

	print("Selected spawn location: ", capture_point.name)
	queue_redraw()
	return true


func clear_spawn_point() -> void:
	selected_spawn_point = null
	spawn_point_changed.emit(null)
	queue_redraw()


func _on_capture_point_ownership_changed(capture_point: CapturePoint, _old_team_id: int, new_team_id: int) -> void:
	if selected_spawn_point != capture_point:
		return

	if new_team_id == player_controller.team_id:
		return


	# Find another capture point owned by this player.
	var owned_capture_points = player_controller.capture_point_manager.get_team_capture_points(player_controller.team_id)

	for point in owned_capture_points:
		if not is_instance_valid(point) or point.is_queued_for_deletion():
			continue

		if point == capture_point:
			continue

		select_spawn_point(point)
		return

	# No remaining capture points.
	clear_spawn_point()

# ==========================================
# SPAWN LOCATION VALIDATION
# ==========================================

func get_available_spawn_position(capture_point: CapturePoint) -> Variant:
	if not is_instance_valid(capture_point) or capture_point.is_queued_for_deletion():
		return null

	var occupied: Dictionary = movement_traffic_manager.get_occupied_tiles()

	for spawn_position: Vector2 in capture_point.get_spawn_positions():
		var spawn_tile = tile_map.local_to_map(tile_map.to_local(spawn_position))

		# GridManager now owns map validation. A spawn tile must be inside
		# the map and walkable; PathfindingService owns the AStarGrid2D region.
		if not grid_manager.is_tile_walkable(spawn_tile):
			continue

		# Don't spawn on top of another unit or an occupied movement destination.
		if occupied.has(spawn_tile):
			continue

		return spawn_position

	return null


# ==========================================
# UNIT SPAWNING REQUESTS
# ==========================================

func request_unit_purchase(unit_id: StringName) -> void:
	if not is_instance_valid(selected_spawn_point) or selected_spawn_point.is_queued_for_deletion():
		print("Select a spawn location first!")
		return

	# Send the selected capture point's path to the host.
	var spawn_point_path = get_tree().current_scene.get_path_to(selected_spawn_point)

	if NetworkManager.session_active:
		if multiplayer.is_server():
			process_unit_purchase(multiplayer.get_unique_id(), unit_id, spawn_point_path)
		else:
			submit_unit_purchase.rpc_id(1, String(unit_id), spawn_point_path)
	else:
		process_unit_purchase(0, unit_id, spawn_point_path)


@rpc("any_peer", "call_remote", "reliable")
func submit_unit_purchase(unit_id: String, spawn_point_path: NodePath) -> void:
	if not multiplayer.is_server():
		return

	var sender_id = multiplayer.get_remote_sender_id()
	process_unit_purchase(sender_id, StringName(unit_id), spawn_point_path)


# ==========================================
# UNIT SPAWNING VALIDATION
# ==========================================

func process_unit_purchase(peer_id: int, unit_id: StringName, spawn_point_path: NodePath) -> void:
	if NetworkManager.session_active:
		if not multiplayer.is_server():
			return

		# Verify that this player owns this controller.
		if peer_id != player_controller.player_peer_id:
			return

		if not NetworkManager.players.has(peer_id):
			return

		if int(NetworkManager.players[peer_id]["team_id"]) != player_controller.team_id:
			return

	# Find the requested capture point.
	var capture_point = get_tree().current_scene.get_node_or_null(spawn_point_path) as CapturePoint

	if capture_point == null or capture_point.is_queued_for_deletion():
		return

	# Make sure this is a registered capture point.
	if not capture_point_manager.capture_points.has(capture_point):
		return

	# Make sure the player's team owns it.
	if capture_point.owner_team_id != player_controller.team_id:
		return

	# Check individual player capacity.
	var current_units = player_controller.get_unit_usage()

	# Find an available, walkable spawn position.
	var spawn_position = get_available_spawn_position(capture_point)

	if spawn_position == null:
		print("No available spawn positions!")
		return

	# Convert the UI request into a unit subtype. Reject unknown IDs on the host.
	var subtype: int = get_subtype_from_unit_id(unit_id)
	if subtype < 0:
		push_warning("Unknown unit type requested: %s" % unit_id)
		return
	var unit_cost = 0
	if subtype == Unit.SUBTYPE_FLAMETHROWER:
		unit_cost = 2
	else:
		unit_cost = 1
	if current_units + unit_cost > player_controller.max_units:
		print("Unit capacity reached!")
		return
	# Spawn the requested subtype.
	var unit = player_controller.spawn_unit(spawn_position, true, subtype)
	
	if unit == null:
		return

	print("Player ", peer_id, " spawned ", unit_id, " at ", capture_point.name)


func get_subtype_from_unit_id(unit_id: StringName) -> int:
	match unit_id:
		&"rifleman":
			return Unit.SUBTYPE_RIFLEMAN
		&"shotgunner":
			return Unit.SUBTYPE_SHOTGUNNER
		&"flamethrower":
			return Unit.SUBTYPE_FLAMETHROWER
		_:
			return -1
