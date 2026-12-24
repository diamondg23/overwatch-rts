
extends Node2D
class_name CapturePointManager


# ==========================================
# SIGNALS
# ==========================================

signal capture_point_ownership_changed(capture_point: CapturePoint, old_team_id: int, new_team_id: int)


# ==========================================
# CAPTURE POINT DATA
# ==========================================

var capture_points: Array[CapturePoint] = []


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	for child in get_children():
		if child is CapturePoint:
			register_capture_point(child)


func register_capture_point(capture_point: CapturePoint) -> void:
	if capture_points.has(capture_point):
		return

	capture_points.append(capture_point)

	capture_point.ownership_changed.connect(
		_on_capture_point_ownership_changed.bind(capture_point)
	)

	print("Registered capture point: ", capture_point.name)


# ==========================================
# OWNERSHIP UPDATES
# ==========================================

func _on_capture_point_ownership_changed(old_team_id: int, new_team_id: int, capture_point: CapturePoint) -> void:
	print(capture_point.name, " changed ownership: ", old_team_id, " -> ", new_team_id)

	capture_point_ownership_changed.emit(capture_point, old_team_id, new_team_id)


# ==========================================
# TEAM CAPTURE POINTS
# ==========================================

func get_team_capture_points(team_id: int) -> Array[CapturePoint]:
	var team_points: Array[CapturePoint] = []

	for point in capture_points:
		if not is_instance_valid(point):
			continue

		if point.owner_team_id == team_id:
			team_points.append(point)

	return team_points
func get_team_income_bonus(team_id: int) -> int:
	var bonus: int = 0

	for point in get_team_capture_points(team_id):
		bonus += point.income_bonus_per_cycle

	return bonus

func get_team_point_count(team_id: int) -> int:
	return get_team_capture_points(team_id).size()


# ==========================================
# UNIT CAPACITY
# ==========================================

func get_team_capacity_bonus(team_id: int) -> int:
	var bonus = 0

	for point in get_team_capture_points(team_id):
		if not point.grants_unit_capacity:
			continue

		bonus += point.unit_capacity_bonus

	return bonus


# ==========================================
# TROOP SPAWNING
# ==========================================

func get_team_spawn_positions(team_id: int) -> Array[Vector2]:
	var spawn_positions: Array[Vector2] = []

	for point in get_team_capture_points(team_id):
		spawn_positions.append_array(point.get_spawn_positions())

	return spawn_positions

func get_capture_point_at_position(world_position: Vector2) -> CapturePoint:
	var query = PhysicsPointQueryParameters2D.new()
	query.position = world_position
	query.collide_with_areas = true
	query.collide_with_bodies = false

	var results = get_world_2d().direct_space_state.intersect_point(query, 32)

	for result in results:
		var area = result["collider"] as Area2D

		if area == null or not area.is_in_group("capture_point_area"):
			continue

		return area.get_parent() as CapturePoint

	return null
