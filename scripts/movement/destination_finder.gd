extends Node
class_name DestinationFinder


# ==========================================
# NODE REFERENCES
# ==========================================

@onready var grid_manager = get_parent()
@onready var pathfinding_service: PathfindingService = $"../PathFindingService"


# ==========================================
# DESTINATION SEARCH API
# ==========================================

func find_reachable_tile(start_tile: Vector2i, unit_start_tile: Vector2i, occupied: Dictionary) -> Vector2i:
	return breadth_first_search(
		start_tile,
		occupied,
		grid_manager.CARDINAL_DIRECTIONS,
		Vector2i.ZERO,
		false,
		true,
		unit_start_tile
	)


func find_reachable_adjacent_tile(start_tile: Vector2i, unit_start_tile: Vector2i, occupied: Dictionary, adjacent_direction: Vector2i, adjacent_custom_data: StringName) -> Vector2i:
	return breadth_first_search(
		start_tile,
		occupied,
		grid_manager.ALL_DIRECTIONS,
		adjacent_direction,
		true,
		true,
		unit_start_tile,
		adjacent_custom_data
	)


# ==========================================
# BREADTH-FIRST DESTINATION SEARCH
# ==========================================

func breadth_first_search(
	start_tile: Vector2i,
	occupied: Dictionary,
	directions: Array,
	adjacent_direction: Vector2i = Vector2i.ZERO,
	check_adjacent_tile: bool = false,
	check_unit_path: bool = false,
	unit_start_tile: Vector2i = Vector2i.ZERO,
	adjacent_custom_data: StringName = &"is defensible"
) -> Vector2i:
	var queue: Array[Vector2i] = [start_tile]
	var visited: Dictionary = {start_tile: true}
	var index = 0

	while index < queue.size():
		var current: Vector2i = queue[index]
		index += 1

		var has_required_neighbor = not check_adjacent_tile or is_valid_adjacent_neighbor(
			current,
			adjacent_direction,
			adjacent_custom_data
		)

		if has_required_neighbor and not occupied.has(current) and grid_manager.is_tile_walkable(current):
			var path_is_valid = not check_unit_path

			if check_unit_path:
				path_is_valid = current == unit_start_tile or not pathfinding_service.find_path(unit_start_tile, current).is_empty()

			if path_is_valid:
				return current

		# Never enqueue out-of-map or impassable tiles.
		for direction in directions:
			var neighbor: Vector2i = current + direction

			if not grid_manager.is_tile_walkable(neighbor):
				continue

			if visited.has(neighbor):
				continue

			if check_adjacent_tile and not is_valid_adjacent_neighbor(neighbor, adjacent_direction, adjacent_custom_data):
				continue

			visited[neighbor] = true
			queue.append(neighbor)

	return Vector2i(-1, -1)


# ==========================================
# ADJACENT TERRAIN VALIDATION
# ==========================================

func is_valid_adjacent_neighbor(candidate: Vector2i, adjacent_direction: Vector2i, adjacent_custom_data: StringName) -> bool:
	if not grid_manager.is_tile_walkable(candidate):
		return false

	var adjacent_tile = candidate + adjacent_direction
	return grid_manager.has_tile_custom_data(adjacent_tile, adjacent_custom_data)
