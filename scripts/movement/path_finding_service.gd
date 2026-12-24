extends Node
class_name PathfindingService


# ==========================================
# NODE REFERENCES
# ==========================================

# PathfindingService is a child of Grid Manager, which is a child of the main scene.
@onready var tile_map: TileMapLayer = MapContext.get_tile_map()


# ==========================================
# A* CONFIGURATION
# ==========================================

var astar: AStarGrid2D = AStarGrid2D.new()

const CELL_SIZE: Vector2 = Vector2(20, 20)


# ==========================================
# FRIENDLY PATH SHARING / CONGESTION
# ==========================================

const PATH_TRAIL_BONUS: float = 0.7
const PATH_TRAIL_RADIUS: int = 1
const CONGESTION_COUNTER_PER_UNIT: int = 2
const MAX_CONGESTION_COUNTER: int = 10

var shared_path_trails: Dictionary = {}


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	setup_pathfinding()


func setup_pathfinding() -> void:
	astar.region = tile_map.get_used_rect()
	astar.cell_size = CELL_SIZE
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	astar.update()
	setup_obstacles()


func setup_obstacles() -> void:
	for x in range(astar.region.position.x, astar.region.end.x):
		for y in range(astar.region.position.y, astar.region.end.y):
			var tile_position = Vector2i(x, y)
			var tile_data = tile_map.get_cell_tile_data(tile_position)

			if tile_data == null:
				astar.set_point_solid(tile_position)
			elif bool(tile_data.get_custom_data(&"is obstacle")):
				astar.set_point_solid(tile_position)


func set_door_tile_walkable(tile: Vector2i) -> void:
	if astar.region.has_point(tile):
		astar.set_point_solid(tile, false)


func set_door_tile_blocked(tile: Vector2i) -> void:
	if astar.region.has_point(tile):
		astar.set_point_solid(tile, true)


func refresh_tile_walkability(tile: Vector2i) -> void:
	if not astar.region.has_point(tile):
		return

	var tile_data = tile_map.get_cell_tile_data(tile)
	var is_solid = tile_data == null or bool(tile_data.get_custom_data(&"is obstacle"))
	astar.set_point_solid(tile, is_solid)


# ==========================================
# BASIC PATHFINDING
# ==========================================

func is_tile_walkable(tile: Vector2i) -> bool:
	return astar.region.has_point(tile) and not astar.is_point_solid(tile)


func find_path(start_tile: Vector2i, end_tile: Vector2i) -> Array[Vector2i]:
	var empty_path: Array[Vector2i] = []

	if not is_tile_walkable(start_tile) or not is_tile_walkable(end_tile):
		return empty_path

	return astar.get_id_path(start_tile, end_tile)


# ==========================================
# FRIENDLY PATH TRAILS
# ==========================================

func clear_shared_path_trails() -> void:
	shared_path_trails.clear()


func add_shared_path_trail(path: Array[Vector2i]) -> void:
	if path.size() < 2:
		return

	# Mark a 3x3 area around every path tile, excluding the starting tile.
	for i in range(1, path.size()):
		var path_tile: Vector2i = path[i]

		for y_offset in range(-PATH_TRAIL_RADIUS, PATH_TRAIL_RADIUS + 1):
			for x_offset in range(-PATH_TRAIL_RADIUS, PATH_TRAIL_RADIUS + 1):
				var trail_tile = path_tile + Vector2i(x_offset, y_offset)

				if astar.region.has_point(trail_tile):
					shared_path_trails[trail_tile] = true


func path_requires_detour(path: Array[Vector2i]) -> bool:
	if path.size() < 2:
		return false

	var actual_distance = 0.0

	for i in range(1, path.size()):
		var difference: Vector2i = path[i] - path[i - 1]
		actual_distance += sqrt(float(difference.x * difference.x + difference.y * difference.y))

	var start: Vector2i = path[0]
	var finish: Vector2i = path[path.size() - 1]
	var dx = absi(finish.x - start.x)
	var dy = absi(finish.y - start.y)
	var direct_distance = float(maxi(dx, dy)) + (sqrt(2.0) - 1.0) * float(mini(dx, dy))

	return actual_distance > direct_distance + 0.001


func get_path_with_shared_trails(start_tile: Vector2i, end_tile: Vector2i, add_path_to_trails: bool = false, congestion_map: Dictionary = {}) -> Array[Vector2i]:
	var empty_path: Array[Vector2i] = []

	if not is_tile_walkable(start_tile) or not is_tile_walkable(end_tile):
		return empty_path

	if start_tile == end_tile:
		return [start_tile]

	var original_weights: Dictionary = {}
	var affected_tiles: Dictionary = {}

	# Combine trail tiles and currently congested tiles.
	for trail_tile in shared_path_trails.keys():
		affected_tiles[trail_tile] = true

	for congestion_tile in congestion_map.keys():
		affected_tiles[congestion_tile] = true

	# Apply temporary pathfinding weights.
	for tile_key in affected_tiles.keys():
		var tile: Vector2i = tile_key

		if not is_tile_walkable(tile):
			continue

		var original_weight: float = astar.get_point_weight_scale(tile)
		original_weights[tile] = original_weight

		var weight_multiplier: float = 1.0

		if shared_path_trails.has(tile):
			weight_multiplier *= PATH_TRAIL_BONUS

		var congestion_count = int(congestion_map.get(tile, 0))

		if congestion_count > 0:
			var blocked_counter = mini(CONGESTION_COUNTER_PER_UNIT * congestion_count, MAX_CONGESTION_COUNTER)
			weight_multiplier *= 1.0 + float(blocked_counter * blocked_counter)

		astar.set_point_weight_scale(tile, original_weight * weight_multiplier)

	# Calculate the path while temporary weights are active.
	var path: Array[Vector2i] = astar.get_id_path(start_tile, end_tile)

	# Restore weights even when no path was found.
	for tile_key in original_weights.keys():
		var tile: Vector2i = tile_key
		astar.set_point_weight_scale(tile, original_weights[tile])

	if add_path_to_trails and path_requires_detour(path):
		add_shared_path_trail(path)

	return path


# ==========================================
# OBSTACLE DETOUR PATHFINDING
# ==========================================

# Waypoint congestion is supplied as a snapshot by MovementTrafficManager.
# The service does not own or mutate live movement-traffic state.
func get_obstacle_detour_path(start_tile: Vector2i, end_tile: Vector2i, blocked_counters: Dictionary) -> Array[Vector2i]:
	var empty_path: Array[Vector2i] = []

	if not is_tile_walkable(start_tile) or not is_tile_walkable(end_tile):
		return empty_path

	if start_tile == end_tile:
		return [start_tile]

	var original_weights: Dictionary = {}

	# Prefer routes that avoid currently blocked waypoints.
	for tile_key in blocked_counters.keys():
		var tile: Vector2i = tile_key
		var blocked_count = float(blocked_counters.get(tile, 0.0))

		if blocked_count <= 0.0 or tile == start_tile:
			continue

		if not is_tile_walkable(tile):
			continue

		var original_weight = astar.get_point_weight_scale(tile)
		original_weights[tile] = original_weight

		var congestion_multiplier = 1.0 + blocked_count * blocked_count
		astar.set_point_weight_scale(tile, original_weight * congestion_multiplier)

	var detour: Array[Vector2i] = astar.get_id_path(start_tile, end_tile)

	# Restore all temporary weights.
	for tile_key in original_weights.keys():
		var tile: Vector2i = tile_key
		astar.set_point_weight_scale(tile, original_weights[tile])

	return detour


# ==========================================

# Calculates a route while treating selected tiles as temporarily blocked.
# Existing tile solidity and path weights are restored before returning.
func get_path_avoiding_tiles(
	start_tile: Vector2i,
	end_tile: Vector2i,
	avoided_tiles: Array[Vector2i],
	blocked_counters: Dictionary = {}
) -> Array[Vector2i]:
	var empty_path: Array[Vector2i] = []
	if not is_tile_walkable(start_tile) or not is_tile_walkable(end_tile):
		return empty_path

	# An avoided destination cannot be reached without crossing the blocker.
	for tile in avoided_tiles:
		if tile == end_tile:
			return empty_path

	var previous_solid_states: Dictionary = {}
	for tile in avoided_tiles:
		if tile == start_tile or not astar.region.has_point(tile):
			continue

		previous_solid_states[tile] = astar.is_point_solid(tile)
		astar.set_point_solid(tile, true)

	var path: Array[Vector2i] = get_obstacle_detour_path(start_tile, end_tile, blocked_counters)

	for tile in previous_solid_states.keys():
		astar.set_point_solid(tile, bool(previous_solid_states[tile]))

	return path
