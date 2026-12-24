extends Node2D
class_name ItemController


# ==========================================
# SIGNALS
# ==========================================

signal item_used(item_id: StringName, source_unit: Unit, target_position: Vector2)


# ==========================================
# ITEM RESOURCES
# ==========================================

const ITEMS: Dictionary = {
	&"smokeGrenade": preload("res://items/smoke_grenade.tres"),
	&"fireGrenade": preload("res://items/fire_grenade.tres"),
	&"barrier": preload("res://items/barrier.tres")
}

const ITEM_INPUTS: Dictionary = {
	&"smoke": &"smokeGrenade",
	&"fire": &"fireGrenade",
	&"barrier": &"barrier"
}


# ==========================================
# NODE REFERENCES
# ==========================================

@onready var troop_controller: TroopController = get_parent()
@onready var income_controller: IncomeController = $"../IncomeController"
@onready var smoke_controller: SmokeController = $"../../../SmokeController"
@onready var fire_controller: FireController = $"../../../FireController"


# ==========================================
# ITEM STATE
# ==========================================

var selected_item: StringName = &""


# ==========================================
# INITIALIZATION AND INPUT
# ==========================================

func _input(event: InputEvent) -> void:
	if NetworkManager.session_active and multiplayer.get_unique_id() != troop_controller.player_peer_id:
		return
	var game_menu = get_tree().current_scene.get_node_or_null("GameMenuUI")

	if game_menu != null and game_menu.is_open:
		return
	# Item selection.
	for action in ITEM_INPUTS:
		if event.is_action_pressed(action):
			select_item(ITEM_INPUTS[action])
			return

	# Cancel item selection.
	if event.is_action_pressed("ui_cancel") and selected_item != &"":
		selected_item = &""
		get_viewport().set_input_as_handled()
		return

	# Item targeting.
	if not event is InputEventMouseButton:
		return

	if event.button_index != MOUSE_BUTTON_RIGHT or not event.pressed:
		return

	if selected_item == &"":
		return

	var mouse_position = get_global_mouse_position()

	if troop_controller.selected_units.is_empty():
		print("Select a unit first!")
	elif is_position_in_range(selected_item, mouse_position):
		request_item_purchase(selected_item, mouse_position)
		selected_item = &""
	else:
		print("Target is outside item range!")


# ==========================================
# ITEM SELECTION
# ==========================================

func select_item(item_id: StringName) -> void:
	var item_data = get_item_data(item_id)

	if item_data == null:
		return

	selected_item = &""

	if item_data.target_mode == ItemData.TargetMode.SELF:
		if troop_controller.selected_units.is_empty():
			print("Select at least one unit!")
			return

		request_item_purchase(item_id)
	else:
		selected_item = item_id


# ==========================================
# ITEM INFORMATION
# ==========================================

func get_item_data(item_id: StringName) -> ItemData:
	return ITEMS.get(item_id) as ItemData


func get_item_range(item_id: StringName) -> float:
	var item_data = get_item_data(item_id)

	if item_data == null:
		return 0.0

	return item_data.use_range


# ==========================================
# ITEM TARGETING
# ==========================================

func get_source_unit(item_id: StringName, target_position: Vector2) -> Unit:
	var item_data = get_item_data(item_id)

	if item_data == null:
		return null

	# Self-targeting items require exactly one selected unit.
	if item_data.target_mode == ItemData.TargetMode.SELF:
		if troop_controller.selected_units.size() != 1:
			return null

		var unit: Unit = troop_controller.selected_units[0]

		if not is_instance_valid(unit) or unit.is_queued_for_deletion():
			return null

		return unit

	# Position-targeting items find the closest unit in range.
	var closest_unit: Unit = null
	var closest_distance: float = INF

	for unit: Unit in troop_controller.selected_units:
		if not is_instance_valid(unit) or unit.is_queued_for_deletion():
			continue

		var distance = unit.global_position.distance_to(target_position)

		if distance <= item_data.use_range and distance < closest_distance:
			closest_distance = distance
			closest_unit = unit

	return closest_unit


func is_position_in_range(item_id: StringName, target_position: Vector2) -> bool:
	return get_source_unit(item_id, target_position) != null


# ==========================================
# ITEM NETWORKING
# ==========================================

func request_item_purchase(item_id: StringName, target_position: Vector2 = Vector2.ZERO) -> void:
	var item_data = get_item_data(item_id)

	if item_data == null:
		return

	var source_units: Array[Unit] = []

	# Self-targeting items use every selected unit.
	if item_data.target_mode == ItemData.TargetMode.SELF:
		for unit: Unit in troop_controller.selected_units:
			if not is_instance_valid(unit) or unit.is_queued_for_deletion():
				continue

			source_units.append(unit)

	# Position-targeting items use the closest unit in range.
	else:
		var source_unit = get_source_unit(item_id, target_position)

		if source_unit == null:
			return

		source_units.append(source_unit)

	if source_units.is_empty():
		return

	var source_paths: Array[NodePath] = []

	for unit in source_units:
		source_paths.append(get_path_to(unit))

	if not NetworkManager.session_active or multiplayer.is_server():
		process_item_purchase(troop_controller.player_peer_id, item_id, source_paths, target_position)
	else:
		submit_item_purchase.rpc_id(1, String(item_id), source_paths, target_position)


@rpc("any_peer", "call_remote", "reliable")
func submit_item_purchase(item_id: String, source_paths: Array[NodePath], target_position: Vector2) -> void:
	if not multiplayer.is_server():
		return

	var sender_id = multiplayer.get_remote_sender_id()

	process_item_purchase(sender_id, StringName(item_id), source_paths, target_position)


func process_item_purchase(peer_id: int, item_id: StringName, source_paths: Array[NodePath], target_position: Vector2) -> void:
	if NetworkManager.session_active:
		if not multiplayer.is_server():
			return

		if peer_id != troop_controller.player_peer_id:
			return

		if not NetworkManager.players.has(peer_id):
			return

		if int(NetworkManager.players[peer_id]["team_id"]) == 0:
			return

	var item_data = get_item_data(item_id)

	if item_data == null:
		return

	# Position-targeting items must only have one source.
	if item_data.target_mode == ItemData.TargetMode.POSITION and source_paths.size() != 1:
		return

	var processed_units: Dictionary = {}

	for source_path in source_paths:
		var source_unit = get_node_or_null(source_path) as Unit

		if source_unit == null or source_unit.is_queued_for_deletion():
			continue

		if source_unit.get_parent() != troop_controller:
			continue

		# Prevent the same unit from being used twice.
		var unit_id = source_unit.get_instance_id()

		if processed_units.has(unit_id):
			continue

		processed_units[unit_id] = true

		var unit_target = target_position

		if item_data.target_mode == ItemData.TargetMode.SELF:
			unit_target = source_unit.global_position

		if not try_purchase(item_id, source_unit, unit_target):
			# Stop when the player cannot afford another item.
			break

		print("Player ", peer_id, " used ", item_id, " with ", source_unit.name)


# ==========================================
# PURCHASING
# ==========================================

func try_purchase(item_id: StringName, source_unit: Unit, target_position: Vector2) -> bool:
	if NetworkManager.session_active and not multiplayer.is_server():
		return false

	var item_data = get_item_data(item_id)

	if item_data == null:
		return false

	if not is_instance_valid(source_unit) or source_unit.is_queued_for_deletion():
		return false

	if source_unit.get_parent() != troop_controller:
		return false

	if item_data.target_mode == ItemData.TargetMode.POSITION:
		if source_unit.global_position.distance_to(target_position) > item_data.use_range:
			return false
	else:
		target_position = source_unit.global_position

	if not income_controller.spend_credits(item_data.cost):
		return false

	use_item(item_id, source_unit, target_position)
	return true


# ==========================================
# ITEM EXECUTION
# ==========================================

func use_item(item_id: StringName, source_unit: Unit, target_position: Vector2) -> void:
	item_used.emit(item_id, source_unit, target_position)

	var item_data = get_item_data(item_id)

	if item_data == null:
		return

	match item_id:
		&"smokeGrenade":
			smoke_controller.create_smoke_at_position(
				target_position,
				item_data.effect_radius_tiles,
				item_data.duration_seconds
			)

		&"barrier":
			source_unit.activate_barrier(item_data.duration_seconds)

		&"fireGrenade":
			fire_controller.create_fire_at_position(
				target_position,
				item_data.effect_radius_tiles,
				item_data.duration_seconds,
				item_data.damage_per_tick,
				item_data.damage_interval
			)

	print("Used item: ", item_id)
