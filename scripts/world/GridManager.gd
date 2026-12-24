extends Node


# ==========================================
# NODE REFERENCES
# ==========================================

@onready var tile_map: TileMapLayer = MapContext.get_tile_map()
@onready var smoke_controller: SmokeController = $"../SmokeController"
@onready var pathfinding_service: PathfindingService = $PathFindingService
@onready var movement_traffic_manager: MovementTrafficManager = $MovementTrafficManager
@onready var destination_finder: DestinationFinder = $DestinationFinder


# The single tile that units can pass through maps to its Door instance.
var doors_by_tile: Dictionary = {}

# The other half of each door's visual footprint is always blocked.
var blocked_door_tiles: Dictionary = {}


# ==========================================
# GRID DIRECTIONS
# ==========================================

const CARDINAL_DIRECTIONS = [
	Vector2i(0, -1),
	Vector2i(0, 1),
	Vector2i(-1, 0),
	Vector2i(1, 0)
]

const ALL_DIRECTIONS = [
	Vector2i(0, -1),
	Vector2i(0, 1),
	Vector2i(-1, 0),
	Vector2i(1, 0),
	Vector2i(1, 1),
	Vector2i(1, -1),
	Vector2i(-1, 1),
	Vector2i(-1, -1)
]


# ==========================================
# STATIC MAP INFORMATION
# ==========================================

func is_inside_map(tile: Vector2i) -> bool:
	return tile_map.get_used_rect().has_point(tile)


func has_tile_custom_data(tile: Vector2i, custom_data: StringName) -> bool:
	if not is_inside_map(tile):
		return false

	var tile_data: TileData = tile_map.get_cell_tile_data(tile)
	return tile_data != null and bool(tile_data.get_custom_data(custom_data))


func is_tile_defensible(tile: Vector2i) -> bool:
	return has_tile_custom_data(tile, &"is defensible")


# ==========================================
# DOOR REGISTRATION
# ==========================================

func get_door_at_tile(tile: Vector2i):
	var door = doors_by_tile.get(tile)

	if is_instance_valid(door) and not door.is_queued_for_deletion():
		return door

	return null


func register_door(door: Node2D, footprint_tiles: Array[Vector2i], passage_tile: Vector2i) -> void:
	if footprint_tiles.is_empty() or not footprint_tiles.has(passage_tile):
		push_warning("Door %s has an invalid visual footprint or passage tile." % door.name)
		return

	# Validate both visual cells before changing the grid.
	for tile in footprint_tiles:
		if not is_inside_map(tile):
			push_warning("Door %s has a footprint tile outside the map at %s." % [door.name, tile])
			return

		var existing_passage_door = get_door_at_tile(tile)
		var existing_blocking_door = blocked_door_tiles.get(tile)

		if existing_passage_door != null and existing_passage_door != door:
			push_warning("Door %s overlaps another door at tile %s." % [door.name, tile])
			return

		if is_instance_valid(existing_blocking_door) and existing_blocking_door != door:
			push_warning("Door %s overlaps another door at tile %s." % [door.name, tile])
			return

	# Register exactly one traversable passage cell. The other visual cell
	# remains blocked even if its underlying TileMap cell is normally walkable.
	for tile in footprint_tiles:
		if tile == passage_tile:
			doors_by_tile[tile] = door
			pathfinding_service.set_door_tile_walkable(tile)
		else:
			blocked_door_tiles[tile] = door
			pathfinding_service.set_door_tile_blocked(tile)

	print("Registered door ", door.name, ". Passage: ", passage_tile, ", blocked footprint: ", footprint_tiles)


func unregister_door(door: Node2D) -> void:
	var tiles_to_remove: Array[Vector2i] = []

	for tile in doors_by_tile.keys():
		if doors_by_tile[tile] == door:
			tiles_to_remove.append(tile)

	for tile in blocked_door_tiles.keys():
		if blocked_door_tiles[tile] == door:
			tiles_to_remove.append(tile)

	for tile in tiles_to_remove:
		doors_by_tile.erase(tile)
		blocked_door_tiles.erase(tile)
		pathfinding_service.refresh_tile_walkability(tile)


# ==========================================
# WALKABILITY AND VISIBILITY
# ==========================================

func is_tile_obstacle(tile: Vector2i) -> bool:
	if not is_inside_map(tile):
		return true

	if blocked_door_tiles.has(tile):
		return true

	var door = get_door_at_tile(tile)
	if door != null:
		return not door.is_passable()

	var tile_data: TileData = tile_map.get_cell_tile_data(tile)
	return tile_data == null or bool(tile_data.get_custom_data(&"is obstacle"))


func is_tile_walkable(tile: Vector2i) -> bool:
	if not is_inside_map(tile):
		return false

	if blocked_door_tiles.has(tile):
		return false

	# The one passage cell remains routable while closed; MobileActor waits for it to open.
	if get_door_at_tile(tile) != null:
		return true

	return not is_tile_obstacle(tile)


func is_tile_opaque(tile: Vector2i) -> bool:
	if not is_inside_map(tile):
		return true

	if blocked_door_tiles.has(tile):
		return true

	var door = get_door_at_tile(tile)
	if door != null:
		return door.blocks_vision()

	var tile_data: TileData = tile_map.get_cell_tile_data(tile)
	return tile_data == null or bool(tile_data.get_custom_data(&"is opaque"))


# ==========================================
# LINE OF SIGHT
# ==========================================

func has_line_of_sight(start_tile: Vector2i, end_tile: Vector2i) -> bool:
	var source_in_smoke = smoke_controller.is_tile_obscured(start_tile)

	# Units inside smoke can only see 2 tiles away.
	if source_in_smoke:
		var smoke_dx = end_tile.x - start_tile.x
		var smoke_dy = end_tile.y - start_tile.y

		if smoke_dx * smoke_dx + smoke_dy * smoke_dy > 4:
			return false

	# Units outside smoke cannot see targets inside it.
	elif smoke_controller.is_tile_obscured(end_tile):
		return false

	var x = start_tile.x
	var y = start_tile.y

	var dx = abs(end_tile.x - start_tile.x)
	var sx = 1 if start_tile.x < end_tile.x else -1

	var dy = -abs(end_tile.y - start_tile.y)
	var sy = 1 if start_tile.y < end_tile.y else -1

	var error = dx + dy

	while true:
		var current = Vector2i(x, y)

		if current != start_tile and current != end_tile:
			if not source_in_smoke and smoke_controller.is_tile_obscured(current):
				return false

			if is_tile_opaque(current):
				return false

		if current == end_tile:
			break

		var double_error = 2 * error

		if double_error >= dy:
			error += dy
			x += sx

		if double_error <= dx:
			error += dx
			y += sy

	return true
