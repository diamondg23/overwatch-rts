extends Node


# ==========================================
# SIGNALS
# ==========================================

signal active_map_changed(map: GameMap)


# ==========================================
# ACTIVE MAP
# ==========================================

var active_map: GameMap = null


# ==========================================
# MAP REGISTRATION
# ==========================================

func register_map(map: GameMap) -> void:
	if not is_instance_valid(map):
		return

	if active_map == map:
		return


	active_map = map
	active_map_changed.emit(active_map)

	print("Registered active map: ", map.name)


func unregister_map(map: GameMap) -> void:
	# Don't unregister a newer map if an older map is being removed.
	if active_map != map:
		return

	active_map = null
	active_map_changed.emit(null)

	print("Active map unregistered.")


# ==========================================
# MAP ACCESS
# ==========================================

func get_current_map() -> GameMap:
	if not is_instance_valid(active_map):
		return null

	return active_map


func get_tile_map() -> TileMapLayer:
	var map = get_current_map()

	if map == null:
		return null

	return map.get_tile_map()


func get_capture_point_manager() -> CapturePointManager:
	var map = get_current_map()

	if map == null:
		return null

	return map.get_capture_point_manager()


func get_player_starts() -> Node2D:
	var map = get_current_map()

	if map == null:
		return null

	return map.get_player_starts()


func get_doors() -> Node2D:
	var map = get_current_map()

	if map == null:
		return null

	return map.get_doors()
