extends Node2D
class_name IncomeController

signal credits_changed(new_amount: int)


# ==========================================
# ECONOMY VARIABLES
# ==========================================

@export var curr_credits: int = 200:
	set(value):
		if curr_credits == value:
			return

		curr_credits = value
		credits_changed.emit(curr_credits)

@export var income_per_cycle: int = randi() % 20

var base_income_per_cycle: int = 0
var capture_point_income_bonus: int = 0

var max_credits: int = 999


# ==========================================
# NODE REFERENCES
# ==========================================
@onready var capture_point_manager: CapturePointManager = MapContext.get_capture_point_manager()


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	base_income_per_cycle = income_per_cycle

	capture_point_manager.capture_point_ownership_changed.connect(
		_on_capture_point_ownership_changed
	)

	update_capture_point_income_bonus()


# ==========================================
# CAPTURE POINT INCOME
# ==========================================

func update_capture_point_income_bonus() -> void:
	var player_controller = get_parent()
	var player_team_id: int = player_controller.team_id

	capture_point_income_bonus = capture_point_manager.get_team_income_bonus(player_team_id)

	income_per_cycle = base_income_per_cycle + capture_point_income_bonus

	print(
		"Player ",
		player_controller.player_peer_id,
		" income per cycle: ",
		income_per_cycle
	)


func _on_capture_point_ownership_changed(
	_capture_point: CapturePoint,
	_old_team_id: int,
	_new_team_id: int
) -> void:
	update_capture_point_income_bonus()


# ==========================================
# CREDIT MANAGEMENT
# ==========================================

func spend_credits(amount: int) -> bool:
	if not is_authoritative():
		return false

	if amount <= 0 or curr_credits < amount:
		return false

	curr_credits -= amount
	return true


func gain_credits() -> void:
	if not is_authoritative():
		return

	print("Gained income: ", income_per_cycle)

	curr_credits = clampi(curr_credits + income_per_cycle, 0, max_credits)


func _on_timer_timeout() -> void:
	gain_credits()


# ==========================================
# INCOME MANAGEMENT
# ==========================================

func income_changed(amount: int) -> void:
	if not is_authoritative():
		return

	base_income_per_cycle += amount
	update_capture_point_income_bonus()


# ==========================================
# MULTIPLAYER AUTHORITY
# ==========================================

func is_authoritative() -> bool:
	return not NetworkManager.session_active or multiplayer.is_server()
