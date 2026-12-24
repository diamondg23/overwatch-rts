extends Area2D
class_name LivingActor


# ==========================================
# SHARED ACTOR STATS
# ==========================================

@export var health: float = 100.0

@export var is_invulnerable: bool = false:
	set(value):
		if is_invulnerable == value:
			return

		is_invulnerable = value
		queue_redraw()

var invulnerability_time_left: float = 0.0


# ==========================================
# OWNERSHIP AND TEAM
# ==========================================

var owner_peer_id: int = 0
var team_id: int = 0

@onready var troop_controller = get_parent()


# ==========================================
# INITIALIZATION AND SHARED ACTOR STATE
# ==========================================

func play_death_sound(sound_path: String) -> void:
	if NetworkManager.session_active:
		if not multiplayer.is_server():
			return

		play_death_sound_rpc.rpc(sound_path, global_position)
	else:
		play_detached_sound(sound_path, global_position)


@rpc("authority", "call_local", "reliable")
func play_death_sound_rpc(sound_path: String, sound_position: Vector2) -> void:
	play_detached_sound(sound_path, sound_position)


func play_detached_sound(sound_path: String, sound_position: Vector2) -> void:
	var audio_stream := load(sound_path) as AudioStream

	if audio_stream == null:
		push_warning("Could not load audio: " + sound_path)
		return

	var audio_player := AudioStreamPlayer2D.new()
	audio_player.stream = audio_stream

	get_tree().current_scene.add_child(audio_player)
	audio_player.global_position = sound_position

	audio_player.finished.connect(audio_player.queue_free)
	audio_player.play()
func _physics_process(delta: float) -> void:
	# Only the host controls gameplay simulation.
	if NetworkManager.session_active and not multiplayer.is_server():
		return

	update_barrier(delta)


# ==========================================
# BARRIER / INVULNERABILITY
# ==========================================

func activate_barrier(duration: float) -> void:
	if duration <= 0.0:
		return

	invulnerability_time_left = maxf(invulnerability_time_left, duration)
	is_invulnerable = true


func update_barrier(delta: float) -> void:
	if not is_invulnerable:
		return

	invulnerability_time_left = maxf(invulnerability_time_left - delta, 0.0)

	if invulnerability_time_left <= 0.0:
		is_invulnerable = false


func _draw() -> void:
	if not is_invulnerable:
		return

	draw_circle(Vector2.ZERO, 32.0, Color(0.0, 1.0, 0.2, 0.12))
	draw_arc(Vector2.ZERO, 32.0, 0.0, TAU, 64, Color(0.0, 1.0, 0.2, 0.9), 3.0, true)


# ==========================================
# TEAM INFORMATION
# ==========================================

func get_team_id() -> int:
	return troop_controller.team_id


# ==========================================
# HEALTH AND DAMAGE
# ==========================================

func take_damage(amount: float) -> void:
	if amount <= 0.0 or is_invulnerable or is_queued_for_deletion():
		return

	health = maxf(health - amount, 0.0)
	update_health_display()
	on_damage_received()

	if health <= 0.0:
		print(name, " died")
		remove_from_game()


# Child classes can override these hooks when they have a health UI or damage reaction.
func update_health_display() -> void:
	pass


func on_damage_received() -> void:
	pass


func remove_from_game() -> void:
	if NetworkManager.session_active and not multiplayer.is_server():
		return
	var num  =	randi() % 3
	if num == 0:
		play_death_sound("res://audio/42_FSoldierDeath1Sound_FSoldierDeath1Sound.mp3")
	elif num == 1:
		play_death_sound("res://audio/43_FSoldierDeath2Sound_FSoldierDeath2Sound.mp3")
	else:
		play_death_sound("res://audio/88_FSoldierDeath3Sound_FSoldierDeath3Sound.mp3")
	
	queue_free()


@rpc("authority", "call_local", "reliable")
func despawn() -> void:
	queue_free()
