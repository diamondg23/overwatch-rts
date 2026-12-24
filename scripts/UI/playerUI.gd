extends CanvasLayer
class_name PlayerUI

signal unit_purchase_requested(unit_id: StringName)

@onready var income_controller: IncomeController = $"../IncomeController"
@onready var player_controller = get_parent()

func _ready() -> void:
	income_controller.credits_changed.connect(_on_credits_changed)
	_on_credits_changed(income_controller.curr_credits)

	player_controller.unit_count_changed.connect(_on_unit_count_changed)
	_on_unit_count_changed(player_controller.get_units().size())

func _on_credits_changed(new_amount: int) -> void:
	$Credits.text = "Credits: " + str(new_amount)


func _on_unit_count_changed(new_count: int) -> void:
	$UnitCount.text = "Units: %d/%d" % [new_count, player_controller.max_units]


func _on_infantry_button_pressed() -> void:
	unit_purchase_requested.emit(&"rifleman")


func _on_heavy_button_pressed() -> void:
	unit_purchase_requested.emit(&"shotgunner")


func _on_scout_button_pressed() -> void:
	unit_purchase_requested.emit(&"flamethrower")
