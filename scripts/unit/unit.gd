extends MobileActor
class_name Unit


# ==========================================
# UNIT TYPE IDS
# Used by UnitProductionController and TroopController to select a scene.
# ==========================================

const SUBTYPE_RIFLEMAN: int = 0
const SUBTYPE_SHOTGUNNER: int = 1
const SUBTYPE_FLAMETHROWER: int = 2


# ==========================================
# SHARED UNIT STATE
# ==========================================
var unit_cost = 1
var vision_radius: int = 20

var healing_time: float = 3.0
var healing_speed: float = 20.0
var is_healing: bool = false

# Activated when a shot blocked by defensive terrain would otherwise kill this unit.
# While active, additional shots blocked by defensive terrain deal no damage.
var has_defensive_cover_protection: bool = false


# ==========================================
# UNIT NODE REFERENCES
# ==========================================

@onready var unit_manager = get_parent().get_parent()
@onready var unit_sprite: Sprite2D = $Sprite2D


# ==========================================
# AUDIO
# ==========================================

func play_sound(sound_path: String) -> void:
	if sound_path.is_empty():
		return

	# The server broadcasts one-shot unit sounds so every peer hears them.
	if NetworkManager.session_active:
		if not multiplayer.is_server():
			return

		play_sound_rpc.rpc(sound_path)
	else:
		play_sound_local(sound_path)


@rpc("authority", "call_local", "reliable")
func play_sound_rpc(sound_path: String) -> void:
	play_sound_local(sound_path)


func play_sound_local(sound_path: String) -> void:
	var audio_stream := load(sound_path) as AudioStream

	if audio_stream == null:
		push_warning("Could not load unit sound: " + sound_path)
		return

	var audio_player := AudioStreamPlayer2D.new()
	audio_player.name = "OneShotAudio"
	audio_player.stream = audio_stream
	audio_player.finished.connect(audio_player.queue_free)
	add_child(audio_player)
	audio_player.play()


# ==========================================
# SHARED SPRITE ANIMATION CONFIGURATION
# ==========================================

const ANIMATION_IDLE: int = 0
const ANIMATION_WALK: int = 1
const ANIMATION_SHOOT: int = 2
const ANIMATION_DEPLOYING: int = 3

const DEPLOYMENT_DURATION: float = 5.0
const DEPLOYMENT_SPRITE_ROW_START: int = 22
const DEPLOYMENT_FRAME_DURATION: float = 0.15

const IDLE_FRAME_DURATION: float = 0.6
const WALK_FRAME_DURATION: float = 0.12
const SHOOT_FRAME_DURATION: float = 0.1
const VISUAL_MOVEMENT_GRACE: float = 0.15

var is_deploying: bool = false
var deployment_time_left: float = 0.0

var facing_direction: int = 0
var current_animation_mode: int = -1
var current_animation_frame: int = 0
var animation_frame_timer: float = 0.0
var visual_movement_timer: float = 0.0
var previous_visual_position: Vector2


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	unit_sprite.hframes = 4
	unit_sprite.vframes = 24
	unit_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	previous_visual_position = global_position

	if troop_controller.player_slot > 0:
		unit_sprite.modulate = NetworkManager.get_player_color(troop_controller.player_slot)

	# Register movement occupancy through MobileActor.
	super._ready()

	# UnitManager tracks every unit type, including non-combat units.
	unit_manager.register_unit(self)


# Non-combat units do not play a firing animation.
# CombatUnit overrides this and returns its aiming state.
func is_combat_animation_active() -> bool:
	return false


# Child units may react to deployment state changes for visual effects.
func on_deployment_state_changed(_deploying: bool) -> void:
	pass


# ==========================================
# DEPLOYMENT
# ==========================================

func begin_deployment() -> void:
	if NetworkManager.session_active:
		if not multiplayer.is_server():
			return

		sync_deployment_state.rpc(true)
	else:
		sync_deployment_state(true)


func update_deployment_state(deploying: bool) -> void:
	if NetworkManager.session_active:
		if not multiplayer.is_server():
			return

		sync_deployment_state.rpc(deploying)
	else:
		sync_deployment_state(deploying)


@rpc("authority", "call_local", "reliable")
func sync_deployment_state(deploying: bool) -> void:
	is_deploying = deploying
	deployment_time_left = DEPLOYMENT_DURATION if deploying else 0.0
	on_deployment_state_changed(deploying)
	current_animation_mode = -1
	current_animation_frame = 0
	animation_frame_timer = 0.0


# ==========================================
# SHARED SPRITE ANIMATION
# ==========================================

func update_visual_movement(delta: float) -> void:
	var movement = global_position - previous_visual_position
	previous_visual_position = global_position

	if movement.length_squared() > 0.04:
		visual_movement_timer = VISUAL_MOVEMENT_GRACE
		facing_direction = get_direction_index(movement)
	else:
		visual_movement_timer = maxf(visual_movement_timer - delta, 0.0)


func get_direction_index(direction: Vector2) -> int:
	if direction.length_squared() < 0.0001:
		return facing_direction

	var angle = fposmod(direction.angle(), TAU)
	return roundi(angle / (PI / 4.0)) % 8


func update_sprite_animation(delta: float) -> void:
	var is_visually_moving = visual_movement_timer > 0.0
	var sprite_row: int
	var sprite_column: int

	if is_deploying:
		if current_animation_mode != ANIMATION_DEPLOYING:
			current_animation_mode = ANIMATION_DEPLOYING
			current_animation_frame = 0
			animation_frame_timer = 0.0

		animation_frame_timer += delta
		while animation_frame_timer >= DEPLOYMENT_FRAME_DURATION:
			animation_frame_timer -= DEPLOYMENT_FRAME_DURATION
			current_animation_frame = (current_animation_frame + 1) % 4

		# All three colored subtype sheets share the blue deployment animation rows.
		sprite_row = DEPLOYMENT_SPRITE_ROW_START + floori(float(facing_direction) / 2.0)
		sprite_column = current_animation_frame
		unit_sprite.frame_coords = Vector2i(sprite_column, sprite_row)
		return

	if is_visually_moving:
		if current_animation_mode != ANIMATION_WALK:
			current_animation_mode = ANIMATION_WALK
			current_animation_frame = 0
			animation_frame_timer = 0.0

		animation_frame_timer += delta
		while animation_frame_timer >= WALK_FRAME_DURATION:
			animation_frame_timer -= WALK_FRAME_DURATION
			current_animation_frame = (current_animation_frame + 1) % 4

		sprite_row = 4 + facing_direction
		sprite_column = current_animation_frame
		unit_sprite.frame_coords = Vector2i(sprite_column, sprite_row)
		return

	if is_combat_animation_active():
		if current_animation_mode != ANIMATION_SHOOT:
			current_animation_mode = ANIMATION_SHOOT
			current_animation_frame = 0
			animation_frame_timer = 0.0

		animation_frame_timer += delta
		while animation_frame_timer >= SHOOT_FRAME_DURATION:
			animation_frame_timer -= SHOOT_FRAME_DURATION
			current_animation_frame = (current_animation_frame + 1) % 4

		sprite_row = 12 + facing_direction
		sprite_column = current_animation_frame
		unit_sprite.frame_coords = Vector2i(sprite_column, sprite_row)
		return

	if current_animation_mode != ANIMATION_IDLE:
		current_animation_mode = ANIMATION_IDLE
		current_animation_frame = 0
		animation_frame_timer = 0.0

	animation_frame_timer += delta
	if animation_frame_timer >= IDLE_FRAME_DURATION:
		animation_frame_timer -= IDLE_FRAME_DURATION
		current_animation_frame = 1 - current_animation_frame

	sprite_row = facing_direction / 2
	sprite_column = (facing_direction % 2) * 2 + current_animation_frame
	unit_sprite.frame_coords = Vector2i(sprite_column, sprite_row)


# ==========================================
# MOVEMENT INTEGRATION
# ==========================================

func follow_path(new_path: Array[Vector2i]) -> void:
	if is_deploying:
		return

	# A new movement order clears the temporary defensive-cover recovery protection.
	# A later lethal shot blocked by cover can activate it again.
	has_defensive_cover_protection = false

	super.follow_path(new_path)


# ==========================================
# SHARED DEFENSIVE COVER
# ==========================================

func is_defensive_cover_blocking_shot_from(shooter_position: Vector2) -> bool:
	var direction = (shooter_position - global_position).normalized()
	var tile_direction = Vector2i(roundi(direction.x), roundi(direction.y))
	var target_tile = tilemap.local_to_map(tilemap.to_local(global_position))
	var cover_tile = target_tile + tile_direction
	var cover_data = tilemap.get_cell_tile_data(cover_tile)

	return cover_data != null and bool(cover_data.get_custom_data("is defensible"))


func take_defensive_cover_damage(amount: float) -> void:
	if amount <= 0.0 or has_defensive_cover_protection:
		return

	if is_invulnerable or is_queued_for_deletion():
		return

	# Cover shots deal normal damage until one would be lethal.
	# The unit survives that hit at 1 HP and becomes protected from further cover shots.
	if health - amount <= 0.0:
		health = 1.0
		has_defensive_cover_protection = true
		update_health_display()
		on_damage_received()
		# Cover protection skips the normal post-damage healing delay.
		healing_time = 0.0
		return

	take_damage(amount)


# ==========================================
# SHARED PHYSICS AND HEALING
# ==========================================

func before_movement_physics(delta: float) -> void:
	if is_deploying:
		deployment_time_left = maxf(deployment_time_left - delta, 0.0)

		if deployment_time_left <= 0.0:
			update_deployment_state(false)

		return

	is_heal(delta)
	heal(delta)


func _process(delta: float) -> void:
	update_visual_movement(delta)
	update_sprite_animation(delta)


func can_regenerate() -> bool:
	# Child classes can temporarily prevent regeneration without changing
	# the shared health and healing implementation.
	return true


func heal(delta: float) -> void:
	if not is_healing or not can_regenerate():
		return

	health = minf(health + healing_speed * delta, 100.0)
	update_health_display()

	# Defensive cover protection lasts until the unit returns to full health.
	if health >= 100.0:
		has_defensive_cover_protection = false


func is_heal(delta: float) -> void:
	# The recovery delay continues counting down even if a child class
	# temporarily prevents healing (for example, while actively fighting).
	if healing_time > 0.0:
		healing_time = maxf(healing_time - delta, 0.0)
		is_healing = false
		return

	is_healing = health < 100.0 and can_regenerate()


func on_damage_received() -> void:
	healing_time = 3.0
	is_healing = false


func update_health_display() -> void:
	var progress_bar = get_node_or_null("ProgressBar")
	if progress_bar is Range:
		progress_bar.value = health


# ==========================================
# REGISTRY CLEANUP
# ==========================================

func _exit_tree() -> void:
	if is_instance_valid(unit_manager):
		unit_manager.unregister_unit(self)

	super._exit_tree()


func _on_area_entered(_area: Area2D) -> void:
	# Bullet collision is no longer used.
	pass
