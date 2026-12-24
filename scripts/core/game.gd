extends Node2D


# ==========================================
# MAP INITIALIZATION
# ==========================================

func _enter_tree() -> void:
	var map_container := get_node_or_null("MapContainer") as Node2D

	if map_container == null:
		push_error("MapContainer could not be found in the Main scene.")
		return

	# Avoid creating duplicate maps if the scene re-enters the tree.
	if map_container.get_child_count() > 0:
		return

	var map_path: String = NetworkManager.get_map_scene_path(NetworkManager.selected_map_id)

	if not ResourceLoader.exists(map_path):
		push_error("Map scene does not exist: " + map_path)
		return

	var map_scene := load(map_path) as PackedScene

	if map_scene == null:
		push_error("Unable to load map scene: " + map_path)
		return

	var map_instance := map_scene.instantiate()
	map_container.add_child(map_instance)

	print("Loaded map: ", NetworkManager.selected_map_id)
