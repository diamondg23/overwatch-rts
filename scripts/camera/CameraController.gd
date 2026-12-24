
extends Camera2D
class_name CameraController


# ==========================================
# CAMERA SETTINGS
# ==========================================

@export var scroll_speed: float = 700.0
@export var edge_margin: float = 30.0
const MIN_ZOOM: float = 1.0
const MAX_ZOOM: float = 2.0
const ZOOM_STEP: float = 0.1

# ==========================================
# NODE REFERENCES
# ==========================================

@onready var tile_map: TileMapLayer = MapContext.get_tile_map()


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	make_current()
	setup_camera_limits()
	global_position = clamp_camera_position(global_position)


# ==========================================
# CAMERA MOVEMENT
# ==========================================

func _process(delta: float) -> void:
	var direction = Vector2.ZERO

	# Keyboard movement takes priority.
	var keyboard_direction = Input.get_vector(
		"camera_left",
		"camera_right",
		"camera_up",
		"camera_down"
	)

	if keyboard_direction != Vector2.ZERO:
		direction = keyboard_direction

	else:
		# Mouse edge scrolling.
		var mouse_position = get_viewport().get_mouse_position()
		var viewport_size = get_viewport_rect().size

		if mouse_position.x <= edge_margin:
			direction.x -= 1
		elif mouse_position.x >= viewport_size.x - edge_margin:
			direction.x += 1

		if mouse_position.y <= edge_margin:
			direction.y -= 1
		elif mouse_position.y >= viewport_size.y - edge_margin:
			direction.y += 1

	# Normalize movement.
	if direction != Vector2.ZERO:
		direction = direction.normalized()

		var next_position = global_position + direction * scroll_speed * delta
		global_position = clamp_camera_position(next_position)


# ==========================================
# CAMERA BOUNDARIES
# ==========================================

func clamp_camera_position(target_position: Vector2) -> Vector2:
	var half_view_size = get_viewport_rect().size / (zoom * 2.0)

	var min_x = limit_left + half_view_size.x
	var max_x = limit_right - half_view_size.x

	var min_y = limit_top + half_view_size.y
	var max_y = limit_bottom - half_view_size.y

	# Handle maps smaller than the viewport.
	if min_x > max_x:
		min_x = (limit_left + limit_right) / 2.0
		max_x = min_x

	if min_y > max_y:
		min_y = (limit_top + limit_bottom) / 2.0
		max_y = min_y

	return Vector2(
		clampf(target_position.x, min_x, max_x),
		clampf(target_position.y, min_y, max_y)
	)


func setup_camera_limits() -> void:
	var used_rect = tile_map.get_used_rect()

	if used_rect.size == Vector2i.ZERO:
		push_warning("TileMapLayer has no used cells!")
		return

	var half_tile_size = Vector2(tile_map.tile_set.tile_size) / 2.0

	var top_left = tile_map.to_global(
		tile_map.map_to_local(used_rect.position) - half_tile_size
	)

	var bottom_right = tile_map.to_global(
		tile_map.map_to_local(used_rect.end) - half_tile_size
	)

	limit_left = floori(top_left.x)
	limit_top = floori(top_left.y)
	limit_right = ceili(bottom_right.x)
	limit_bottom = ceili(bottom_right.y)

	limit_enabled = true
func _unhandled_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or not event.pressed:
		return

	var new_zoom = zoom.x

	match event.button_index:
		MOUSE_BUTTON_WHEEL_UP:
			new_zoom += ZOOM_STEP

		MOUSE_BUTTON_WHEEL_DOWN:
			new_zoom -= ZOOM_STEP

		_:
			return

	new_zoom = clampf(new_zoom, MIN_ZOOM, MAX_ZOOM)

	zoom = Vector2(new_zoom, new_zoom)

	global_position = clamp_camera_position(global_position)
