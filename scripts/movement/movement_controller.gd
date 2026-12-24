extends Node2D
class_name MovementController


# ==========================================
# NODE REFERENCES
# ==========================================

@onready var troop_controller: TroopController = get_parent()
@onready var tile_map: TileMapLayer = MapContext.get_tile_map()
@onready var grid_manager = $"../../../Grid Manager"
@onready var destination_finder: DestinationFinder = $"../../../Grid Manager/DestinationFinder"
@onready var pathfinding_service: PathfindingService = $"../../../Grid Manager/PathFindingService"
@onready var movement_traffic_manager: MovementTrafficManager = grid_manager.movement_traffic_manager
@onready var item_controller: ItemController = $"../ItemController"

var formation_planner: FormationPlanner = FormationPlanner.new()
var movement_order_planner: MovementOrderPlanner

# Compatibility aliases for any existing scripts that reference these constants.
const MOVEMENT_MODE_NORMAL: int = MovementOrderPlanner.MOVEMENT_MODE_NORMAL
const MOVEMENT_MODE_DEFENSIBLE: int = MovementOrderPlanner.MOVEMENT_MODE_DEFENSIBLE
const MOVEMENT_MODE_WALL_HUGGING: int = MovementOrderPlanner.MOVEMENT_MODE_WALL_HUGGING

const COMMAND_FEEDBACK_SCRIPT = preload("res://scripts/UI/command_feedback.gd")
const NORMAL_MOVE_FEEDBACK: Texture2D = preload("res://images/clickMove.png")
const SHIFT_MOVE_FEEDBACK: Texture2D = preload("res://images/clickShiftMove.png")
const ATTACK_MOVE_FEEDBACK: Texture2D = preload("res://images/clickAttack.png")


# ==========================================
# SHIFT-CLICK ASSIGNMENT CYCLE
# ==========================================

# The server tracks which selected units have already received a valid
# defensive-position or wall-hugging destination in the current Shift sequence.
var shift_cycle_initialized: bool = false
var shift_cycle_roster: Dictionary = {}
var shift_cycle_pending_units: Array[Unit] = []


# ==========================================
# INITIALIZATION AND INPUT
# ==========================================

func _ready() -> void:
	movement_order_planner = MovementOrderPlanner.new(
		grid_manager,
		destination_finder,
		pathfinding_service,
		movement_traffic_manager,
		tile_map,
		formation_planner
	)


# MovementController owns all movement-related player input.
func _input(event: InputEvent) -> void:
	if NetworkManager.session_active and multiplayer.get_unique_id() != troop_controller.player_peer_id:
		return
	var game_menu = get_tree().current_scene.get_node_or_null("GameMenuUI")

	if game_menu != null and game_menu.is_open:
		return
	# Stop selected units.
	if event.is_action_pressed("stop"):
		stop_units()
		return

	if not event is InputEventMouseButton:
		return

	if event.button_index != MOUSE_BUTTON_RIGHT or not event.pressed:
		return

	# TroopController retains item targeting and spawn-point selection.
	# Do not issue movement orders while an item is selected or no units are selected.
	if item_controller.selected_item != &"" or troop_controller.selected_units.is_empty():
		return

	var mouse_position = get_global_mouse_position()

	# Attack-move takes priority over Shift-move.
	if Input.is_key_pressed(KEY_A):
		attack_move_troops(mouse_position)
	elif Input.is_key_pressed(KEY_SHIFT):
		shift_move_troops(mouse_position)
	else:
		move_troops(mouse_position)


# ==========================================
# PLAYER MOVEMENT COMMANDS
# ==========================================

func move_troops(world_position: Vector2) -> void:
	var tile_pos: Vector2i = tile_map.local_to_map(tile_map.to_local(world_position))
	send_movement_request(tile_pos, MOVEMENT_MODE_NORMAL, Vector2i.ZERO, false, NORMAL_MOVE_FEEDBACK, world_position)


func shift_move_troops(world_position: Vector2) -> void:
	var tile_pos: Vector2i = tile_map.local_to_map(tile_map.to_local(world_position))
	var order = movement_order_planner.get_shift_click_order(tile_pos)

	if order.is_empty():
		return

	send_movement_request(tile_pos, int(order["movement_mode"]), order["direction"], false, SHIFT_MOVE_FEEDBACK, world_position)


func attack_move_troops(world_position: Vector2) -> void:
	var tile_pos: Vector2i = tile_map.local_to_map(tile_map.to_local(world_position))
	send_movement_request(tile_pos, MOVEMENT_MODE_NORMAL, Vector2i.ZERO, true, ATTACK_MOVE_FEEDBACK, world_position)


func show_command_feedback(world_position: Vector2, texture: Texture2D) -> void:
	var feedback = COMMAND_FEEDBACK_SCRIPT.new()
	feedback.call("configure", texture)
	get_tree().current_scene.add_child(feedback)
	feedback.global_position = world_position


# ==========================================
# MOVEMENT NETWORKING
# ==========================================

func send_movement_request(start_tile: Vector2i, movement_mode: int, direction: Vector2i = Vector2i.ZERO, attack_move: bool = false, feedback_texture: Texture2D = null, feedback_position: Vector2 = Vector2.ZERO) -> void:
	var unit_paths: Array[NodePath] = []

	for unit in troop_controller.selected_units:
		if not is_instance_valid(unit) or unit.is_queued_for_deletion():
			continue

		unit_paths.append(unit.get_path())

	if unit_paths.is_empty():
		return

	if feedback_texture != null:
		show_command_feedback(feedback_position, feedback_texture)

	if not NetworkManager.session_active or multiplayer.is_server():
		execute_movement_request(multiplayer.get_unique_id(), unit_paths, start_tile, movement_mode, direction, attack_move)
	else:
		request_movement.rpc_id(1, unit_paths, start_tile, movement_mode, direction, attack_move)


@rpc("any_peer", "call_remote", "reliable")
func request_movement(unit_paths: Array[NodePath], start_tile: Vector2i, movement_mode: int, direction: Vector2i, attack_move: bool) -> void:
	if not multiplayer.is_server():
		return

	var sender_id = multiplayer.get_remote_sender_id()
	execute_movement_request(sender_id, unit_paths, start_tile, movement_mode, direction, attack_move)


# ==========================================
# MOVEMENT REQUEST EXECUTION
# ==========================================

func execute_movement_request(sender_id: int, unit_paths: Array[NodePath], start_tile: Vector2i, movement_mode: int, direction: Vector2i, attack_move: bool = false) -> void:
	# Verify player ownership.
	if NetworkManager.session_active and sender_id != troop_controller.player_peer_id:
		print("Rejected unauthorized movement request!")
		return

	# Validate the requested movement mode and adjacent terrain.
	if not movement_order_planner.is_valid_movement_order(start_tile, movement_mode, direction):
		return

	var units_to_move: Array[Unit] = []

	# Resolve the requested units on the server.
	for unit_path in unit_paths:
		var unit = get_node_or_null(unit_path) as Unit

		if unit == null or unit.get_parent() != troop_controller:
			continue

		if not units_to_move.has(unit):
			units_to_move.append(unit)

	if units_to_move.is_empty():
		return

	# Only defensive-position and wall-hugging Shift-clicks participate in the
	# incremental assignment cycle. Normal movement and attack-move start fresh.
	var is_shift_assignment_order = (
		not attack_move
		and (movement_mode == MOVEMENT_MODE_DEFENSIBLE or movement_mode == MOVEMENT_MODE_WALL_HUGGING)
	)

	if is_shift_assignment_order:
		execute_shift_assignment_request(start_tile, movement_mode, direction, units_to_move)
		return

	_reset_shift_assignment_cycle()

	var occupied: Dictionary = movement_traffic_manager.get_occupied_tiles(units_to_move)
	var movement_plan = movement_order_planner.create_movement_plan(
		start_tile,
		movement_mode,
		direction,
		units_to_move,
		occupied
	)

	if movement_plan.is_empty():
		return

	apply_movement_plan(movement_plan, units_to_move, attack_move)


# ==========================================
# INCREMENTAL SHIFT-CLICK ASSIGNMENT
# ==========================================

func execute_shift_assignment_request(start_tile: Vector2i, movement_mode: int, direction: Vector2i, selected_units: Array[Unit]) -> void:
	_prepare_shift_assignment_cycle(selected_units)

	# Units still deploying remain pending, but are not passed to the planner.
	# Their next Shift-click can assign them after deployment finishes.
	var eligible_units: Array[Unit] = []
	for unit in shift_cycle_pending_units:
		if not is_instance_valid(unit) or unit.is_queued_for_deletion():
			continue

		if unit.is_deploying:
			continue

		eligible_units.append(unit)

	if eligible_units.is_empty():
		return

	# Already-assigned units are deliberately NOT excluded from occupancy. Their
	# current tiles, held waypoints, and reserved destinations stay unavailable.
	var occupied: Dictionary = movement_traffic_manager.get_occupied_tiles(eligible_units)
	var movement_plan = movement_order_planner.create_movement_plan(
		start_tile,
		movement_mode,
		direction,
		eligible_units,
		occupied
	)

	if movement_plan.is_empty():
		return

	var assigned_units = apply_movement_plan(movement_plan, eligible_units, false)

	# Only units that received an actual path are removed from the pending pool.
	# Units for which no suitable position exists remain available for the next click.
	for unit in assigned_units:
		shift_cycle_pending_units.erase(unit)


func _prepare_shift_assignment_cycle(selected_units: Array[Unit]) -> void:
	var current_roster: Dictionary = {}
	for unit in selected_units:
		if is_instance_valid(unit) and not unit.is_queued_for_deletion():
			current_roster[unit.get_instance_id()] = true

	var roster_changed = not _shift_cycle_matches_roster(current_roster)

	# A changed selection starts a new cycle. If every unit from the previous
	# cycle was assigned, the next Shift-click also starts a fresh full cycle.
	if not shift_cycle_initialized or roster_changed or shift_cycle_pending_units.is_empty():
		shift_cycle_initialized = true
		shift_cycle_roster = current_roster
		shift_cycle_pending_units.clear()
		shift_cycle_pending_units.append_array(selected_units)

	_prune_shift_cycle_pending_units()


func _shift_cycle_matches_roster(current_roster: Dictionary) -> bool:
	if not shift_cycle_initialized or current_roster.size() != shift_cycle_roster.size():
		return false

	for instance_id in current_roster:
		if not shift_cycle_roster.has(instance_id):
			return false

	return true


func _prune_shift_cycle_pending_units() -> void:
	for i in range(shift_cycle_pending_units.size() - 1, -1, -1):
		var unit = shift_cycle_pending_units[i]
		if not is_instance_valid(unit) or unit.is_queued_for_deletion():
			shift_cycle_pending_units.remove_at(i)


func _reset_shift_assignment_cycle() -> void:
	shift_cycle_initialized = false
	shift_cycle_roster.clear()
	shift_cycle_pending_units.clear()


# ==========================================
# APPLY MOVEMENT PLAN
# ==========================================

func apply_movement_plan(movement_plan: Dictionary, units_to_move: Array[Unit], attack_move: bool = false) -> Array[Unit]:
	var planned_paths: Dictionary = movement_plan.get("paths", {})
	var initialize_formation_indices: bool = bool(movement_plan.get("initialize_formation_indices", false))
	var assigned_units: Array[Unit] = []

	for unit_index in range(units_to_move.size()):
		var unit = units_to_move[unit_index]

		if not planned_paths.has(unit):
			continue

		if initialize_formation_indices and unit.formation_index < 0:
			unit.formation_index = unit_index

		var unit_path: Array[Vector2i] = planned_paths[unit]
		if unit is CombatUnit:
			(unit as CombatUnit).set_attack_move(attack_move)
		unit.follow_path(unit_path)
		assigned_units.append(unit)

	print("Movement plan assigned: ", assigned_units.size(), "/", units_to_move.size(), " units.")
	return assigned_units


# ==========================================
# STOP MOVEMENT COMMANDS
# ==========================================

func stop_units() -> void:
	var unit_paths: Array[NodePath] = []

	for unit: Unit in troop_controller.selected_units:
		if not is_instance_valid(unit) or unit.is_queued_for_deletion():
			continue

		unit_paths.append(unit.get_path())

	if unit_paths.is_empty():
		return

	if not NetworkManager.session_active or multiplayer.is_server():
		execute_stop_request(multiplayer.get_unique_id(), unit_paths)
	else:
		request_stop.rpc_id(1, unit_paths)


@rpc("any_peer", "call_remote", "reliable")
func request_stop(unit_paths: Array[NodePath]) -> void:
	if not multiplayer.is_server():
		return

	execute_stop_request(multiplayer.get_remote_sender_id(), unit_paths)


func execute_stop_request(sender_id: int, unit_paths: Array[NodePath]) -> void:
	if NetworkManager.session_active and sender_id != troop_controller.player_peer_id:
		print("Rejected unauthorized stop request!")
		return

	_reset_shift_assignment_cycle()

	for unit_path in unit_paths:
		var unit = get_node_or_null(unit_path) as Unit

		if unit == null or unit.get_parent() != troop_controller:
			continue

		if unit is CombatUnit:
			(unit as CombatUnit).set_attack_move(false)
		unit.stop_after_current_step()
