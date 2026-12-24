extends Node
class_name MovementTrafficManager


# ==========================================
# NODE REFERENCES
# ==========================================

@onready var grid_manager = get_parent()
@onready var tile_map: TileMapLayer = MapContext.get_tile_map()


# ==========================================
# MOBILE ACTOR REGISTRY
# ==========================================

var all_mobile_actors: Array[MobileActor] = []

# Physical occupancy: tile -> Array[MobileActor].
var tile_occupants: Dictionary = {}


func register_actor(actor: MobileActor) -> void:
	if not is_instance_valid(actor):
		return

	if not all_mobile_actors.has(actor):
		all_mobile_actors.append(actor)

	update_actor_occupancy(actor)


func unregister_actor(actor: MobileActor) -> void:
	if not is_instance_valid(actor):
		return

	_remove_actor_from_occupancy(actor)
	all_mobile_actors.erase(actor)

	if actor.blocked_waypoint != Vector2i(-1, -1):
		release_waypoint_block(actor.blocked_waypoint)


# ==========================================
# PHYSICAL TILE OCCUPANCY
# ==========================================

func update_actor_occupancy(actor: MobileActor) -> void:
	if not is_instance_valid(actor) or actor.is_queued_for_deletion():
		return

	var new_tile: Vector2i = tile_map.local_to_map(tile_map.to_local(actor.global_position))
	var old_tile: Vector2i = actor.occupied_tile

	if old_tile == new_tile:
		var occupants_at_tile: Array = tile_occupants.get(new_tile, [])
		if occupants_at_tile.has(actor):
			return

	if old_tile != Vector2i(-1, -1):
		_remove_actor_from_tile(old_tile, actor)

	var new_occupants: Array = tile_occupants.get(new_tile, [])
	if not new_occupants.has(actor):
		new_occupants.append(actor)

	tile_occupants[new_tile] = new_occupants
	actor.occupied_tile = new_tile


func _remove_actor_from_occupancy(actor: MobileActor) -> void:
	if actor.occupied_tile != Vector2i(-1, -1):
		_remove_actor_from_tile(actor.occupied_tile, actor)

	actor.occupied_tile = Vector2i(-1, -1)


func _remove_actor_from_tile(tile: Vector2i, actor: MobileActor) -> void:
	if not tile_occupants.has(tile):
		return

	var occupants: Array = tile_occupants[tile]
	occupants.erase(actor)

	if occupants.is_empty():
		tile_occupants.erase(tile)
	else:
		tile_occupants[tile] = occupants


func get_actor_at_tile(tile_position: Vector2i, requesting_actor: MobileActor = null) -> MobileActor:
	var occupants: Array = tile_occupants.get(tile_position, [])

	for occupant in occupants:
		if not is_instance_valid(occupant) or occupant.is_queued_for_deletion():
			continue

		if occupant != requesting_actor:
			return occupant

	return null


func is_tile_physically_occupied(tile_position: Vector2i, requesting_actor: MobileActor = null) -> bool:
	return get_actor_at_tile(tile_position, requesting_actor) != null


# ==========================================
# DESTINATION OCCUPANCY FOR PLANNING
# ==========================================

func get_occupied_tiles(actors_being_moved: Array = []) -> Dictionary:
	var occupied: Dictionary = {}

	for actor: MobileActor in all_mobile_actors:
		if not is_instance_valid(actor) or actor.is_queued_for_deletion():
			continue

		if actor in actors_being_moved:
			continue

		# Include the tile physically occupied now.
		var current_tile: Vector2i = tile_map.local_to_map(tile_map.to_local(actor.global_position))
		occupied[current_tile] = true

		# Include the tile currently held as a waypoint.
		if actor.blocked_waypoint != Vector2i(-1, -1):
			occupied[actor.blocked_waypoint] = true

		# Keep other actors' final destinations unavailable as well.
		if actor.is_moving and actor.destination_tile != Vector2i(-1, -1):
			occupied[actor.destination_tile] = true

	return occupied


# ==========================================
# CONGESTION INFORMATION FOR PATHFINDING
# ==========================================

func get_congestion_map(actors_being_moved: Array = []) -> Dictionary:
	var congestion: Dictionary = {}

	for actor: MobileActor in all_mobile_actors:
		if not is_instance_valid(actor) or actor.is_queued_for_deletion():
			continue

		if actor in actors_being_moved:
			continue

		# Physical occupancy contributes congestion.
		var current_tile: Vector2i = tile_map.local_to_map(tile_map.to_local(actor.global_position))
		congestion[current_tile] = int(congestion.get(current_tile, 0)) + 1

		# The actor's held waypoint contributes congestion too.
		var waypoint: Vector2i = actor.blocked_waypoint
		if waypoint != Vector2i(-1, -1) and waypoint != current_tile:
			congestion[waypoint] = int(congestion.get(waypoint, 0)) + 1

	return congestion


# ==========================================
# WAYPOINT BLOCKED COUNTERS
# ==========================================

const MIN_BLOCKED_COUNTER: float = 2.0
const MAX_BLOCKED_COUNTER: float = 10.0
const BLOCKED_COUNTER_GROWTH: float = 3.0

var blocked_counters: Dictionary = {}


func get_blocked_counter(tile: Vector2i) -> float:
	return float(blocked_counters.get(tile, 0.0))


func get_blocked_counters() -> Dictionary:
	# Return a snapshot so pathfinding cannot mutate the live traffic state.
	return blocked_counters.duplicate()


func mark_waypoint_blocked(tile: Vector2i) -> void:
	if not grid_manager.is_inside_map(tile):
		return

	blocked_counters[tile] = maxf(get_blocked_counter(tile), MIN_BLOCKED_COUNTER)


func update_waypoint_blocked(tile: Vector2i, delta: float) -> void:
	if not grid_manager.is_inside_map(tile):
		return

	var current_counter = get_blocked_counter(tile)
	var updated_counter = current_counter + delta * BLOCKED_COUNTER_GROWTH
	blocked_counters[tile] = clampf(
		maxf(updated_counter, MIN_BLOCKED_COUNTER),
		MIN_BLOCKED_COUNTER,
		MAX_BLOCKED_COUNTER
	)


func release_waypoint_block(tile: Vector2i) -> void:
	blocked_counters.erase(tile)


func clear_all_waypoint_blocks() -> void:
	blocked_counters.clear()
