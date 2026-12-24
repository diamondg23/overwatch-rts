extends Node2D


# ==========================================
# NODE REFERENCES
# ==========================================

@onready var tile_map: TileMapLayer = MapContext.get_tile_map()


# ==========================================
# FOG DATA
# ==========================================

var visible_tiles: Dictionary = {}
var fog_opacity: float = 0.75

# Cached map tile rectangles, indexed by tile coordinate.
var tile_rects: Dictionary = {}


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	cache_tile_rects()


func cache_tile_rects() -> void:
	tile_rects.clear()

	if tile_map == null or tile_map.tile_set == null:
		return

	var tile_size = Vector2(tile_map.tile_set.tile_size)

	for tile in tile_map.get_used_cells():
		var global_position = tile_map.to_global(tile_map.map_to_local(tile))
		var local_position = to_local(global_position)

		var rect = Rect2(local_position - tile_size / 2.0, tile_size)
		tile_rects[tile] = rect


# ==========================================
# VISION UPDATES
# ==========================================

func update_visible_tiles(new_visible_tiles: Dictionary) -> void:
	visible_tiles = new_visible_tiles.duplicate()
	queue_redraw()


# ==========================================
# FOG DRAWING
# ==========================================

func _draw() -> void:
	for tile in tile_rects:
		# Don't draw fog over visible tiles.
		if visible_tiles.has(tile):
			continue

		draw_rect(
			tile_rects[tile],
			Color(0.0, 0.0, 0.0, fog_opacity),
			true
		)
