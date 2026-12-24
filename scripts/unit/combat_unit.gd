extends Unit
class_name CombatUnit


# ==========================================
# SHARED COMBAT CONFIGURATION
# ==========================================

var range: int = 300
var reload_time: float = 0.0
var reload_duration: float = 3.0
var weapon_damage: float = 10.0

var target_scan_interval: float = 0.25
var target_scan_timer: float = 0.0

var current_target: Unit = null
var is_aiming: bool = false
var is_attack_moving: bool = false

# True while a valid enemy is being engaged. Regeneration is paused while active.
var is_combat_engaged: bool = false


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	super._ready()
	configure_combat_type()


# Child combat classes configure their weapon values and optional sprite sheet.
func configure_combat_type() -> void:
	pass


func can_regenerate() -> bool:
	return not is_combat_engaged


func set_combat_engaged(engaged: bool) -> void:
	if is_combat_engaged == engaged:
		return

	is_combat_engaged = engaged

	if engaged:
		# Stop an active regeneration immediately when an enemy is acquired.
		is_healing = false


# Every combat child implements its own weapon behavior.
func perform_weapon_attack(_delta: float, _target: Unit, _direction: int) -> void:
	pass


# Flamethrowers override this because their attack bypasses directional cover protection.
func can_attack_through_defensive_cover() -> bool:
	return false


# Child combat classes can react to synchronized aiming state for special effects.
func on_aim_state_synchronized(_aiming: bool, _direction: int) -> void:
	pass


func is_combat_animation_active() -> bool:
	return is_aiming


func on_deployment_state_changed(deploying: bool) -> void:
	current_target = null
	target_scan_timer = 0.0
	set_combat_engaged(false)
	is_aiming = false
	on_aim_state_synchronized(false, facing_direction)
	super.on_deployment_state_changed(deploying)


# ==========================================
# ATTACK-MOVE AND TRAFFIC INTEGRATION
# ==========================================

func should_hold_position_for_traffic() -> bool:
	return (
		is_attack_moving
		and not is_moving
		and current_step_target == Vector2i(-1, -1)
		and is_instance_valid(current_target)
		and not current_target.is_queued_for_deletion()
		and is_aiming
	)


func set_attack_move(enabled: bool) -> void:
	is_attack_moving = enabled
	current_target = null
	target_scan_timer = 0.0
	set_combat_engaged(false)

	if not enabled and not is_moving:
		set_aiming_state(false, facing_direction)


func resume_attack_move() -> void:
	if not is_attack_moving or is_moving:
		return

	if current_step_target != Vector2i(-1, -1):
		return

	if path.is_empty() or path_index >= path.size():
		return

	is_moving = true


# ==========================================
# SHARED TARGETING
# ==========================================

func target_selection() -> Unit:
	var closest_target: Unit = null
	var closest_distance = INF
	var closest_cover_target: Unit = null
	var closest_cover_distance = INF

	# The spatial index limits candidates to nearby cells. The checks below
	# remain unchanged, preserving exact range, LOS, and cover behavior.
	var candidates: Array[Unit] = unit_manager.get_spatial_candidates(global_position, range)

	for enemy: Unit in candidates:
		if not is_instance_valid(enemy) or enemy.is_queued_for_deletion():
			continue

		if enemy == self or enemy.get_team_id() == get_team_id():
			continue

		var distance = global_position.distance_to(enemy.global_position)
		if distance > range or not has_clear_shot(enemy):
			continue

		if not can_attack_through_defensive_cover() and enemy.has_defensive_cover_protection and enemy.is_defensive_cover_blocking_shot_from(global_position):
			if distance < closest_cover_distance:
				closest_cover_distance = distance
				closest_cover_target = enemy
			continue

		if distance < closest_distance:
			closest_distance = distance
			closest_target = enemy

	if closest_target != null:
		return closest_target

	return closest_cover_target


func has_clear_shot(target: Unit) -> bool:
	var start = tilemap.local_to_map(tilemap.to_local(global_position))
	var finish = tilemap.local_to_map(tilemap.to_local(target.global_position))
	return grid_manager.has_line_of_sight(start, finish)


func shoot(delta: float) -> void:
	# A unit saved from a fatal hit by defensive cover cannot attack while
	# recovering. This takes priority over the normal Attack-Move healing
	# exception and lasts until Unit clears the protection at full health.
	if has_defensive_cover_protection:
		set_combat_engaged(false)
		current_target = null
		target_scan_timer = 0.0
		set_aiming_state(false, facing_direction)
		return

	# Firearm child classes use reload_time; continuous weapons leave it at zero.
	reload_time = maxf(reload_time - delta, 0.0)

	# Healing normally prevents combat. Attack-move is the exception: the unit
	# may keep scanning while healing and will stop regenerating once it finds
	# a valid enemy to engage.
	if is_healing and not is_attack_moving:
		set_combat_engaged(false)
		current_target = null
		target_scan_timer = 0.0
		set_aiming_state(false, facing_direction)
		return

	# Normal movement suppresses targeting. Attack-move units continue scanning
	# while travelling so they can pause when an enemy enters firing range.
	if is_moving and not is_attack_moving:
		set_combat_engaged(false)
		current_target = null
		target_scan_timer = 0.0
		set_aiming_state(false, facing_direction)
		return

	target_scan_timer = maxf(target_scan_timer - delta, 0.0)
	if target_scan_timer <= 0.0:
		current_target = target_selection()
		target_scan_timer = target_scan_interval

	if not is_instance_valid(current_target) or current_target.is_queued_for_deletion():
		current_target = null

	if current_target == null:
		set_combat_engaged(false)
		set_aiming_state(false, facing_direction)
		resume_attack_move()
		return

	if global_position.distance_to(current_target.global_position) > range or not has_clear_shot(current_target):
		current_target = null
		target_scan_timer = 0.0
		set_combat_engaged(false)
		set_aiming_state(false, facing_direction)
		resume_attack_move()
		return

	# A valid target has been acquired. Stop regeneration now, even if the unit
	# needs to finish its current tile-to-tile movement step before firing.
	set_combat_engaged(true)

	# Finish the current tile-to-tile step before stopping to engage.
	if is_moving:
		if current_step_target != Vector2i(-1, -1):
			set_aiming_state(false, facing_direction)
			return

		is_moving = false

	is_healing = false
	var attack_direction = get_direction_index(current_target.global_position - global_position)
	set_aiming_state(true, attack_direction)
	perform_weapon_attack(delta, current_target, attack_direction)
	healing_time = 3


# ==========================================
# AIMING SYNCHRONIZATION
# ==========================================

func set_aiming_state(aiming: bool, direction: int) -> void:
	if is_aiming == aiming and (not aiming or facing_direction == direction):
		return

	if NetworkManager.session_active:
		if not multiplayer.is_server():
			return

		sync_aim_state.rpc(aiming, direction)
	else:
		sync_aim_state(aiming, direction)


@rpc("authority", "call_local", "reliable")
func sync_aim_state(aiming: bool, direction: int) -> void:
	is_aiming = aiming
	if aiming:
		facing_direction = clampi(direction, 0, 7)

	on_aim_state_synchronized(aiming, facing_direction)


# ==========================================
# SHARED SHOT DAMAGE
# ==========================================

func apply_shot_damage(target: Unit, shot_start: Vector2, _shot_end: Vector2) -> void:
	if not is_instance_valid(target) or target.is_queued_for_deletion():
		return

	if target.is_defensive_cover_blocking_shot_from(shot_start):
		target.take_defensive_cover_damage(weapon_damage)
		return

	target.take_damage(weapon_damage)


# ==========================================
# COMBAT PHYSICS
# ==========================================

func before_movement_physics(delta: float) -> void:
	if is_deploying:
		super.before_movement_physics(delta)
		return

	shoot(delta)
	super.before_movement_physics(delta)
