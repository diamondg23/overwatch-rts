extends CombatUnit
class_name Flamethrower


# ==========================================
# FLAMETHROWER CONFIGURATION
# ==========================================

const FLAMETHROWER_SPRITE_SHEET: Texture2D = preload("res://images/soldado_fire_clr.png")
const FLAME_PARTICLE_TEXTURE: Texture2D = preload("res://images/flameParticle.png")

const FLAMETHROWER_RANGE: int = 120
const FLAMETHROWER_DAMAGE_PER_SECOND: float = 20.0
const FLAMETHROWER_CONE_HALF_ANGLE: float = 30.0

const FLAME_PARTICLE_AMOUNT: int = 32
const FLAME_PARTICLE_LIFETIME: float = 0.36
const FLAME_PARTICLE_SPEED_MIN: float = 250.0
const FLAME_PARTICLE_SPEED_MAX: float = 330.0

var flame_emitter: GPUParticles2D


func _ready() -> void:
	unit_cost = 2
	super._ready()
	create_flame_emitter()


func configure_combat_type() -> void:
	unit_sprite.texture = FLAMETHROWER_SPRITE_SHEET
	range = FLAMETHROWER_RANGE
	weapon_damage = 0.0
	reload_duration = 0.0
	reload_time = 0.0


func can_attack_through_defensive_cover() -> bool:
	return true


func perform_weapon_attack(delta: float, _target: Unit, direction: int) -> void:
	apply_flame_aoe_damage(FLAMETHROWER_DAMAGE_PER_SECOND * delta, direction)


func on_aim_state_synchronized(aiming: bool, direction: int) -> void:
	if not is_instance_valid(flame_emitter):
		return

	flame_emitter.emitting = aiming and not is_deploying
	if flame_emitter.emitting:
		flame_emitter.rotation = float(direction) * PI / 4.0


func on_deployment_state_changed(deploying: bool) -> void:
	super.on_deployment_state_changed(deploying)
	if deploying and is_instance_valid(flame_emitter):
		flame_emitter.emitting = false


func create_flame_emitter() -> void:
	flame_emitter = GPUParticles2D.new()
	flame_emitter.name = "FlameEmitter"
	flame_emitter.texture = FLAME_PARTICLE_TEXTURE
	flame_emitter.amount = FLAME_PARTICLE_AMOUNT
	flame_emitter.lifetime = FLAME_PARTICLE_LIFETIME
	flame_emitter.emitting = false
	flame_emitter.local_coords = false
	flame_emitter.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	flame_emitter.z_index = 2
	flame_emitter.visibility_rect = Rect2(-range, -range, range * 2, range * 2)

	var flipbook_material := CanvasItemMaterial.new()
	flipbook_material.particles_animation = true
	flipbook_material.particles_anim_h_frames = 12
	flipbook_material.particles_anim_v_frames = 1
	flipbook_material.particles_anim_loop = false
	flame_emitter.material = flipbook_material

	var particle_material := ParticleProcessMaterial.new()
	particle_material.direction = Vector3.RIGHT
	particle_material.spread = 18.0
	particle_material.initial_velocity_min = FLAME_PARTICLE_SPEED_MIN
	particle_material.initial_velocity_max = FLAME_PARTICLE_SPEED_MAX
	particle_material.gravity = Vector3.ZERO
	particle_material.scale_min = 0.55
	particle_material.scale_max = 0.85
	particle_material.anim_speed_min = 1.0
	particle_material.anim_speed_max = 1.0
	particle_material.anim_offset_min = 0.0
	particle_material.anim_offset_max = 0.0
	flame_emitter.process_material = particle_material

	add_child(flame_emitter)


func apply_flame_aoe_damage(damage_amount: float, direction_index: int) -> void:
	if damage_amount <= 0.0:
		return

	var forward_direction = Vector2.RIGHT.rotated(float(direction_index) * PI / 4.0)
	var minimum_dot = cos(deg_to_rad(FLAMETHROWER_CONE_HALF_ANGLE))
	var maximum_distance_squared = float(range * range)

	# Only inspect units in spatial cells that can overlap the flame range.
	# Exact range, cone, team, and line-of-sight checks below remain unchanged.
	var candidates: Array[Unit] = unit_manager.get_spatial_candidates(global_position, range)

	for enemy: Unit in candidates:
		if not is_instance_valid(enemy) or enemy.is_queued_for_deletion():
			continue

		if enemy == self or enemy.get_team_id() == get_team_id():
			continue

		var offset = enemy.global_position - global_position
		var distance_squared = offset.length_squared()
		if distance_squared <= 0.0001 or distance_squared > maximum_distance_squared:
			continue

		if offset.normalized().dot(forward_direction) < minimum_dot:
			continue

		# Opaque obstacles still block the flame, but directional defensive cover does not.
		if not has_clear_shot(enemy):
			continue

		# Direct damage bypasses the directional cover protection state.
		enemy.take_damage(damage_amount)
