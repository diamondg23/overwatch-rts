extends Node2D
class_name TroopController

signal unit_count_changed(new_count: int)


# ==========================================
# UNIT CONFIGURATION
# ==========================================

@export_group("Unit Scenes")
@export var unit_scene: PackedScene # Assign Rifleman.tscn here.
@export var shotgunner_scene: PackedScene
@export var flamethrower_scene: PackedScene

const BASE_MAX_UNITS: int = 20

var curr_units: int = 0
var max_units: int = BASE_MAX_UNITS
var next_unit_number: int = 1


# ==========================================
# PLAYER INFORMATION
# ==========================================

var player_peer_id: int = 0
var team_id: int = 0
var player_slot: int = 0


# ==========================================
# UNIT SELECTION
# ==========================================

var selected_units: Array[Unit] = []

var start_position: Vector2
var end_position: Vector2
var rect: Rect2


# ==========================================
# NODE REFERENCES
# ==========================================

@onready var grid_map = $"../../Grid Manager"
@onready var unit_manager = $".."
@onready var vision_controller = $"../../VisionController"
@onready var income_controller: IncomeController = $IncomeController
@onready var player_ui: CanvasLayer = $PlayerUI
@onready var item_controller: ItemController = $ItemController
@onready var unit_production_controller: UnitProductionController = $UnitProductionController
@onready var tile_map: TileMapLayer = MapContext.get_tile_map()
@onready var capture_point_manager: CapturePointManager = MapContext.get_capture_point_manager()


# ==========================================
# UNIT MANAGEMENT
# ==========================================

func update_max_units() -> void:
	var new_max_units = BASE_MAX_UNITS + capture_point_manager.get_team_capacity_bonus(team_id)

	if new_max_units == max_units:
		return

	max_units = new_max_units

	# Refresh the UI even though the current unit count hasn't changed.
	unit_count_changed.emit(curr_units)


func _on_capture_point_ownership_changed(_capture_point: CapturePoint, _old_team_id: int, _new_team_id: int) -> void:
	update_max_units()


func get_units() -> Array[Unit]:
	var units: Array[Unit] = []

	for child in get_children():
		if child is Unit:
			units.append(child)

	return units


func get_unit_usage() -> int:
	var total: int = 0

	for child in get_children():
		if child is Unit:
			total += child.unit_cost

	return total


func refresh_unit_count() -> void:
	curr_units = get_unit_usage()
	unit_count_changed.emit(curr_units)


func _on_child_entered_tree(child: Node) -> void:
	if child is Unit:
		call_deferred("refresh_unit_count")


func _on_child_exiting_tree(child: Node) -> void:
	if child is Unit:
		call_deferred("refresh_unit_count")


func spawn_unit(global_spawn_position: Vector2, should_deploy: bool = true, subtype: int = Unit.SUBTYPE_RIFLEMAN) -> Unit:
	if NetworkManager.session_active and not multiplayer.is_server():
		return null

	var selected_scene: PackedScene = get_unit_scene_for_subtype(subtype)
	if selected_scene == null:
		push_error("No scene assigned for unit subtype %d." % subtype)
		return null

	var unit := selected_scene.instantiate() as Unit
	if unit == null:
		push_error("The selected unit scene does not have a script extending Unit.")
		return null

	unit.name = "Unit_%d_%d" % [player_peer_id, next_unit_number]
	unit.position = to_local(global_spawn_position)
	unit.owner_peer_id = player_peer_id
	add_child(unit, true)

	if should_deploy:
		unit.begin_deployment()

	next_unit_number += 1
	return unit


func get_unit_scene_for_subtype(subtype: int) -> PackedScene:
	match subtype:
		Unit.SUBTYPE_RIFLEMAN:
			return unit_scene
		Unit.SUBTYPE_SHOTGUNNER:
			return shotgunner_scene
		Unit.SUBTYPE_FLAMETHROWER:
			return flamethrower_scene
		_:
			return null


func remove_invalid_selected_units() -> void:
	selected_units = selected_units.filter(func(unit): return is_instance_valid(unit) and not unit.is_queued_for_deletion() and not unit.is_deploying)


func set_player_peer_id(peer_id: int) -> void:
	player_peer_id = peer_id
	print(name, " assigned to peer: ", peer_id)


# ==========================================
# INITIALIZATION AND PROCESSING
# ==========================================

func _ready() -> void:
	child_entered_tree.connect(_on_child_entered_tree)
	child_exiting_tree.connect(_on_child_exiting_tree)

	capture_point_manager.capture_point_ownership_changed.connect(_on_capture_point_ownership_changed)
	update_max_units()

	refresh_unit_count()

	player_ui.unit_purchase_requested.connect(unit_production_controller.request_unit_purchase)

	if NetworkManager.session_active:
		player_ui.visible = multiplayer.get_unique_id() == player_peer_id
	else:
		player_ui.visible = true


func _process(_delta: float) -> void:
	if NetworkManager.session_active and multiplayer.get_unique_id() != player_peer_id:
		return

	remove_invalid_selected_units()
	queue_redraw()

	vision_controller.update_vision(unit_manager.get_team_units(team_id), team_id)


func _draw() -> void:
	# Draw selection rectangle while dragging.
	rect = Rect2(start_position, end_position - start_position).abs()
	draw_rect(rect, Color(0.2, 0.7, 1.0, 0.15), true)
	draw_rect(rect, Color(0.2, 0.7, 1.0, 0.8), false, 2.0)

	# Draw circles around selected units.
	for unit in selected_units:
		draw_circle(unit.position, 18.0, Color(0.2, 0.7, 1.0, 0.15))
		draw_arc(unit.position, 18, 0.0, TAU, 64, Color(0.2, 0.7, 1.0, 0.9), 2.0, true)

	# Draw item usage ranges.
	if item_controller.selected_item != &"":
		var radius = item_controller.get_item_range(item_controller.selected_item)

		if radius > 0:
			for unit in selected_units:
				draw_arc(unit.position, radius, 0.0, TAU, 64, Color(0.0, 1.0, 0.0, 0.65), 2.0, true)


# ==========================================
# UNIT SELECTION
# ==========================================

func checkBoundary() -> void:
	if not Input.is_key_pressed(KEY_CTRL):
		selected_units.clear()

	for unit in get_units():
		if unit.is_deploying:
			continue

		if rect.abs().has_point(unit.position):
			selected_units.append(unit)


# ==========================================
# PLAYER INPUT: SELECTION ONLY
# Movement input belongs to MovementController.
# Item input belongs to ItemController.
# ==========================================

func _input(event: InputEvent) -> void:
	if NetworkManager.session_active and multiplayer.get_unique_id() != player_peer_id:
		return
	var game_menu = get_tree().current_scene.get_node_or_null("GameMenuUI")

	if game_menu != null and game_menu.is_open:
		return

	# Update selection rectangle while dragging.
	if not event is InputEventMouseButton:
		if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			end_position = to_local(get_global_mouse_position())
		return

	match event.button_index:
		# Unit selection.
		MOUSE_BUTTON_LEFT:
			if event.pressed:
				start_position = to_local(get_global_mouse_position())
				end_position = start_position
			else:
				end_position = to_local(get_global_mouse_position())
				checkBoundary()
				start_position = Vector2.ZERO
				end_position = Vector2.ZERO
		MOUSE_BUTTON_RIGHT:
			if not event.pressed:
				return

			if item_controller.selected_item != &"":
				return

			if selected_units.is_empty():
				var mouse_position = get_global_mouse_position()
				var capture_point = capture_point_manager.get_capture_point_at_position(mouse_position)

				if capture_point != null:
					unit_production_controller.select_spawn_point(capture_point)
