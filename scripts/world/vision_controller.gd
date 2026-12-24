extends Node

# ==========================================
# ENEMY VISIBILITY TRACKING
# ==========================================

# Enemy units grouped by their current tile.
var enemy_units_by_tile: Dictionary = {}

# Unit instance ID -> Unit.
var tracked_enemy_units: Dictionary = {}

# Unit instance ID -> current tile.
var tracked_enemy_tiles: Dictionary = {}

var active_vision_team_id: int = -1
var enemy_visibility_initialized: bool = false

# Tiles whose visible/hidden state changed during the current update.
var visibility_changed_tiles: Dictionary = {}

# ==========================================
# VISION DATA
# ==========================================

var visible_tiles: Dictionary = {}

var previous_unit_tiles: Dictionary = {}
var unit_visible_tiles: Dictionary = {}

var previous_capture_point_tiles: Dictionary = {}
var capture_point_visible_tiles: Dictionary = {}

# Tracks how many vision sources currently reveal each tile.
var tile_vision_counts: Dictionary = {}

# Units whose shadowcasting calculations were skipped because their
# potential vision area was already completely covered by other sources.
var redundant_unit_ids: Dictionary = {}

# Cached circular offsets for vision coverage checks.
var vision_radius_offsets: Dictionary = {}


# ==========================================
# VISION CONFIGURATION
# ==========================================

const SMOKE_VISION_RADIUS: int = 2


# ==========================================
# NODE REFERENCES
# ==========================================

@onready var grid_manager = $"../Grid Manager"
@onready var unit_manager = $"../Unit Manager"
@onready var fog_overlay = $"../FogOverlay"
@onready var tile_map: TileMapLayer = MapContext.get_tile_map()
@onready var smoke_controller: SmokeController = $"../SmokeController"
@onready var capture_point_manager: CapturePointManager = MapContext.get_capture_point_manager()


# ==========================================
# UPDATE FLAGS
# ==========================================

var smoke_update_pending: bool = false

# Set when at least one tile loses its last vision source.
var vision_coverage_decreased: bool = false


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	smoke_controller.smoke_changed.connect(_on_smoke_changed)

	unit_manager.unit_registered.connect(_on_unit_registered)
	unit_manager.unit_unregistered.connect(_on_unit_unregistered)
	unit_manager.unit_tile_changed.connect(_on_unit_tile_changed)
func _on_smoke_changed() -> void:
	smoke_update_pending = true



# ==========================================
# VISION UPDATE
# ==========================================

func update_vision(units: Array[Unit], team_id: int) -> void:
	var team_changed = (
		not enemy_visibility_initialized
		or active_vision_team_id != team_id
	)

	if team_changed:
		active_vision_team_id = team_id
		rebuild_enemy_visibility_index()
		enemy_visibility_initialized = true

	visibility_changed_tiles.clear()

	if smoke_update_pending:
		smoke_update_pending = false
		vision_coverage_decreased = false
		calculate_visible_tiles(units, team_id)
	else:
		vision_coverage_decreased = false

		var visibility_changed = update_changed_units(units)

		if update_changed_capture_points(team_id):
			visibility_changed = true

		if vision_coverage_decreased:
			if refresh_redundant_unit_vision(units):
				visibility_changed = true

		if visibility_changed:
			fog_overlay.update_visible_tiles(visible_tiles)

	# Only perform a complete enemy visibility refresh when the viewing
	# team is initialized or changes.
	if team_changed:
		update_all_enemy_visibility()
	else:
		update_enemy_visibility_for_changed_tiles()

# ==========================================
# ENEMY VISIBILITY
# ==========================================

func rebuild_enemy_visibility_index() -> void:
	enemy_units_by_tile.clear()
	tracked_enemy_units.clear()
	tracked_enemy_tiles.clear()

	for unit: Unit in unit_manager.all_units:
		if is_instance_valid(unit) and not unit.is_queued_for_deletion():
			track_enemy_unit(unit)


func track_enemy_unit(unit: Unit) -> void:
	if not is_instance_valid(unit) or unit.is_queued_for_deletion():
		return

	# Friendly units are always visible.
	if unit.get_team_id() == active_vision_team_id:
		unit.show()
		return

	var tile = tile_map.local_to_map(tile_map.to_local(unit.global_position))
	track_enemy_unit_at_tile(unit, tile)


func track_enemy_unit_at_tile(unit: Unit, tile: Vector2i) -> void:
	var unit_id = unit.get_instance_id()

	tracked_enemy_units[unit_id] = unit
	tracked_enemy_tiles[unit_id] = tile

	var units_at_tile: Dictionary = enemy_units_by_tile.get(tile, {})
	units_at_tile[unit_id] = true
	enemy_units_by_tile[tile] = units_at_tile

	update_single_enemy_visibility(unit, tile)


func untrack_enemy_unit(unit: Unit) -> void:
	var unit_id = unit.get_instance_id()

	if not tracked_enemy_tiles.has(unit_id):
		tracked_enemy_units.erase(unit_id)
		return

	var previous_tile: Vector2i = tracked_enemy_tiles[unit_id]

	var units_at_tile: Dictionary = enemy_units_by_tile.get(previous_tile, {})
	units_at_tile.erase(unit_id)

	if units_at_tile.is_empty():
		enemy_units_by_tile.erase(previous_tile)
	else:
		enemy_units_by_tile[previous_tile] = units_at_tile

	tracked_enemy_units.erase(unit_id)
	tracked_enemy_tiles.erase(unit_id)


func update_single_enemy_visibility(unit: Unit, tile: Vector2i) -> void:
	if not is_instance_valid(unit) or unit.is_queued_for_deletion():
		return

	var should_be_visible = visible_tiles.has(tile)

	if unit.visible != should_be_visible:
		unit.visible = should_be_visible


func update_enemy_visibility_for_tile(tile: Vector2i) -> void:
	if not enemy_units_by_tile.has(tile):
		return

	var units_at_tile: Dictionary = enemy_units_by_tile[tile]

	for unit_id in units_at_tile:
		var unit: Unit = tracked_enemy_units.get(unit_id)

		if not is_instance_valid(unit) or unit.is_queued_for_deletion():
			continue

		update_single_enemy_visibility(unit, tile)


func update_enemy_visibility_for_changed_tiles() -> void:
	for tile in visibility_changed_tiles:
		update_enemy_visibility_for_tile(tile)


func update_all_enemy_visibility() -> void:
	# This is only called during initialization or when the viewing team changes.
	for unit_id in tracked_enemy_units:
		var unit: Unit = tracked_enemy_units[unit_id]

		if not is_instance_valid(unit) or unit.is_queued_for_deletion():
			continue

		var tile: Vector2i = tracked_enemy_tiles[unit_id]
		update_single_enemy_visibility(unit, tile)


# ==========================================
# UNIT REGISTRY EVENTS
# ==========================================

func _on_unit_registered(unit: Unit) -> void:
	if not enemy_visibility_initialized:
		return

	track_enemy_unit(unit)


func _on_unit_unregistered(unit: Unit) -> void:
	if not is_instance_valid(unit):
		return

	untrack_enemy_unit(unit)


func _on_unit_tile_changed(unit: Unit, _previous_tile: Vector2i, current_tile: Vector2i) -> void:
	if not enemy_visibility_initialized:
		return

	if not is_instance_valid(unit) or unit.is_queued_for_deletion():
		return

	# Friendly movement is handled by the normal friendly vision update.
	if unit.get_team_id() == active_vision_team_id:
		return

	# Update only this enemy's tile registration.
	untrack_enemy_unit(unit)
	track_enemy_unit_at_tile(unit, current_tile)
# ==========================================
# INDIVIDUAL UNIT UPDATES
# ==========================================

func update_changed_units(units: Array[Unit]) -> bool:
	var current_unit_ids: Dictionary = {}
	var changed_units: Array[Unit] = []
	var visibility_changed: bool = false

	# First pass: identify every changed unit and remove its old contribution.
	# Doing this before recalculating prevents moving units from covering
	# themselves with their own previous vision.
	for unit in units:
		if not is_instance_valid(unit) or unit.is_queued_for_deletion():
			continue

		var tile = tile_map.local_to_map(tile_map.to_local(unit.global_position))
		var unit_id = unit.get_instance_id()
		var state = Vector3i(tile.x, tile.y, unit.vision_radius)

		current_unit_ids[unit_id] = true

		if not previous_unit_tiles.has(unit_id) or previous_unit_tiles[unit_id] != state:
			var old_tiles: Dictionary = unit_visible_tiles.get(unit_id, {})

			if replace_vision_contribution(old_tiles, {}):
				visibility_changed = true

			unit_visible_tiles.erase(unit_id)
			redundant_unit_ids.erase(unit_id)

			previous_unit_tiles[unit_id] = state
			changed_units.append(unit)

	# Remove units that no longer exist.
	for unit_id in previous_unit_tiles.keys():
		if not current_unit_ids.has(unit_id):
			var old_tiles: Dictionary = unit_visible_tiles.get(unit_id, {})

			if replace_vision_contribution(old_tiles, {}):
				visibility_changed = true

			previous_unit_tiles.erase(unit_id)
			unit_visible_tiles.erase(unit_id)
			redundant_unit_ids.erase(unit_id)

	# Second pass: calculate new vision or skip redundant sources.
	for unit in changed_units:
		var unit_id = unit.get_instance_id()

		if can_skip_unit_vision(unit):
			unit_visible_tiles[unit_id] = {}
			redundant_unit_ids[unit_id] = true
			continue

		var new_tiles = calculate_unit_vision(unit)

		unit_visible_tiles[unit_id] = new_tiles

		if replace_vision_contribution({}, new_tiles):
			visibility_changed = true

	return visibility_changed


# ==========================================
# CAPTURE POINT UPDATES
# ==========================================

func update_changed_capture_points(team_id: int) -> bool:
	var current_point_ids: Dictionary = {}
	var visibility_changed: bool = false

	for point in capture_point_manager.get_team_capture_points(team_id):
		if not is_instance_valid(point) or not point.grants_vision:
			continue

		var tile = tile_map.local_to_map(tile_map.to_local(point.global_position))
		var point_id = point.get_instance_id()
		var state = Vector3i(tile.x, tile.y, point.vision_radius)

		current_point_ids[point_id] = true

		if not previous_capture_point_tiles.has(point_id) or previous_capture_point_tiles[point_id] != state:
			var old_tiles: Dictionary = capture_point_visible_tiles.get(point_id, {})

			var new_tiles = calculate_vision_from_position(
				point.global_position,
				point.vision_radius
			)

			capture_point_visible_tiles[point_id] = new_tiles
			previous_capture_point_tiles[point_id] = state

			if replace_vision_contribution(old_tiles, new_tiles):
				visibility_changed = true

	# Remove capture points that no longer belong to this team
	# or no longer grant vision.
	for point_id in previous_capture_point_tiles.keys():
		if not current_point_ids.has(point_id):
			var old_tiles: Dictionary = capture_point_visible_tiles.get(point_id, {})

			if replace_vision_contribution(old_tiles, {}):
				visibility_changed = true

			previous_capture_point_tiles.erase(point_id)
			capture_point_visible_tiles.erase(point_id)

	return visibility_changed


# ==========================================
# REDUNDANT VISION DETECTION
# ==========================================

func can_skip_unit_vision(unit: Unit) -> bool:
	var check_start_usec = Time.get_ticks_usec()

	if not is_instance_valid(unit) or unit.is_queued_for_deletion():
		return false

	var center = tile_map.local_to_map(tile_map.to_local(unit.global_position))
	var radius = unit.vision_radius

	# Vision sources inside smoke have reduced vision.
	if smoke_controller.is_tile_obscured(center):
		radius = mini(radius, SMOKE_VISION_RADIUS)

	var checked_tiles: int = 0

	# Every potentially visible tile must already be visible.
	for offset: Vector2i in get_vision_radius_offsets(radius):
		var tile = center + offset

		if not grid_manager.is_inside_map(tile):
			continue

		checked_tiles += 1

		if not visible_tiles.has(tile):
			return false

	var can_skip = checked_tiles > 0

	return can_skip



func get_vision_radius_offsets(radius: int) -> Array[Vector2i]:
	if vision_radius_offsets.has(radius):
		return vision_radius_offsets[radius]

	var offsets: Array[Vector2i] = []

	for y in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			# Keep the vision radius circular.
			if x * x + y * y <= radius * radius:
				offsets.append(Vector2i(x, y))

	vision_radius_offsets[radius] = offsets
	return offsets


# ==========================================
# REDUNDANT UNIT REACTIVATION
# ==========================================

func refresh_redundant_unit_vision(units: Array[Unit]) -> bool:
	var units_by_id: Dictionary = {}
	var visibility_changed: bool = false

	# Create a lookup for currently existing friendly units.
	for unit in units:
		if not is_instance_valid(unit) or unit.is_queued_for_deletion():
			continue

		units_by_id[unit.get_instance_id()] = unit

	# Check every previously skipped unit.
	for unit_id in redundant_unit_ids.keys():
		if not units_by_id.has(unit_id):
			redundant_unit_ids.erase(unit_id)
			continue

		var unit: Unit = units_by_id[unit_id]

		# Its vision is still completely covered by other sources.
		if can_skip_unit_vision(unit):
			continue

		# Some of its potential vision is no longer covered.
		# Calculate its actual vision again.
		var new_tiles = calculate_unit_vision(unit)

		unit_visible_tiles[unit_id] = new_tiles
		redundant_unit_ids.erase(unit_id)

		if replace_vision_contribution({}, new_tiles):
			visibility_changed = true

	return visibility_changed


# ==========================================
# INCREMENTAL VISION CONTRIBUTIONS
# ==========================================

func replace_vision_contribution(old_tiles: Dictionary, new_tiles: Dictionary) -> bool:
	var visibility_changed: bool = false

	# Remove tiles that the old vision source could see but the new one cannot.
	for tile in old_tiles:
		if new_tiles.has(tile):
			continue

		var count: int = int(tile_vision_counts.get(tile, 0))

		if count <= 1:
			tile_vision_counts.erase(tile)

			if visible_tiles.has(tile):
				visible_tiles.erase(tile)
				visibility_changed_tiles[tile] = true
				visibility_changed = true

			# A previously visible tile has lost its last vision source.
			vision_coverage_decreased = true
		else:
			tile_vision_counts[tile] = count - 1

	# Add tiles that the new vision source can see but the old one could not.
	for tile in new_tiles:
		if old_tiles.has(tile):
			continue

		var count: int = int(tile_vision_counts.get(tile, 0))

		tile_vision_counts[tile] = count + 1

		if count == 0:
			visible_tiles[tile] = true
			visibility_changed = true
			visibility_changed_tiles[tile] = true

	return visibility_changed


func add_vision_contribution(source_tiles: Dictionary) -> void:
	for tile in source_tiles:
		var count: int = int(tile_vision_counts.get(tile, 0))

		tile_vision_counts[tile] = count + 1
		visible_tiles[tile] = true


# ==========================================
# INDIVIDUAL UNIT VISION
# ==========================================

func calculate_unit_vision(unit: Unit) -> Dictionary:
	if not is_instance_valid(unit) or unit.is_queued_for_deletion():
		return {}

	return calculate_vision_from_position(unit.global_position, unit.vision_radius)

func calculate_vision_from_position(world_position: Vector2, vision_radius: int) -> Dictionary:
	var shadowcast_start_usec = Time.get_ticks_usec()
	var unit_tiles: Dictionary = {}

	var center = tile_map.local_to_map(tile_map.to_local(world_position))
	var radius = vision_radius

	# Vision sources inside smoke have reduced vision.
	var observer_in_smoke = smoke_controller.is_tile_obscured(center)

	if observer_in_smoke:
		radius = mini(radius, SMOKE_VISION_RADIUS)

	unit_tiles[center] = true

	for quadrant in range(4):
		scan_quadrant(
			center,
			1,
			-1.0,
			1.0,
			quadrant,
			radius,
			observer_in_smoke,
			unit_tiles
		)
	return unit_tiles


# ==========================================
# SYMMETRIC SHADOWCASTING
# ==========================================

func scan_quadrant(
	origin: Vector2i,
	depth: int,
	start_slope: float,
	end_slope: float,
	quadrant: int,
	radius: int,
	observer_in_smoke: bool,
	unit_tiles: Dictionary
) -> void:

	if depth > radius:
		return

	# Determine which columns belong to this row.
	var min_col = round_ties_up(depth * start_slope)
	var max_col = round_ties_down(depth * end_slope)

	var previous_exists = false
	var previous_is_wall = false

	for col in range(min_col, max_col + 1):

		# Convert quadrant coordinates into map coordinates.
		var tile = transform_quadrant(origin, depth, col, quadrant)

		var dx = tile.x - origin.x
		var dy = tile.y - origin.y

		var inside_map = grid_manager.is_inside_map(tile)

		# Ask GridManager whether terrain blocks vision.
		var terrain_is_wall = grid_manager.is_tile_opaque(tile)

		# Smoke blocks vision for observers outside smoke.
				# Smoke blocks vision for observers outside smoke.
		var tile_has_smoke = false

		if not observer_in_smoke:
			tile_has_smoke = smoke_controller.is_tile_vision_blocking(tile)

		# Interior smoke is hidden, but its outer edge remains visible.
		var smoke_hides_tile = (
			not observer_in_smoke
			and smoke_controller.is_tile_obscured(tile)
		)

		var is_wall = terrain_is_wall or tile_has_smoke

		# Determine whether the tile is visible.
		var within_radius = dx * dx + dy * dy <= radius * radius

		if inside_map and within_radius and not smoke_hides_tile:

			# Terrain walls and smoke-covered tiles are visible obstacles.
			# They block vision from continuing behind them.
			if terrain_is_wall or tile_has_smoke or is_symmetric(depth, col, start_slope, end_slope):
				unit_tiles[tile] = true

		# Determine whether the previous tile was a wall.
		if previous_exists:

			# Transition from wall to floor.
			# Adjust the starting slope.
			if previous_is_wall and not is_wall:
				start_slope = get_tile_slope(depth, col)

			# Transition from floor to wall.
			# The wall creates a shadow in the next row.
			elif not previous_is_wall and is_wall:
				scan_quadrant(
					origin,
					depth + 1,
					start_slope,
					get_tile_slope(depth, col),
					quadrant,
					radius,
					observer_in_smoke,
					unit_tiles
				)

		previous_is_wall = is_wall
		previous_exists = true

	# Continue scanning the next row if the final tile was floor.
	if previous_exists and not previous_is_wall:
		scan_quadrant(
			origin,
			depth + 1,
			start_slope,
			end_slope,
			quadrant,
			radius,
			observer_in_smoke,
			unit_tiles
		)


# ==========================================
# SHADOWCASTING HELPERS
# ==========================================

func transform_quadrant(origin: Vector2i, depth: int, col: int, quadrant: int) -> Vector2i:
	match quadrant:
		0:
			return Vector2i(origin.x + col, origin.y - depth)

		1:
			return Vector2i(origin.x + depth, origin.y + col)

		2:
			return Vector2i(origin.x + col, origin.y + depth)

		3:
			return Vector2i(origin.x - depth, origin.y + col)

	return origin


func is_symmetric(depth: int, col: int, start_slope: float, end_slope: float) -> bool:
	return col >= depth * start_slope and col <= depth * end_slope


func get_tile_slope(depth: int, col: int) -> float:
	return (2.0 * col - 1.0) / (2.0 * depth)


func round_ties_up(value: float) -> int:
	return floori(value + 0.5)


func round_ties_down(value: float) -> int:
	return ceili(value - 0.5)


# ==========================================
# FULL VISION RECALCULATION
# ==========================================

func calculate_visible_tiles(units: Array[Unit], team_id: int) -> void:
	for tile in visible_tiles:
		visibility_changed_tiles[tile] = true
	previous_unit_tiles.clear()
	unit_visible_tiles.clear()

	previous_capture_point_tiles.clear()
	capture_point_visible_tiles.clear()

	visible_tiles.clear()
	tile_vision_counts.clear()
	redundant_unit_ids.clear()

	# Capture points contribute vision first.
	# Units can potentially skip their calculations if capture points
	# already cover their entire vision areas.
	for point in capture_point_manager.get_team_capture_points(team_id):
		if not is_instance_valid(point) or not point.grants_vision:
			continue

		var tile = tile_map.local_to_map(tile_map.to_local(point.global_position))
		var point_id = point.get_instance_id()

		previous_capture_point_tiles[point_id] = Vector3i(tile.x, tile.y, point.vision_radius)

		var point_tiles = calculate_vision_from_position(
			point.global_position,
			point.vision_radius
		)

		capture_point_visible_tiles[point_id] = point_tiles
		add_vision_contribution(point_tiles)

	# Recalculate friendly units, skipping redundant vision sources when safe.
	for unit in units:
		if not is_instance_valid(unit) or unit.is_queued_for_deletion():
			continue

		var tile = tile_map.local_to_map(tile_map.to_local(unit.global_position))
		var unit_id = unit.get_instance_id()

		previous_unit_tiles[unit_id] = Vector3i(tile.x, tile.y, unit.vision_radius)

		if can_skip_unit_vision(unit):
			unit_visible_tiles[unit_id] = {}
			redundant_unit_ids[unit_id] = true
			continue

		var unit_tiles = calculate_unit_vision(unit)

		unit_visible_tiles[unit_id] = unit_tiles
		add_vision_contribution(unit_tiles)

	for tile in visible_tiles:
		visibility_changed_tiles[tile] = true
	fog_overlay.update_visible_tiles(visible_tiles)


# ==========================================
# COMPLETE VISION REBUILD
# ==========================================

func rebuild_visible_tiles() -> void:
	visible_tiles.clear()
	tile_vision_counts.clear()

	for unit_id in unit_visible_tiles:
		add_vision_contribution(unit_visible_tiles[unit_id])

	for point_id in capture_point_visible_tiles:
		add_vision_contribution(capture_point_visible_tiles[point_id])

	fog_overlay.update_visible_tiles(visible_tiles)
