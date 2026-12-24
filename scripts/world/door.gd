@tool
extends Node2D
class_name Door


# ==========================================
# CONFIGURATION
# ==========================================

const ORIENTATION_VERTICAL: int = 0
const ORIENTATION_HORIZONTAL: int = 1

enum DoorState {
	CLOSED,
	OPENING,
	OPEN,
	CLOSING
}

const ANIMATION_FRAME_COUNT: int = 10 # Frames 0-9. Frame 10 duplicates frame 0.
const VERTICAL_FRAME_SIZE: Vector2i = Vector2i(20, 40)
const HORIZONTAL_FRAME_SIZE: Vector2i = Vector2i(40, 20)


# ==========================================
# EDITOR PLACEMENT AND VISUAL CONFIGURATION
# ==========================================

@export_group("Placement")
@export_enum("Vertical", "Horizontal") var orientation: int = ORIENTATION_VERTICAL:
	set(value):
		orientation = value
		_schedule_refresh()

# The top tile for vertical doors, or the left tile for horizontal doors.
@export var anchor_tile: Vector2i = Vector2i.ZERO:
	set(value):
		anchor_tile = value
		_schedule_refresh()

# Assumes the hierarchy Main/Doors/Door and Main/TileMapLayer.
@export var tile_map_path: NodePath = NodePath("../../TileMapLayer"):
	set(value):
		tile_map_path = value
		_schedule_refresh()

@export_group("Visual")
@export var sprite_sheet: Texture2D:
	set(value):
		sprite_sheet = value
		_schedule_refresh()


# ==========================================
# TIMING
# ==========================================

@export_group("Timing")
@export var opening_duration: float = 0.35
@export var closing_duration: float = 0.35
@export var close_delay: float = 0.75


# ==========================================
# STATE
# ==========================================

var door_tile: Vector2i = Vector2i(-1, -1) # Kept as the anchor tile for compatibility.
var door_tiles: Array[Vector2i] = [] # Both visual footprint cells.
var passage_tile: Vector2i = Vector2i(-1, -1) # The only cell units may enter.
var state: int = DoorState.CLOSED
var state_elapsed: float = 0.0
var close_timer: float = 0.0
var registered_with_grid: bool = false

var grid_manager: Node
var movement_traffic_manager: MovementTrafficManager

# Tracks the last snapped position so editor dragging can be converted back
# into an anchor tile after the mouse button is released.
var _last_editor_position: Vector2 = Vector2(INF, INF)


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	set_process(true)

	opening_duration = maxf(opening_duration, 0.01)
	closing_duration = maxf(closing_duration, 0.01)
	close_delay = maxf(close_delay, 0.0)

	if Engine.is_editor_hint():
		# When a door is first added or loaded in the editor, derive its anchor
		# from its current placement instead of forcing it to tile (0, 0).
		var tile_map := _get_tile_map()
		if tile_map != null:
			_update_anchor_from_world_position(tile_map, global_position)

	_refresh_layout()
	_play_state_animation()

	if Engine.is_editor_hint():
		return

	call_deferred("_register_with_grid")


func _schedule_refresh() -> void:
	if is_inside_tree():
		call_deferred("_refresh_layout")


func _refresh_layout() -> void:
	if not is_inside_tree():
		return

	var tile_map := _get_tile_map()
	if tile_map != null:
		_snap_to_tile_map(tile_map)
	elif not Engine.is_editor_hint():
		push_warning("Door %s could not find its TileMapLayer. Check tile_map_path." % name)

	_build_sprite_frames()

	if Engine.is_editor_hint():
		_last_editor_position = global_position


# ==========================================
# TILE PLACEMENT
# ==========================================

func get_footprint_tiles() -> Array[Vector2i]:
	var tiles: Array[Vector2i] = [anchor_tile]

	if orientation == ORIENTATION_VERTICAL:
		tiles.append(anchor_tile + Vector2i.DOWN)
	else:
		tiles.append(anchor_tile + Vector2i.RIGHT)

	return tiles


func get_passage_tile() -> Vector2i:
	if orientation == ORIENTATION_VERTICAL:
		# The vertical sprite opens through its bottom cell.
		return anchor_tile + Vector2i.DOWN

	# The horizontal sprite opens at the seam between its two visual cells.
	# A tile-based pathfinder cannot represent a half-cell waypoint, so use
	# the right-hand cell as the one logical passage cell.
	return anchor_tile + Vector2i.RIGHT


func _snap_to_tile_map(tile_map: TileMapLayer) -> void:
	var second_tile: Vector2i

	if orientation == ORIENTATION_VERTICAL:
		second_tile = anchor_tile + Vector2i.DOWN
	else:
		second_tile = anchor_tile + Vector2i.RIGHT

	# map_to_local returns each cell's center. Position the door halfway
	# between the two tile centers so its 20x40 or 40x20 sprite aligns exactly.
	var first_center: Vector2 = tile_map.map_to_local(anchor_tile)
	var second_center: Vector2 = tile_map.map_to_local(second_tile)
	var footprint_center: Vector2 = (first_center + second_center) * 0.5

	# Both door sprites are centered between their two visual footprint cells.
	# For horizontal doors this places the opening exactly at the seam between cells.
	global_position = tile_map.to_global(footprint_center)
	door_tile = anchor_tile
	door_tiles = get_footprint_tiles()
	passage_tile = get_passage_tile()


func _update_anchor_from_world_position(tile_map: TileMapLayer, world_position: Vector2) -> void:
	var local_position := tile_map.to_local(world_position)
	var approximate_tile := tile_map.local_to_map(local_position)
	var footprint_offset := Vector2i.DOWN if orientation == ORIENTATION_VERTICAL else Vector2i.RIGHT

	var best_anchor := approximate_tile
	var best_distance := INF

	# Search nearby cells and choose the two-cell footprint whose center is
	# closest to the position where the user dropped the door.
	for x in range(-2, 3):
		for y in range(-2, 3):
			var candidate := approximate_tile + Vector2i(x, y)
			var first_center := tile_map.map_to_local(candidate)
			var second_center := tile_map.map_to_local(candidate + footprint_offset)
			var candidate_center := (first_center + second_center) * 0.5
			var distance := local_position.distance_squared_to(candidate_center)

			if distance < best_distance:
				best_distance = distance
				best_anchor = candidate

	anchor_tile = best_anchor


func _get_tile_map() -> TileMapLayer:
	return get_node_or_null(tile_map_path) as TileMapLayer


# ==========================================
# SPRITE SHEET SETUP
# ==========================================

func _build_sprite_frames() -> void:
	var animated_sprite := get_node_or_null("AnimatedSprite2D") as AnimatedSprite2D
	if animated_sprite == null or sprite_sheet == null:
		return

	var frame_size: Vector2i = VERTICAL_FRAME_SIZE if orientation == ORIENTATION_VERTICAL else HORIZONTAL_FRAME_SIZE
	var expected_width: int = frame_size.x * 11

	if sprite_sheet.get_width() != expected_width or sprite_sheet.get_height() != frame_size.y:
		push_error(
			"Door %s has an unexpected sprite sheet size. Expected %dx%d for %s orientation." % [
				name,
				expected_width,
				frame_size.y,
				"vertical" if orientation == ORIENTATION_VERTICAL else "horizontal"
			]
		)
		return

	var frames := SpriteFrames.new()
	if frames.has_animation(&"default"):
		frames.remove_animation(&"default")

	frames.add_animation(&"closed")
	frames.set_animation_loop(&"closed", true)
	frames.add_frame(&"closed", _create_frame_texture(0, frame_size))

	frames.add_animation(&"opening")
	frames.set_animation_loop(&"opening", false)
	frames.set_animation_speed(&"opening", float(ANIMATION_FRAME_COUNT) / opening_duration)
	for frame_index in range(ANIMATION_FRAME_COUNT):
		frames.add_frame(&"opening", _create_frame_texture(frame_index, frame_size))

	frames.add_animation(&"open")
	frames.set_animation_loop(&"open", true)
	frames.add_frame(&"open", _create_frame_texture(ANIMATION_FRAME_COUNT - 1, frame_size))

	frames.add_animation(&"closing")
	frames.set_animation_loop(&"closing", false)
	frames.set_animation_speed(&"closing", float(ANIMATION_FRAME_COUNT) / closing_duration)
	for frame_index in range(ANIMATION_FRAME_COUNT - 1, -1, -1):
		frames.add_frame(&"closing", _create_frame_texture(frame_index, frame_size))

	animated_sprite.sprite_frames = frames
	animated_sprite.centered = true

	# The horizontal door's visible opening is at the seam between its two
	# footprint tiles. The logical passage is the right-hand tile, whose center
	# is half a tile (10 px) to the right of that seam. Shift only the sprite so
	# its opening lines up with the pathfinding/movement tile.
	if orientation == ORIENTATION_HORIZONTAL:
		animated_sprite.offset = Vector2(HORIZONTAL_FRAME_SIZE.x * 0.25, 0.0)
	else:
		animated_sprite.offset = Vector2.ZERO

	animated_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST


func _create_frame_texture(frame_index: int, frame_size: Vector2i) -> AtlasTexture:
	var frame_texture := AtlasTexture.new()
	frame_texture.atlas = sprite_sheet
	frame_texture.region = Rect2(
		Vector2(frame_index * frame_size.x, 0),
		Vector2(frame_size.x, frame_size.y)
	)
	return frame_texture


# ==========================================
# GRID REGISTRATION
# ==========================================

func _register_with_grid() -> void:
	var scene_root := get_tree().current_scene
	if scene_root == null:
		push_error("Door %s could not find the active scene." % name)
		return

	grid_manager = scene_root.get_node_or_null("Grid Manager")
	if not is_instance_valid(grid_manager):
		push_error("Door %s could not find Grid Manager." % name)
		return

	movement_traffic_manager = grid_manager.movement_traffic_manager
	door_tiles = get_footprint_tiles()
	passage_tile = get_passage_tile()
	door_tile = anchor_tile
	grid_manager.register_door(self, door_tiles, passage_tile)

	registered_with_grid = grid_manager.get_door_at_tile(passage_tile) == self

	if not registered_with_grid:
		push_warning("Door %s failed to register its passage tile %s (visual footprint: %s)." % [name, passage_tile, door_tiles])


# ==========================================
# PUBLIC DOOR API
# ==========================================

func is_passable() -> bool:
	return state == DoorState.OPEN


func blocks_vision() -> bool:
	return state != DoorState.OPEN


func request_open() -> void:
	if not is_authoritative():
		return

	# Every unit waiting to use the doorway keeps the close timer refreshed.
	close_timer = close_delay

	if state == DoorState.CLOSED or state == DoorState.CLOSING:
		broadcast_state(DoorState.OPENING)


# ==========================================
# DOOR STATE AND MULTIPLAYER
# ==========================================

func broadcast_state(new_state: int) -> void:
	if not is_authoritative():
		return

	if NetworkManager.session_active:
		sync_door_state.rpc(new_state)
	else:
		_set_state_local(new_state)


@rpc("authority", "call_local", "reliable")
func sync_door_state(new_state: int) -> void:
	_set_state_local(new_state)


func _set_state_local(new_state: int) -> void:
	state = new_state
	state_elapsed = 0.0

	if state == DoorState.OPEN:
		close_timer = close_delay

	_play_state_animation()


func is_authoritative() -> bool:
	return not NetworkManager.session_active or multiplayer.is_server()


# ==========================================
# STATE PROCESSING
# ==========================================

func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		_process_editor_placement()
		return

	if state == DoorState.OPENING:
		state_elapsed += delta
		if state_elapsed >= opening_duration:
			_set_state_local(DoorState.OPEN)
		return

	if state == DoorState.CLOSING:
		state_elapsed += delta
		if state_elapsed >= closing_duration:
			_set_state_local(DoorState.CLOSED)
		return

	if state != DoorState.OPEN or not is_authoritative():
		return

	# Keep the door open while any tile in its 2-tile footprint is occupied.
	for tile in door_tiles:
		if is_instance_valid(movement_traffic_manager) and movement_traffic_manager.is_tile_physically_occupied(tile):
			close_timer = close_delay
			return

	close_timer = maxf(close_timer - delta, 0.0)

	if close_timer <= 0.0:
		broadcast_state(DoorState.CLOSING)


func _process_editor_placement() -> void:
	# Let the editor finish the drag before snapping, so the door follows the
	# mouse smoothly instead of fighting the editor's transform gizmo.
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		return

	var tile_map := _get_tile_map()
	if tile_map == null:
		return

	if global_position.is_equal_approx(_last_editor_position):
		return

	_update_anchor_from_world_position(tile_map, global_position)
	_refresh_layout()

func play_sound(sound_path: String) -> void:
	if sound_path.is_empty():
		return

	if NetworkManager.session_active:
		if not multiplayer.is_server():
			return

		play_sound_rpc.rpc(sound_path)
	else:
		play_sound_local(sound_path)


@rpc("authority", "call_local", "reliable")
func play_sound_rpc(sound_path: String) -> void:
	play_sound_local(sound_path)


func play_sound_local(sound_path: String) -> void:
	var audio_stream := load(sound_path) as AudioStream
	
	if audio_stream == null:
		push_warning("Could not load audio: " + sound_path)
		return

	var audio_player := AudioStreamPlayer2D.new()
	audio_player.stream = audio_stream
	audio_player.volume_db = -10
	audio_player.finished.connect(audio_player.queue_free)
	
	add_child(audio_player)
	audio_player.play()
# ==========================================
# VISUAL ANIMATION
# ==========================================

func _play_state_animation() -> void:

	var animated_sprite := get_node_or_null("AnimatedSprite2D") as AnimatedSprite2D
	if animated_sprite == null or animated_sprite.sprite_frames == null:
		return

	var animation_name: StringName

	match state:
		DoorState.CLOSED:
			animation_name = &"closed"
		DoorState.OPENING:
			play_sound("res://audio/41_FDoorOpen_FDoorOpen.mp3")
			animation_name = &"opening"
		DoorState.OPEN:
			animation_name = &"open"
		DoorState.CLOSING:
			play_sound("res://audio/32_FDoorClose_FDoorClose.mp3")
			animation_name = &"closing"

	if animated_sprite.sprite_frames.has_animation(animation_name):
		animated_sprite.play(animation_name)


# ==========================================
# CLEANUP
# ==========================================

func _exit_tree() -> void:
	if registered_with_grid and is_instance_valid(grid_manager):
		grid_manager.unregister_door(self)
