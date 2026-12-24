extends Node


# ==========================================
# SIGNALS
# ==========================================

signal unit_registered(unit: Unit)
signal unit_unregistered(unit: Unit)
signal unit_tile_changed(unit: Unit, previous_tile: Vector2i, current_tile: Vector2i)


# ==========================================
# VARIABLES
# ==========================================

const TROOP_CONTROLLER_SCENE = preload("res://scene/in_game/PlayerController.tscn")
const SPATIAL_CELL_SIZE_TILES: int = 8

# Combat units only. MobileActor instances are tracked by MovementTrafficManager.
var all_units: Array[Unit] = []

# Maps a spatial-cell coordinate to the combat units currently inside it.
var units_by_spatial_cell: Dictionary = {}

# Maps a Unit instance ID to its current spatial-cell coordinate.
var unit_spatial_cells: Dictionary = {}

@onready var tile_map: TileMapLayer = MapContext.get_tile_map()
@onready var player_spawner: MultiplayerSpawner = $MultiplayerSpawner
@onready var player_starts: Node2D = MapContext.get_player_starts()


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	player_spawner.spawn_function = Callable(self, "_spawn_player_controller")


# ==========================================
# PLAYER CONTROLLER SPAWNING
# ==========================================

func spawn_player_controller(peer_id: int, player_slot: int, team_id: int) -> Node:
	if not multiplayer.is_server():
		return null

	var data = {
		"peer_id": peer_id,
		"player_slot": player_slot,
		"team_id": team_id
	}

	var controller = player_spawner.spawn(data)

	if controller != null:
		spawn_starting_units(controller, player_slot)

	return controller


func _spawn_player_controller(data: Variant) -> Node:
	var controller = TROOP_CONTROLLER_SCENE.instantiate()

	controller.name = "PlayerController_%d" % int(data["peer_id"])
	controller.set("player_peer_id", int(data["peer_id"]))
	controller.set("player_slot", int(data["player_slot"]))
	controller.set("team_id", int(data["team_id"]))

	return controller


func spawn_starting_units(controller: Node, player_slot: int) -> void:
	var slot = player_starts.get_node_or_null("Slot%d" % player_slot)

	if slot == null:
		push_warning("No starting position found for player slot %d" % player_slot)
		return

	for marker in slot.get_children():
		if marker is Marker2D:
			# Starting units are ready immediately; only purchased units deploy.
			controller.call("spawn_unit", marker.global_position, false)


# ==========================================
# UNIT REGISTRY
# ==========================================

func register_unit(unit: Unit) -> void:
	if not is_instance_valid(unit) or all_units.has(unit):
		return

	all_units.append(unit)

	# MobileActor initializes last_vision_tile before Unit calls register_unit().
	# Reuse that tile to place the unit into the spatial index immediately.
	var unit_tile: Vector2i = unit.last_vision_tile
	if unit_tile == Vector2i(-1, -1) and is_instance_valid(tile_map):
		unit_tile = tile_map.local_to_map(tile_map.to_local(unit.global_position))

	_add_unit_to_spatial_cell(unit, unit_tile)

	if not unit.vision_tile_changed.is_connected(_on_actor_vision_tile_changed):
		unit.vision_tile_changed.connect(_on_actor_vision_tile_changed)

	unit_registered.emit(unit)


func unregister_unit(unit: Unit) -> void:
	if not is_instance_valid(unit):
		return

	var was_registered = all_units.has(unit)

	if unit.vision_tile_changed.is_connected(_on_actor_vision_tile_changed):
		unit.vision_tile_changed.disconnect(_on_actor_vision_tile_changed)

	_remove_unit_from_spatial_cell(unit)
	all_units.erase(unit)

	if was_registered:
		unit_unregistered.emit(unit)


func _on_actor_vision_tile_changed(actor: MobileActor, previous_tile: Vector2i, current_tile: Vector2i) -> void:
	if actor is Unit:
		var unit := actor as Unit
		if all_units.has(unit):
			_update_unit_spatial_cell(unit, current_tile)
			unit_tile_changed.emit(unit, previous_tile, current_tile)


# ==========================================
# SPATIAL INDEX
# ==========================================

func get_spatial_cell_for_tile(tile: Vector2i) -> Vector2i:
	# floori() is important for maps that use negative tile coordinates.
	return Vector2i(
		floori(float(tile.x) / float(SPATIAL_CELL_SIZE_TILES)),
		floori(float(tile.y) / float(SPATIAL_CELL_SIZE_TILES))
	)


func _add_unit_to_spatial_cell(unit: Unit, tile: Vector2i) -> void:
	var cell := get_spatial_cell_for_tile(tile)
	var cell_units: Array = units_by_spatial_cell.get(cell, [])

	if not units_by_spatial_cell.has(cell):
		units_by_spatial_cell[cell] = cell_units

	if not cell_units.has(unit):
		cell_units.append(unit)

	unit_spatial_cells[unit.get_instance_id()] = cell


func _remove_unit_from_spatial_cell(unit: Unit) -> void:
	var unit_id := unit.get_instance_id()
	if not unit_spatial_cells.has(unit_id):
		return

	var cell: Vector2i = unit_spatial_cells[unit_id]
	var cell_units: Array = units_by_spatial_cell.get(cell, [])
	cell_units.erase(unit)

	if cell_units.is_empty():
		units_by_spatial_cell.erase(cell)

	unit_spatial_cells.erase(unit_id)


func _update_unit_spatial_cell(unit: Unit, current_tile: Vector2i) -> void:
	var unit_id := unit.get_instance_id()
	var new_cell := get_spatial_cell_for_tile(current_tile)

	if unit_spatial_cells.has(unit_id):
		var old_cell: Vector2i = unit_spatial_cells[unit_id]
		if old_cell == new_cell:
			return

		_remove_unit_from_spatial_cell(unit)

	_add_unit_to_spatial_cell(unit, current_tile)


func get_spatial_candidates(world_position: Vector2, search_radius: float) -> Array[Unit]:
	# Returns candidates from every spatial cell intersecting the search bounds.
	# Callers must still perform exact distance, team, and line-of-sight checks.
	var candidates: Array[Unit] = []

	if search_radius < 0.0:
		return candidates

	# A fallback prevents combat from breaking if the map or TileSet is not ready.
	if not is_instance_valid(tile_map) or tile_map.tile_set == null:
		return get_all_valid_units()

	var tile_size: Vector2i = tile_map.tile_set.tile_size
	if tile_size.x <= 0 or tile_size.y <= 0:
		return get_all_valid_units()

	var center_tile := tile_map.local_to_map(tile_map.to_local(world_position))
	# Add one tile of padding because the queried position may be near a tile edge.
	var tile_radius_x := int(ceil(search_radius / float(tile_size.x))) + 1
	var tile_radius_y := int(ceil(search_radius / float(tile_size.y))) + 1

	var minimum_cell := get_spatial_cell_for_tile(center_tile - Vector2i(tile_radius_x, tile_radius_y))
	var maximum_cell := get_spatial_cell_for_tile(center_tile + Vector2i(tile_radius_x, tile_radius_y))

	for cell_x in range(minimum_cell.x, maximum_cell.x + 1):
		for cell_y in range(minimum_cell.y, maximum_cell.y + 1):
			var cell: Vector2i = Vector2i(cell_x, cell_y)
			var cell_units: Array = units_by_spatial_cell.get(cell, [])

			for unit: Unit in cell_units:
				if is_instance_valid(unit) and not unit.is_queued_for_deletion():
					candidates.append(unit)

	return candidates


func get_all_valid_units() -> Array[Unit]:
	var valid_units: Array[Unit] = []

	for unit: Unit in all_units:
		if is_instance_valid(unit) and not unit.is_queued_for_deletion():
			valid_units.append(unit)

	return valid_units


# ==========================================
# TEAM INFORMATION
# ==========================================

func get_team_units(team_id: int) -> Array[Unit]:
	var team_units: Array[Unit] = []

	for unit in all_units:
		if is_instance_valid(unit) and not unit.is_queued_for_deletion() and unit.get_team_id() == team_id:
			team_units.append(unit)

	return team_units


# ==========================================
# SHOT VISUALIZATION
# ==========================================

const SHOT_VISUAL_DURATION: float = 1.0


func show_shot(start_position: Vector2, end_position: Vector2, player_slot: int) -> void:
	if NetworkManager.session_active:
		if not multiplayer.is_server():
			return

		display_shot.rpc(start_position, end_position, player_slot)
	else:
		create_shot_visual(start_position, end_position, player_slot)


@rpc("authority", "call_local", "unreliable")
func display_shot(start_position: Vector2, end_position: Vector2, player_slot: int) -> void:
	create_shot_visual(start_position, end_position, player_slot)


func create_shot_visual(start_position: Vector2, end_position: Vector2, player_slot: int) -> void:
	var shot_line = Line2D.new()

	shot_line.name = "ShotVisual"
	shot_line.top_level = true
	shot_line.width = 3.0
	shot_line.default_color = NetworkManager.get_player_color(player_slot)
	shot_line.z_index = 100
	shot_line.z_as_relative = false

	get_tree().current_scene.add_child(shot_line)

	shot_line.global_position = Vector2.ZERO
	shot_line.add_point(start_position)
	shot_line.add_point(end_position)

	var tween = shot_line.create_tween()
	tween.tween_property(shot_line, "modulate:a", 0.0, SHOT_VISUAL_DURATION)
	tween.tween_callback(shot_line.queue_free)


# ==========================================
# PLAYER REMOVAL
# ==========================================

func remove_player_controller(peer_id: int) -> void:
	if not multiplayer.is_server():
		return

	for child in get_children():
		if child.name == "PlayerController_%d" % peer_id:
			child.queue_free()
			return
