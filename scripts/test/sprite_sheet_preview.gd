extends Node2D

# ==========================================
# CONFIGURATION
# ==========================================

const DIRECTIONS: int = 4
const FRAMES_PER_ANIMATION: int = 4
const ANIMATION_COUNT: int = 5
const FRAME_DURATION: float = 0.2


# ==========================================
# PREVIEW STATE
# ==========================================

var current_direction: int = 0
var current_animation: int = 0
var current_frame: int = 0

var frame_timer: float = 0.0
var is_playing: bool = true


# ==========================================
# NODE REFERENCES
# ==========================================

@onready var preview_sprite: Sprite2D = $PreviewSprite
@onready var instructions: Label = $CanvasLayer/Instructions


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	preview_sprite.hframes = 4
	preview_sprite.vframes = 24
	preview_sprite.centered = true
	preview_sprite.scale = Vector2(7, 7)
	preview_sprite.position = get_viewport_rect().size / 2
	preview_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

	update_preview()


# ==========================================
# ANIMATION PREVIEW
# ==========================================

func _process(delta: float) -> void:
	if not is_playing:
		return

	frame_timer += delta

	if frame_timer >= FRAME_DURATION:
		frame_timer -= FRAME_DURATION
		current_frame = (current_frame + 1) % FRAMES_PER_ANIMATION
		update_preview()


func update_preview() -> void:
	var row = current_animation * DIRECTIONS + current_direction

	preview_sprite.frame_coords = Vector2i(current_frame, row)

	update_instructions()


# ==========================================
# KEYBOARD INPUT
# ==========================================

func _unhandled_input(event: InputEvent) -> void:
	if not event is InputEventKey:
		return

	if not event.pressed or event.echo:
		return

	match event.keycode:
		KEY_LEFT:
			current_direction = posmod(current_direction - 1, DIRECTIONS)

		KEY_RIGHT:
			current_direction = (current_direction + 1) % DIRECTIONS

		KEY_UP:
			current_animation = maxi(current_animation - 1, 0)
			current_frame = 0

		KEY_DOWN:
			current_animation = mini(current_animation + 1, ANIMATION_COUNT - 1)
			current_frame = 0

		KEY_SPACE:
			is_playing = not is_playing

		KEY_A:
			current_frame = posmod(current_frame - 1, FRAMES_PER_ANIMATION)

		KEY_D:
			current_frame = (current_frame + 1) % FRAMES_PER_ANIMATION

		_:
			return

	update_preview()


# ==========================================
# INFORMATION DISPLAY
# ==========================================

func update_instructions() -> void:
	var row = current_animation * DIRECTIONS + current_direction

	instructions.text = "Animation Group: %d / %d\nDirection: %d / %d (Row %d)\nFrame: %d / %d\n\nLEFT / RIGHT: Change direction\nUP / DOWN: Change animation group\nSPACE: Play / Pause\nA / D: Change frame" % [
		current_animation + 1,
		ANIMATION_COUNT,
		current_direction + 1,
		DIRECTIONS,
		row,
		current_frame + 1,
		FRAMES_PER_ANIMATION
	]
