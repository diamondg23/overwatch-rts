extends LivingActor
class_name MobileActor

signal vision_tile_changed(actor: MobileActor, previous_tile: Vector2i, current_tile: Vector2i)

# ==========================================
# MOVEMENT CONFIGURATION
# ==========================================

# Movement speed in pixels per second.
var speed: float = 100.0

const UNSTUCK_RETRY_TIMES = [0.0, 0.1, 0.1, 0.1, 0.1, 1.0]
const MAX_OBSTACLE_DETOUR_NODES: int = 8
const ATTACK_MOVE_BLOCKER_RETRY_INTERVAL: float = 0.5
var last_vision_tile: Vector2i = Vector2i(-1, -1)

# ==========================================
# MOVEMENT STATE
# ==========================================

var path: Array[Vector2i] = []
var destination_tile: Vector2i = Vector2i(-1, -1)
var path_index: int = 0
var is_moving: bool = false
var formation_index: int = -1

# Tile currently containing the actor's position.
var occupied_tile: Vector2i = Vector2i(-1, -1)

# Waypoint currently held by this actor.
var blocked_waypoint: Vector2i = Vector2i(-1, -1)

# Tile center this actor is physically travelling toward.
var current_step_target: Vector2i = Vector2i(-1, -1)

var waiting_deblock: float = 0.0
var next_unstuck_try: int = 0


# ==========================================
# MOVEMENT NODE REFERENCES
# ==========================================

@onready var grid_manager = get_tree().current_scene.get_node("Grid Manager")
@onready var pathfinding_service: PathfindingService = grid_manager.pathfinding_service
@onready var movement_traffic_manager: MovementTrafficManager = grid_manager.movement_traffic_manager
@onready var tilemap: TileMapLayer = grid_manager.tile_map


# ==========================================
# INITIALIZATION AND REGISTRATION
# ==========================================

func _ready() -> void:
	# Register this actor with the shared movement/occupancy system.
	movement_traffic_manager.register_actor(self)

	# Registration initializes occupied_tile. Begin holding that tile immediately.
	blocked_waypoint = occupied_tile

	if blocked_waypoint != Vector2i(-1, -1):
		movement_traffic_manager.mark_waypoint_blocked(blocked_waypoint)

	# Initialize vision tracking before enabling transform notifications.
	last_vision_tile = tilemap.local_to_map(tilemap.to_local(global_position))
	set_notify_transform(true)

# ==========================================
# VISION POSITION NOTIFICATIONS
# ==========================================

func _notification(what: int) -> void:
	if what == CanvasItem.NOTIFICATION_TRANSFORM_CHANGED:
		update_vision_tile()


func update_vision_tile() -> void:
	if not is_inside_tree() or not is_instance_valid(tilemap):
		return

	var current_tile = tilemap.local_to_map(tilemap.to_local(global_position))

	if current_tile == last_vision_tile:
		return

	var previous_tile = last_vision_tile
	last_vision_tile = current_tile

	if previous_tile != Vector2i(-1, -1):
		vision_tile_changed.emit(self, previous_tile, current_tile)

# ==========================================
# PATH FOLLOWING
# ==========================================

func get_navigation_tile() -> Vector2i:
	# While travelling, the active waypoint is the logical path start.
	if current_step_target != Vector2i(-1, -1):
		return current_step_target

	if blocked_waypoint != Vector2i(-1, -1):
		return blocked_waypoint

	if occupied_tile != Vector2i(-1, -1):
		return occupied_tile

	return tilemap.local_to_map(tilemap.to_local(global_position))


func follow_path(new_path: Array[Vector2i]) -> void:
	if new_path.is_empty():
		stop_after_current_step()
		return

	# If already between tile centers, preserve that active segment. The new
	# path is expected to start at current_step_target via get_navigation_tile().
	if current_step_target != Vector2i(-1, -1):
		if new_path[0] != current_step_target:
			push_warning("New path does not begin at the unit's active waypoint. Keeping the active step and replacing the path start.")

			var adjusted_path: Array[Vector2i] = [current_step_target]
			for i in range(1, new_path.size()):
				adjusted_path.append(new_path[i])
			path = adjusted_path
		else:
			path = new_path.duplicate()

		path_index = 0
		destination_tile = path[path.size() - 1]
		is_moving = true
		waiting_deblock = 0.0
		next_unstuck_try = 0
		return

	path = new_path.duplicate()
	destination_tile = path[path.size() - 1]
	path_index = 1
	waiting_deblock = 0.0
	next_unstuck_try = 0

	if path.size() <= 1:
		finish_movement()
		return

	is_moving = true


func stop_after_current_step() -> void:
	# Finish an already-started tile-to-tile segment, but do not start another.
	if current_step_target != Vector2i(-1, -1):
		path.clear()
		path.append(current_step_target)
		path_index = 0
		destination_tile = current_step_target
		is_moving = true
		waiting_deblock = 0.0
		next_unstuck_try = 0
		return

	# If waiting at a tile center, stop immediately and continue holding that tile.
	path.clear()
	path_index = 0
	is_moving = false
	destination_tile = blocked_waypoint
	waiting_deblock = 0.0
	next_unstuck_try = 0


func finish_movement() -> void:
	current_step_target = Vector2i(-1, -1)
	path.clear()
	path_index = 0
	is_moving = false
	destination_tile = blocked_waypoint
	waiting_deblock = 0.0
	next_unstuck_try = 0


func move_toward_current_step(delta: float) -> void:
	if current_step_target == Vector2i(-1, -1):
		return

	var movement_target = tilemap.to_global(tilemap.map_to_local(current_step_target))
	global_position = global_position.move_toward(movement_target, speed * delta)
	movement_traffic_manager.update_actor_occupancy(self)

	if global_position.distance_to(movement_target) < 1.0:
		global_position = movement_target
		movement_traffic_manager.update_actor_occupancy(self)
		current_step_target = Vector2i(-1, -1)
		path_index += 1

		if path_index >= path.size():
			finish_movement()


func get_remaining_path_from_current_tile() -> Array[Vector2i]:
	var remaining_path: Array[Vector2i] = []
	var current_tile = blocked_waypoint

	if current_tile == Vector2i(-1, -1):
		current_tile = occupied_tile

	if current_tile == Vector2i(-1, -1):
		return remaining_path

	remaining_path.append(current_tile)

	if not is_moving or path.is_empty():
		return remaining_path

	# At a waypoint center, path_index points to the next waypoint.
	for i in range(path_index, path.size()):
		if path[i] != remaining_path[remaining_path.size() - 1]:
			remaining_path.append(path[i])

	return remaining_path


func set_exchanged_path(new_path: Array[Vector2i], new_destination: Vector2i) -> void:
	path = new_path.duplicate()
	path_index = 1
	destination_tile = new_destination
	current_step_target = Vector2i(-1, -1)
	waiting_deblock = 0.0
	next_unstuck_try = 0
	is_moving = path.size() > 1

	if not is_moving:
		path.clear()
		path_index = 0
		destination_tile = blocked_waypoint


# ==========================================
# FRIENDLY TRAFFIC BEHAVIOR HOOKS
# ==========================================

# Child actors can override these when they must hold a specific position.
func should_hold_position_for_traffic() -> bool:
	return false


func can_exchange_paths_for_traffic() -> bool:
	return not should_hold_position_for_traffic()


# ==========================================
# FRIENDLY PATH EXCHANGES
# ==========================================

func bump(other: MobileActor) -> bool:
	if not is_instance_valid(other) or other == self:
		return false

	# The reference game's LivingActor.bump() only trades paths with friendly actors.
	if get_team_id() != other.get_team_id():
		return false

	if not can_exchange_paths_for_traffic() or not other.can_exchange_paths_for_traffic():
		return false

	var exchanged = trade_paths(other)
	if exchanged:
		print("Path exchange: ", name, " <-> ", other.name)

	return exchanged


func trade_paths(other: MobileActor) -> bool:
	if not is_instance_valid(other) or other == self:
		return false

	if not can_exchange_paths_for_traffic() or not other.can_exchange_paths_for_traffic():
		return false

	# Never exchange paths while either actor is physically between tile centers.
	if current_step_target != Vector2i(-1, -1) or other.current_step_target != Vector2i(-1, -1):
		return false

	var this_current_tile = blocked_waypoint
	var other_current_tile = other.blocked_waypoint

	if this_current_tile == Vector2i(-1, -1) or other_current_tile == Vector2i(-1, -1):
		return false

	# Both actors must physically occupy the waypoint they currently hold.
	if occupied_tile != this_current_tile or other.occupied_tile != other_current_tile:
		return false

	var this_remaining = get_remaining_path_from_current_tile()
	var other_remaining = other.get_remaining_path_from_current_tile()

	# The other actor must be waiting to enter this actor's current tile and
	# must have somewhere beyond that tile to travel.
	if other_remaining.size() < 3 or other_remaining[1] != this_current_tile:
		return false

	# Match the reference tradePaths() condition: a moving blocker only trades
	# when its remaining route is shorter than the waiting actor's route.
	if is_moving:
		if this_remaining.size() <= 1 or this_remaining.size() >= other_remaining.size():
			return false

	var new_this_path: Array[Vector2i] = [this_current_tile]
	for i in range(2, other_remaining.size()):
		new_this_path.append(other_remaining[i])

	var new_other_path: Array[Vector2i] = [other_current_tile]

	# Handle two actors facing each other without creating a route loop.
	var paths_cross = this_remaining.size() > 1 and this_remaining[1] == other_current_tile

	if paths_cross:
		if this_remaining.size() < 3:
			return false
		for i in range(2, this_remaining.size()):
			new_other_path.append(this_remaining[i])
	else:
		new_other_path.append(this_current_tile)
		for i in range(1, this_remaining.size()):
			new_other_path.append(this_remaining[i])

	if new_this_path.size() < 2 or new_other_path.size() < 2:
		return false

	var old_this_destination = destination_tile
	var old_other_destination = other.destination_tile

	set_exchanged_path(new_this_path, old_other_destination)
	other.set_exchanged_path(new_other_path, old_this_destination)

	return true


# ==========================================
# BLOCKED MOVEMENT RECOVERY
# ==========================================

func try_to_get_unstuck(blocked_tile: Vector2i) -> void:
	var blocking_actor = movement_traffic_manager.get_actor_at_tile(blocked_tile, self)

	# A stationary attack-move unit must keep its firing position. Followers try
	# to route around it periodically, but wait with their original path intact
	# when no alternate route exists.
	if blocking_actor != null and blocking_actor.should_hold_position_for_traffic():
		if waiting_deblock < ATTACK_MOVE_BLOCKER_RETRY_INTERVAL:
			return

		waiting_deblock = 0.0
		try_avoid_stationary_blocker(blocked_tile)
		return

	if next_unstuck_try >= UNSTUCK_RETRY_TIMES.size():
		force_stop_at_current_waypoint()
		return

	var retry_delay: float = UNSTUCK_RETRY_TIMES[next_unstuck_try]
	if waiting_deblock <= retry_delay:
		return

	next_unstuck_try += 1
	waiting_deblock = 0.0001

	# Preserve the existing path-exchange behavior for ordinary friendly blockers.
	if blocking_actor != null and blocking_actor.bump(self):
		return

	# Try a detour only near the end of the normal retry cycle.
	if next_unstuck_try >= UNSTUCK_RETRY_TIMES.size() - 1:
		if try_avoid_obstacle():
			return


func try_avoid_stationary_blocker(blocked_tile: Vector2i) -> bool:
	# The actor must be waiting at a tile center so its current segment is safe.
	if current_step_target != Vector2i(-1, -1) or path.is_empty():
		return false

	var current_path_index = path_index - 1
	if current_path_index < 0 or current_path_index >= path.size():
		return false

	var start_tile: Vector2i = path[current_path_index]
	var end_tile: Vector2i = destination_tile

	if blocked_waypoint != Vector2i(-1, -1) and blocked_waypoint != start_tile:
		return false

	if start_tile == blocked_tile or end_tile == Vector2i(-1, -1) or end_tile == blocked_tile:
		return false

	# Recalculate the entire remaining route while treating only the attacker's
	# occupied tile as temporarily impassable. Other congestion remains weighted.
	var avoided_tiles: Array[Vector2i] = [blocked_tile]
	var alternate_path = pathfinding_service.get_path_avoiding_tiles(
		start_tile,
		end_tile,
		avoided_tiles,
		movement_traffic_manager.get_blocked_counters()
	)

	if alternate_path.size() < 2 or alternate_path[0] != start_tile or alternate_path[alternate_path.size() - 1] != end_tile:
		return false

	if alternate_path[1] == blocked_tile:
		return false

	# Don't begin the detour through a different actor that is already occupying
	# or reserving the first waypoint. The unit will retry while it waits.
	var first_step: Vector2i = alternate_path[1]
	if movement_traffic_manager.get_blocked_counter(first_step) > 0.0:
		return false

	if movement_traffic_manager.is_tile_physically_occupied(first_step, self):
		return false

	# Keep the route history up to the current tile, then replace the remaining
	# route. The destination and attack-move state are preserved.
	var replacement_path: Array[Vector2i] = []
	for i in range(current_path_index + 1):
		replacement_path.append(path[i])

	for i in range(1, alternate_path.size()):
		replacement_path.append(alternate_path[i])

	path = replacement_path
	path_index = current_path_index + 1
	waiting_deblock = 0.0
	next_unstuck_try = 0

	print("Attack-move traffic detour: ", name, " routed around stationary attacker.")
	return true


func try_avoid_obstacle() -> bool:
	# Detours are only calculated while stopped at a waypoint.
	if current_step_target != Vector2i(-1, -1):
		return false

	if path.is_empty():
		return false

	# path_index points to the next waypoint, so the current held waypoint
	# is immediately before it in this forward-ordered Godot path.
	var current_path_index = path_index - 1
	if current_path_index < 0 or current_path_index >= path.size():
		return false

	var start_tile: Vector2i = path[current_path_index]

	if blocked_waypoint != Vector2i(-1, -1) and blocked_waypoint != start_tile:
		return false

	# Select a waypoint up to seven steps ahead (eight path nodes including current).
	var slice_size = mini(MAX_OBSTACLE_DETOUR_NODES, path.size() - current_path_index)
	if slice_size < 3:
		return false

	var end_path_index = current_path_index + slice_size - 1
	var end_tile: Vector2i = path[end_path_index]

	if start_tile == end_tile:
		return false

	# Recalculate this short section using current blocked-waypoint costs.
	var detour: Array[Vector2i] = pathfinding_service.get_obstacle_detour_path(
		start_tile,
		end_tile,
		movement_traffic_manager.get_blocked_counters()
	)

	if detour.size() < 2 or detour[0] != start_tile or detour[detour.size() - 1] != end_tile:
		return false

	# Only accept the detour if its first waypoint is free.
	var first_step: Vector2i = detour[1]
	if movement_traffic_manager.get_blocked_counter(first_step) > 0.0:
		return false

	if movement_traffic_manager.is_tile_physically_occupied(first_step, self):
		return false

	# Don't replace the route if A* returned the same segment.
	var same_segment = detour.size() == slice_size
	if same_segment:
		for i in range(slice_size):
			if detour[i] != path[current_path_index + i]:
				same_segment = false
				break

	if same_segment:
		return false

	# Preserve the route before the current waypoint, insert the detour,
	# then append the untouched route after the detour endpoint.
	var replacement_path: Array[Vector2i] = []

	for i in range(current_path_index + 1):
		replacement_path.append(path[i])

	for i in range(1, detour.size()):
		replacement_path.append(detour[i])

	for i in range(end_path_index + 1, path.size()):
		replacement_path.append(path[i])

	if replacement_path.size() <= current_path_index + 1:
		return false

	path = replacement_path
	path_index = current_path_index + 1
	destination_tile = path[path.size() - 1]
	waiting_deblock = 0.0
	next_unstuck_try = 0

	print("Obstacle detour: ", name, " rerouted around blockage toward ", end_tile)
	return true


func force_stop_at_current_waypoint() -> void:
	# This is only called while waiting at a tile center, never mid-step.
	if current_step_target != Vector2i(-1, -1):
		return

	path.clear()
	path_index = 0
	is_moving = false
	destination_tile = blocked_waypoint
	waiting_deblock = 0.0
	next_unstuck_try = 0


# ==========================================
# MOVEMENT UPDATE
# ==========================================

# Child classes can override this hook for actor-specific per-frame logic.
func before_movement_physics(_delta: float) -> void:
	pass


func _physics_process(delta: float) -> void:
	# Only the host controls gameplay simulation.
	if NetworkManager.session_active and not multiplayer.is_server():
		return

	# LivingActor owns shared barrier behavior.
	super._physics_process(delta)
	before_movement_physics(delta)
	update_movement(delta)


func update_movement(delta: float) -> void:
	# Keep physical occupancy (MapNode.actor in the reference game) current.
	movement_traffic_manager.update_actor_occupancy(self)

	# Keep the blocked waypoint counter alive.
	if blocked_waypoint == Vector2i(-1, -1):
		blocked_waypoint = occupied_tile
		if blocked_waypoint != Vector2i(-1, -1):
			movement_traffic_manager.mark_waypoint_blocked(blocked_waypoint)
	else:
		movement_traffic_manager.update_waypoint_blocked(blocked_waypoint, delta)

	if not is_moving:
		return

	if path.is_empty():
		finish_movement()
		return

	# Once a movement segment starts, complete it without checking occupancy again.
	if current_step_target != Vector2i(-1, -1):
		move_toward_current_step(delta)
		return

	if path_index >= path.size():
		finish_movement()
		return

	var next_tile: Vector2i = path[path_index]

	var door = grid_manager.get_door_at_tile(next_tile)
	if door != null:
		door.request_open()

		if not door.is_passable():
			waiting_deblock += delta
			return

	if not grid_manager.is_tile_walkable(next_tile):
		waiting_deblock += delta
		try_to_get_unstuck(next_tile)
		return

	# Only enter a waypoint when its blocked counter is zero and no actor physically occupies it.
	if movement_traffic_manager.get_blocked_counter(next_tile) > 0.0 or movement_traffic_manager.is_tile_physically_occupied(next_tile, self):
		waiting_deblock += delta
		try_to_get_unstuck(next_tile)
		return

	# Release the tile this actor was holding and claim its next waypoint.
	if blocked_waypoint != Vector2i(-1, -1):
		movement_traffic_manager.release_waypoint_block(blocked_waypoint)

	blocked_waypoint = next_tile
	movement_traffic_manager.mark_waypoint_blocked(blocked_waypoint)
	current_step_target = next_tile
	waiting_deblock = 0.0
	next_unstuck_try = 0

	# Start the newly claimed segment this physics frame.
	move_toward_current_step(delta)


# ==========================================
# CLEANUP AND REGISTRATION
# ==========================================

func _exit_tree() -> void:
	# MovementTrafficManager removes physical occupancy and releases the held waypoint.
	if is_instance_valid(movement_traffic_manager):
		movement_traffic_manager.unregister_actor(self)
