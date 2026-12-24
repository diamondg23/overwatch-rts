extends RefCounted
class_name MovementOrderPlanner


# ==========================================
# MOVEMENT ORDER TYPES
# ==========================================

const MOVEMENT_MODE_NORMAL: int = 0
const MOVEMENT_MODE_DEFENSIBLE: int = 1
const MOVEMENT_MODE_WALL_HUGGING: int = 2


# ==========================================
# DEPENDENCIES
# ==========================================

var _grid_manager: Node
var _destination_finder: DestinationFinder
var _pathfinding_service: PathfindingService
var _movement_traffic_manager: MovementTrafficManager
var _tile_map: TileMapLayer
var _formation_planner: FormationPlanner


func _init(
	grid_manager: Node,
	destination_finder: DestinationFinder,
	pathfinding_service: PathfindingService,
	movement_traffic_manager: MovementTrafficManager,
	tile_map: TileMapLayer,
	formation_planner: FormationPlanner
) -> void:
	_grid_manager = grid_manager
	_destination_finder = destination_finder
	_pathfinding_service = pathfinding_service
	_movement_traffic_manager = movement_traffic_manager
	_tile_map = tile_map
	_formation_planner = formation_planner


# ==========================================
# SHIFT-CLICK ORDER DETECTION
# ==========================================

func get_shift_click_order(clicked_tile: Vector2i) -> Dictionary:
	if not _grid_manager.is_tile_walkable(clicked_tile):
		return {}

	# Defensive surfaces take priority when both types are nearby.
	for direction in _grid_manager.CARDINAL_DIRECTIONS:
		if _destination_finder.is_valid_adjacent_neighbor(clicked_tile, direction, &"is defensible"):
			return {
				"movement_mode": MOVEMENT_MODE_DEFENSIBLE,
				"direction": direction
			}

	# If no defensive surface is nearby, allow Shift-click to hug a solid wall.
	for direction in _grid_manager.CARDINAL_DIRECTIONS:
		if _destination_finder.is_valid_adjacent_neighbor(clicked_tile, direction, &"is obstacle"):
			return {
				"movement_mode": MOVEMENT_MODE_WALL_HUGGING,
				"direction": direction
			}

	return {}


# ==========================================
# ORDER VALIDATION
# ==========================================

func is_valid_movement_order(start_tile: Vector2i, movement_mode: int, direction: Vector2i) -> bool:
	if movement_mode == MOVEMENT_MODE_NORMAL:
		return true

	if movement_mode != MOVEMENT_MODE_DEFENSIBLE and movement_mode != MOVEMENT_MODE_WALL_HUGGING:
		return false

	if not _grid_manager.CARDINAL_DIRECTIONS.has(direction):
		return false

	var required_custom_data: StringName

	if movement_mode == MOVEMENT_MODE_DEFENSIBLE:
		required_custom_data = &"is defensible"
	else:
		required_custom_data = &"is obstacle"

	return _destination_finder.is_valid_adjacent_neighbor(start_tile, direction, required_custom_data)


# ==========================================
# MOVEMENT PLAN CREATION
# ==========================================

# Returns a plan without moving units. MovementController remains responsible
# for applying the resulting paths after the request has been validated.
func create_movement_plan(
	start_tile: Vector2i,
	movement_mode: int,
	direction: Vector2i,
	units_to_move: Array[Unit],
	occupied: Dictionary
) -> Dictionary:
	if units_to_move.is_empty():
		return {}

	if not is_valid_movement_order(start_tile, movement_mode, direction):
		return {}

	match movement_mode:
		MOVEMENT_MODE_NORMAL:
			return _create_formation_plan(start_tile, occupied, units_to_move)
		MOVEMENT_MODE_DEFENSIBLE:
			return _create_adjacent_plan(start_tile, occupied, direction, units_to_move, &"is defensible")
		MOVEMENT_MODE_WALL_HUGGING:
			return _create_adjacent_plan(start_tile, occupied, direction, units_to_move, &"is obstacle")

	return {}


# ==========================================
# NORMAL FORMATION PLANNING
# ==========================================

func _create_formation_plan(start_tile: Vector2i, occupied: Dictionary, units_to_move: Array[Unit]) -> Dictionary:
	_pathfinding_service.clear_shared_path_trails()

	var congestion_map: Dictionary = _movement_traffic_manager.get_congestion_map(units_to_move)
	var unit_position_tiles: Array[Vector2i] = []
	var unit_start_tiles: Array[Vector2i] = []

	# Keep physical group formation separate from each unit's logical path start.
	for unit in units_to_move:
		var position_tile: Vector2i = _tile_map.local_to_map(_tile_map.to_local(unit.global_position))
		unit_position_tiles.append(position_tile)
		unit_start_tiles.append(unit.get_navigation_tile())

	var group_center = _formation_planner.get_group_center(unit_position_tiles)
	var unit_order = _formation_planner.get_unit_order_closest_to_center(unit_position_tiles, group_center)
	var available_tiles = occupied.duplicate()

	var planned_paths: Dictionary = {}
	var unresolved_indices: Array[int] = []

	# First pass: preserve relative positions whenever possible.
	for unit_index in unit_order:
		var unit = units_to_move[unit_index]
		var unit_position = unit_position_tiles[unit_index]
		var unit_start = unit_start_tiles[unit_index]

		if not _formation_planner.should_preserve_relative_position(unit_position, group_center):
			unresolved_indices.append(unit_index)
			continue

		var destination = _formation_planner.get_preserved_destination(unit_position, group_center, start_tile)

		if not _grid_manager.is_tile_walkable(destination) or available_tiles.has(destination):
			unresolved_indices.append(unit_index)
			continue

		var path = _get_unit_path(unit_start, destination, congestion_map)

		if path.is_empty():
			unresolved_indices.append(unit_index)
			continue

		planned_paths[unit] = path
		available_tiles[destination] = true

	# Second pass: assign nearby reachable spaces to unresolved units.
	for unit_index in unresolved_indices:
		var unit = units_to_move[unit_index]
		var unit_start = unit_start_tiles[unit_index]

		var destination = _destination_finder.find_reachable_tile(start_tile, unit_start, available_tiles)

		if destination == Vector2i(-1, -1):
			print("No reachable formation position for ", unit.name)
			continue

		var path = _get_unit_path(unit_start, destination, congestion_map)

		if path.is_empty():
			continue

		planned_paths[unit] = path
		available_tiles[destination] = true

	return {
		"paths": planned_paths,
		"initialize_formation_indices": true
	}


# ==========================================
# ADJACENT DESTINATION PLANNING
# ==========================================

func _create_adjacent_plan(
	start_tile: Vector2i,
	occupied: Dictionary,
	direction: Vector2i,
	units_to_move: Array[Unit],
	adjacent_custom_data: StringName
) -> Dictionary:
	# Start a fresh trail map for this command; units in this command can still share routes.
	_pathfinding_service.clear_shared_path_trails()

	var available_tiles = occupied.duplicate()
	var planned_paths: Dictionary = {}

	# Reuse the same reachable adjacent-tile search for cover and wall hugging.
	for unit in units_to_move:
		var unit_start_tile: Vector2i = unit.get_navigation_tile()
		var destination = _destination_finder.find_reachable_adjacent_tile(
			start_tile,
			unit_start_tile,
			available_tiles,
			direction,
			adjacent_custom_data
		)

		if destination == Vector2i(-1, -1):
			continue

		var path = _get_unit_path(unit_start_tile, destination, {})

		if path.is_empty():
			continue

		planned_paths[unit] = path
		available_tiles[destination] = true

	return {
		"paths": planned_paths,
		"initialize_formation_indices": false
	}


# ==========================================
# PATH GENERATION
# ==========================================

func _get_unit_path(start_tile: Vector2i, destination: Vector2i, congestion_map: Dictionary) -> Array[Vector2i]:
	if start_tile == destination:
		var stationary_path: Array[Vector2i] = [start_tile]
		return stationary_path

	return _pathfinding_service.get_path_with_shared_trails(start_tile, destination, true, congestion_map)
