extends RefCounted
class_name FormationPlanner


# ==========================================
# CONFIGURATION
# ==========================================

const PRESERVE_FORMATION_DISTANCE: float = 3.0


# ==========================================
# REFERENCE-STYLE FORMATION PRESERVATION
# ==========================================

func get_group_center(unit_positions: Array[Vector2i]) -> Vector2i:
	if unit_positions.is_empty():
		return Vector2i.ZERO

	var total_x = 0
	var total_y = 0

	for position in unit_positions:
		total_x += position.x
		total_y += position.y

	return Vector2i(
		floori(float(total_x) / unit_positions.size()),
		floori(float(total_y) / unit_positions.size())
	)


func get_octile_distance(position_a: Vector2i, position_b: Vector2i) -> float:
	var dx = absi(position_a.x - position_b.x)
	var dy = absi(position_a.y - position_b.y)
	var larger = maxi(dx, dy)
	var smaller = mini(dx, dy)

	return float(larger) + (sqrt(2.0) - 1.0) * smaller


func get_unit_order_closest_to_center(unit_positions: Array[Vector2i], center: Vector2i) -> Array[int]:
	var order: Array[int] = []

	for i in range(unit_positions.size()):
		order.append(i)

	for i in range(order.size()):
		for j in range(i + 1, order.size()):
			var first_distance = get_octile_distance(unit_positions[order[i]], center)
			var second_distance = get_octile_distance(unit_positions[order[j]], center)

			if second_distance < first_distance:
				var temporary = order[i]
				order[i] = order[j]
				order[j] = temporary

	return order


func should_preserve_relative_position(unit_position: Vector2i, center: Vector2i) -> bool:
	return get_octile_distance(unit_position, center) < PRESERVE_FORMATION_DISTANCE


func get_preserved_destination(unit_position: Vector2i, group_center: Vector2i, clicked_tile: Vector2i) -> Vector2i:
	return clicked_tile + (unit_position - group_center)
