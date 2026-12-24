extends CombatUnit
class_name Rifleman


# ==========================================
# RIFLEMAN WEAPON CONFIGURATION
# ==========================================

const RIFLEMAN_RANGE: int = 300
const RIFLEMAN_DAMAGE: float = 10.0
const RIFLEMAN_RELOAD_DURATION: float = 3.0


func configure_combat_type() -> void:
	range = RIFLEMAN_RANGE
	weapon_damage = RIFLEMAN_DAMAGE
	reload_duration = RIFLEMAN_RELOAD_DURATION
	reload_time = 0.0


func perform_weapon_attack(_delta: float, target: Unit, _direction: int) -> void:
	if reload_time > 0.0:
		return

	var shot_start = global_position
	var shot_end = target.global_position
	play_sound("res://audio/laser1.mp3")
	unit_manager.show_shot(shot_start, shot_end, troop_controller.player_slot)
	apply_shot_damage(target, shot_start, shot_end)

	reload_time = reload_duration
