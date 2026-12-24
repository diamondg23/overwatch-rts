extends CanvasLayer
class_name GameOverUI


# ==========================================
# NODE REFERENCES
# ==========================================

@onready var game_over_panel: Control = $GameOverPanel
@onready var result_label: Label = $GameOverPanel/ResultLabel
@onready var menu_button: Button = $GameOverPanel/MenuButton


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	game_over_panel.hide()
	menu_button.pressed.connect(_on_menu_button_pressed)


# ==========================================
# GAME OVER DISPLAY
# ==========================================

func show_game_over(winning_team_id: int, player_team_id: int) -> void:
	if winning_team_id == 0:
		result_label.text = "DRAW"
	elif player_team_id == winning_team_id:
		result_label.text = "VICTORY!"
	else:
		result_label.text = "DEFEAT!"

	game_over_panel.show()


# ==========================================
# MENU BUTTON
# ==========================================

func _on_menu_button_pressed() -> void:
	NetworkManager.disconnect_game()

	var error = get_tree().change_scene_to_file("res://scene/core/main_menu.tscn")

	if error != OK:
		push_error("Unable to return to main menu: " + error_string(error))
