extends Node2D
class_name GameMap


# ==========================================
# INITIALIZATION
# ==========================================

func _enter_tree() -> void:
	# Register this map as soon as it enters the scene tree.
	# This allows other managers to access it during initialization.
	MapContext.register_map(self)


func _exit_tree() -> void:
	# Unregister this map when it is removed.
	MapContext.unregister_map(self)


# ==========================================
# MAP REFERENCES
# ==========================================

func get_tile_map() -> TileMapLayer:
	return get_node_or_null("TileMapLayer") as TileMapLayer


func get_capture_point_manager() -> CapturePointManager:
	return get_node_or_null("CapturePointManager") as CapturePointManager


func get_player_starts() -> Node2D:
	return get_node_or_null("PlayerStarts") as Node2D


func get_doors() -> Node2D:
	return get_node_or_null("Doors") as Node2D
