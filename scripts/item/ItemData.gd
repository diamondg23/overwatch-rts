extends Resource
class_name ItemData


# ==========================================
# ITEM CONFIGURATION
# ==========================================

enum TargetMode {
	POSITION,
	SELF
}


# ==========================================
# ITEM PROPERTIES
# ==========================================

@export var display_name: String = ""
@export var cost: int = 0
@export var use_range: float = 0.0
@export var target_mode: TargetMode = TargetMode.POSITION
@export var description: String = ""
@export_group("Effect")
@export var effect_radius_tiles: int = 0
@export var duration_seconds: float = 0.0
@export_group("Damage")
@export var damage_per_tick: int = 0
@export var damage_interval: float = 1.0
