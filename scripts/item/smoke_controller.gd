
extends Node2D
class_name SmokeController


# ==========================================
# CONFIGURATION
# ==========================================

const EXPANSION_DURATION: float = 1.0
const DISSIPATION_DURATION: float = 1.0


# ==========================================
# SIGNALS
# ==========================================

signal smoke_changed


# ==========================================
# SMOKE DATA
# ==========================================

var smoke_zones: Array[Dictionary] = []


# ==========================================
# NODE REFERENCES
# ==========================================

@onready var tile_map: TileMapLayer = MapContext.get_tile_map()
@onready var fire_controller: FireController = $"../FireController"


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	fire_controller.fire_changed.connect(_on_fire_changed)


func _on_fire_changed() -> void:
	queue_redraw()


# ==========================================
# SMOKE CREATION
# ==========================================

func create_smoke_at_position(world_position: Vector2, radius: int, duration: float) -> void:
	if radius <= 0 or duration <= 0:
		return

	var center_tile = tile_map.local_to_map(tile_map.to_local(world_position))

	if NetworkManager.session_active:
		if not multiplayer.is_server():
			return

		spawn_smoke.rpc(center_tile, radius, duration)
	else:
		add_smoke(center_tile, radius, duration)


@rpc("authority", "call_local", "reliable")
func spawn_smoke(center_tile: Vector2i, radius: int, duration: float) -> void:
	add_smoke(center_tile, radius, duration)


func add_smoke(center_tile: Vector2i, radius: int, duration: float) -> void:
	smoke_zones.append({
		"center": center_tile,
		"radius": radius,
		"current_radius": 0.0,
		"expansion_elapsed": 0.0,
		"dissipation_elapsed": 0.0,
		"time_left": duration,
		"covered_tile_count": 1
	})

	smoke_changed.emit()
	queue_redraw()


# ==========================================
# SMOKE DETECTION
# ==========================================
# ==========================================
# SMOKE VISION DETECTION
# ==========================================

func is_tile_obscured(tile: Vector2i) -> bool:
	# Interior smoke tiles are obscured.
	# Outer-edge tiles remain visible.
	if not is_tile_covered_by_smoke(tile):
		return false

	var directions: Array[Vector2i] = [
		Vector2i.UP,
		Vector2i.DOWN,
		Vector2i.LEFT,
		Vector2i.RIGHT
	]

	for direction in directions:
		if not is_tile_covered_by_smoke(tile + direction):
			return false

	return true


func is_tile_smoke_edge(tile: Vector2i) -> bool:
	return is_tile_covered_by_smoke(tile) and not is_tile_obscured(tile)


func is_tile_vision_blocking(tile: Vector2i) -> bool:
	# Every smoke-covered tile blocks vision, including the visible outer edge.
	return is_tile_covered_by_smoke(tile)

func is_tile_covered_by_smoke(tile: Vector2i) -> bool:
	for zone in smoke_zones:
		var center: Vector2i = zone["center"]
		var radius: float = zone["current_radius"]

		var dx = tile.x - center.x
		var dy = tile.y - center.y

		if dx * dx + dy * dy <= radius * radius:
			return true

	return false


func get_covered_tile_count(radius: float) -> int:
	var tile_radius = ceili(radius)
	var count = 0

	for x in range(-tile_radius, tile_radius + 1):
		for y in range(-tile_radius, tile_radius + 1):
			if x * x + y * y <= radius * radius:
				count += 1

	return count


# ==========================================
# SMOKE LIFETIME AND EXPANSION
# ==========================================

func _process(delta: float) -> void:
	var needs_redraw = false
	var vision_changed = false

	for i in range(smoke_zones.size() - 1, -1, -1):
		var zone: Dictionary = smoke_zones[i]
		var radius: float = float(zone["radius"])

		# Expand from the center.
		if zone["expansion_elapsed"] < EXPANSION_DURATION:
			zone["expansion_elapsed"] = minf(
				zone["expansion_elapsed"] + delta,
				EXPANSION_DURATION
			)

			var progress = zone["expansion_elapsed"] / EXPANSION_DURATION
			zone["current_radius"] = radius * progress

		# Keep the smoke at full size.
		elif zone["time_left"] > 0.0:
			zone["time_left"] = maxf(zone["time_left"] - delta, 0.0)

		# Dissipate from the outside toward the center.
		else:
			zone["dissipation_elapsed"] = minf(
				zone["dissipation_elapsed"] + delta,
				DISSIPATION_DURATION
			)

			var progress = zone["dissipation_elapsed"] / DISSIPATION_DURATION
			zone["current_radius"] = radius * (1.0 - progress)

			if zone["dissipation_elapsed"] >= DISSIPATION_DURATION:
				smoke_zones.remove_at(i)
				needs_redraw = true
				vision_changed = true
				continue

		var new_tile_count = get_covered_tile_count(zone["current_radius"])

		if new_tile_count != zone["covered_tile_count"]:
			zone["covered_tile_count"] = new_tile_count
			needs_redraw = true
			vision_changed = true

		smoke_zones[i] = zone

	# Notify vision and fire systems when smoke coverage changes.
	if vision_changed:
		smoke_changed.emit()

	if needs_redraw:
		queue_redraw()


# ==========================================
# SMOKE VISUALIZATION
# ==========================================

func _draw() -> void:
	var tile_size = Vector2(tile_map.tile_set.tile_size)
	var smoke_color = Color(0.55, 0.58, 0.62, 0.45)

	for zone in smoke_zones:
		var center: Vector2i = zone["center"]
		var radius: float = zone["current_radius"]

		var tile_radius = ceili(radius)

		for x in range(center.x - tile_radius, center.x + tile_radius + 1):
			for y in range(center.y - tile_radius, center.y + tile_radius + 1):
				var tile = Vector2i(x, y)

				if tile_map.get_cell_source_id(tile) == -1:
					continue

				var dx = x - center.x
				var dy = y - center.y

				if dx * dx + dy * dy > radius * radius:
					continue

				# Don't draw gray smoke where fire is present.
				if fire_controller.is_tile_on_fire(tile):
					continue

				var cell_center = to_local(tile_map.to_global(tile_map.map_to_local(tile)))
				var rect = Rect2(cell_center - tile_size / 2.0, tile_size)

				draw_rect(rect, smoke_color, true)
