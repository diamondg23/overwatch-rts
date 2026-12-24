extends Node2D
class_name CommandFeedback


const FRAME_COUNT: int = 6
const FRAME_DURATION: float = 0.055


var animation_elapsed: float = 0.0
var marker_sprite: Sprite2D


func configure(texture: Texture2D) -> void:
	marker_sprite = Sprite2D.new()
	marker_sprite.texture = texture
	marker_sprite.hframes = FRAME_COUNT
	marker_sprite.vframes = 1
	marker_sprite.frame = 0
	marker_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	marker_sprite.centered = true
	add_child(marker_sprite)

	z_index = 20



func _process(delta: float) -> void:
	if marker_sprite == null:
		return

	animation_elapsed += delta
	var frame_index = floori(animation_elapsed / FRAME_DURATION)

	if frame_index >= FRAME_COUNT:
		queue_free()
		return

	marker_sprite.frame = frame_index
