extends CombatUnit
class_name Shotgunner


# ==========================================
# SHOTGUNNER WEAPON CONFIGURATION
# ==========================================

const SHOTGUNNER_SPRITE_SHEET: Texture2D = preload("res://images/soldado_shotgun_clr.png")
const SHOTGUNNER_RANGE: int = 175
const SHOTGUNNER_DAMAGE: float = 35.0
const SHOTGUNNER_RELOAD_DURATION: float = 3.5


func configure_combat_type() -> void:
	unit_sprite.texture = SHOTGUNNER_SPRITE_SHEET
	range = SHOTGUNNER_RANGE
	weapon_damage = SHOTGUNNER_DAMAGE
	reload_duration = SHOTGUNNER_RELOAD_DURATION
	reload_time = 0.0


func perform_weapon_attack(_delta: float, target: Unit, _direction: int) -> void:
	if reload_time > 0.0:
		return

	# Shotgun blasts deal damage without creating the rifleman's Line2D tracer.
	apply_shot_damage(target, global_position, target.global_position)
	reload_time = reload_duration
