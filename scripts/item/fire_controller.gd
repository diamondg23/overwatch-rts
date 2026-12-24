extends Node2D
class_name FireController


# ==========================================
# CONFIGURATION
# ==========================================

const EXPANSION_DURATION: float = 1.0
const DISSIPATION_DURATION: float = 1.0
const DIAGONAL_STEP_COST: float = 1.41421356237

const FIRE_DIRECTIONS = [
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
# SIGNALS
# ==========================================

signal fire_changed


# ==========================================
# FIRE DATA
# ==========================================

var unit_fire_cooldowns: Dictionary = {}
var fire_zones: Array[Dictionary] = []


# ==========================================
# NODE REFERENCES
# ==========================================

@onready var tile_map: TileMapLayer = MapContext.get_tile_map()
@onready var grid_manager = $"../Grid Manager"
@onready var unit_manager = $"../Unit Manager"
@onready var smoke_controller: SmokeController = $"../SmokeController"


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	smoke_controller.smoke_changed.connect(_on_smoke_changed)


func _on_smoke_changed() -> void:
	queue_redraw()


# ==========================================
# FIRE CREATION
# ==========================================

func create_fire_at_position(world_position: Vector2, radius: int, duration: float, damage: int, damage_interval: float) -> void:
	if radius <= 0 or duration <= 0 or damage <= 0 or damage_interval <= 0:
		return

	var center_tile = tile_map.local_to_map(tile_map.to_local(world_position))

	if grid_manager.is_tile_obstacle(center_tile):
		return

	if NetworkManager.session_active:
		if not multiplayer.is_server():
			return

		spawn_fire.rpc(center_tile, radius, duration, damage, damage_interval)
	else:
		add_fire(center_tile, radius, duration, damage, damage_interval)


@rpc("authority", "call_local", "reliable")
func spawn_fire(center_tile: Vector2i, radius: int, duration: float, damage: int, damage_interval: float) -> void:
	add_fire(center_tile, radius, duration, damage, damage_interval)


func add_fire(center_tile: Vector2i, radius: int, duration: float, damage: int, damage_interval: float) -> void:
	if grid_manager.is_tile_obstacle(center_tile):
		return

	var spread_distances = build_spread_distances(center_tile, float(radius))

	fire_zones.append({
		"center": center_tile,
		"radius": radius,
		"current_radius": 0.0,
		"spread_distances": spread_distances,
		"expansion_elapsed": 0.0,
		"time_left": duration,
		"dissipation_elapsed": 0.0,
		"damage": damage,
		"damage_interval": damage_interval,
		"damage_elapsed": 0.0,
		"covered_tile_count": get_covered_tile_count(spread_distances, 0.0)
	})

	fire_changed.emit()
	queue_redraw()


# ==========================================
# FIRE SPREAD CALCULATION
# ==========================================

func build_spread_distances(center_tile: Vector2i, max_radius: float) -> Dictionary:
	var distances: Dictionary = {}

	#if grid_manager.is_tile_obstacle(center_tile):
		#return distances

	# Dijkstra's algorithm finds the shortest route from the fire center
	# to every tile within range. Obstacle tiles cannot be crossed.
	var open_tiles: Array[Vector2i] = [center_tile]
	distances[center_tile] = 0.0

	while not open_tiles.is_empty():
		# Select the open tile with the smallest known distance.
		var closest_index = 0
		var closest_distance: float = float(distances[open_tiles[0]])

		for i in range(1, open_tiles.size()):
			var candidate_distance: float = float(distances[open_tiles[i]])

			if candidate_distance < closest_distance:
				closest_index = i
				closest_distance = candidate_distance

		var current_tile: Vector2i = open_tiles[closest_index]
		open_tiles.remove_at(closest_index)

		for direction: Vector2i in FIRE_DIRECTIONS:
			var next_tile = current_tile + direction

			if grid_manager.is_tile_obstacle(next_tile):
				continue

			var is_diagonal = direction.x != 0 and direction.y != 0

			# Do not let fire squeeze diagonally between two blocked sides.
			if is_diagonal:
				var horizontal_side = Vector2i(next_tile.x, current_tile.y)
				var vertical_side = Vector2i(current_tile.x, next_tile.y)

				if grid_manager.is_tile_obstacle(horizontal_side) or grid_manager.is_tile_obstacle(vertical_side):
					continue

			var step_cost = DIAGONAL_STEP_COST if is_diagonal else 1.0
			var next_distance = closest_distance + step_cost

			if next_distance > max_radius:
				continue

			if not distances.has(next_tile) or next_distance < float(distances[next_tile]):
				distances[next_tile] = next_distance

				if not open_tiles.has(next_tile):
					open_tiles.append(next_tile)

	return distances


# ==========================================
# FIRE DETECTION
# ==========================================

func update_unit_fire_cooldowns(delta: float) -> void:
	for unit_id in unit_fire_cooldowns.keys():
		var time_left: float = float(unit_fire_cooldowns[unit_id]) - delta

		if time_left <= 0.0:
			unit_fire_cooldowns.erase(unit_id)
		else:
			unit_fire_cooldowns[unit_id] = time_left


func is_tile_on_fire(tile: Vector2i) -> bool:
	for zone in fire_zones:
		var spread_distances: Dictionary = zone["spread_distances"]

		if not spread_distances.has(tile):
			continue

		if float(spread_distances[tile]) <= float(zone["current_radius"]):
			return true

	return false


func get_covered_tile_count(spread_distances: Dictionary, radius: float) -> int:
	var count = 0

	for tile in spread_distances:
		if float(spread_distances[tile]) <= radius:
			count += 1

	return count


# ==========================================
# FIRE DAMAGE
# ==========================================

func damage_units_in_zone(zone: Dictionary) -> void:
	var spread_distances: Dictionary = zone["spread_distances"]
	var radius: float = zone["current_radius"]
	var damage: int = zone["damage"]
	var damage_interval: float = zone["damage_interval"]

	for unit: Unit in unit_manager.all_units:
		if not is_instance_valid(unit) or unit.is_queued_for_deletion():
			continue

		var unit_tile = tile_map.local_to_map(tile_map.to_local(unit.global_position))

		if not spread_distances.has(unit_tile):
			continue

		if float(spread_distances[unit_tile]) > radius:
			continue

		var unit_id = unit.get_instance_id()

		# Don't damage this unit if another fire zone recently damaged it.
		if unit_fire_cooldowns.has(unit_id):
			continue

		unit.take_damage(damage)
		unit_fire_cooldowns[unit_id] = damage_interval


# ==========================================
# FIRE LIFETIME AND EXPANSION
# ==========================================

func _process(delta: float) -> void:
	var needs_redraw = false

	if not NetworkManager.session_active or multiplayer.is_server():
		update_unit_fire_cooldowns(delta)

	for i in range(fire_zones.size() - 1, -1, -1):
		var zone: Dictionary = fire_zones[i]
		var radius: float = zone["radius"]

		# Expand through reachable tiles. Obstacles block propagation paths.
		if zone["expansion_elapsed"] < EXPANSION_DURATION:
			zone["expansion_elapsed"] = minf(zone["expansion_elapsed"] + delta, EXPANSION_DURATION)

			var progress = zone["expansion_elapsed"] / EXPANSION_DURATION
			zone["current_radius"] = radius * progress

		# Maintain the full fire radius.
		elif zone["time_left"] > 0:
			zone["time_left"] = maxf(zone["time_left"] - delta, 0.0)

		# Dissipate from the outside inward.
		else:
			zone["dissipation_elapsed"] = minf(zone["dissipation_elapsed"] + delta, DISSIPATION_DURATION)

			var progress = zone["dissipation_elapsed"] / DISSIPATION_DURATION
			zone["current_radius"] = radius * (1.0 - progress)

			if zone["dissipation_elapsed"] >= DISSIPATION_DURATION:
				fire_zones.remove_at(i)
				needs_redraw = true
				continue

		# Only the host applies damage during multiplayer.
		if not NetworkManager.session_active or multiplayer.is_server():
			zone["damage_elapsed"] += delta

			var interval: float = zone["damage_interval"]

			while zone["damage_elapsed"] >= interval:
				zone["damage_elapsed"] -= interval
				damage_units_in_zone(zone)

		# Check whether the reachable tile coverage changed.
		var new_tile_count = get_covered_tile_count(zone["spread_distances"], zone["current_radius"])

		if new_tile_count != zone["covered_tile_count"]:
			zone["covered_tile_count"] = new_tile_count
			needs_redraw = true

		fire_zones[i] = zone

	if needs_redraw:
		fire_changed.emit()
		queue_redraw()


# ==========================================
# FIRE VISUALIZATION
# ==========================================

func _draw() -> void:
	var tile_size = Vector2(tile_map.tile_set.tile_size)
	var fire_color = Color(1.0, 0.25, 0.0, 0.35)

	for zone in fire_zones:
		var spread_distances: Dictionary = zone["spread_distances"]
		var radius: float = zone["current_radius"]

		for tile in spread_distances:
			if float(spread_distances[tile]) > radius:
				continue

			var cell_center = to_local(tile_map.to_global(tile_map.map_to_local(tile)))
			var rect = Rect2(cell_center - tile_size / 2.0, tile_size)
			var tile_color = fire_color

			# Dark red when fire overlaps smoke.
			if smoke_controller.is_tile_covered_by_smoke(tile):
				tile_color = Color(0.45, 0.02, 0.06, 0.65)

			draw_rect(rect, tile_color, true)
