extends CanvasLayer
class_name GameMenuUI


# ==========================================
# CONFIGURATION
# ==========================================

const MAIN_MENU_SCENE_PATH: String = "res://scene/core/main_menu.tscn"

var is_open: bool = false


# ==========================================
# UI REFERENCES
# ==========================================

var dim_background: ColorRect
var menu_panel: PanelContainer
var status_label: Label
var resume_button: Button
var leave_button: Button
var confirmation_dialog: ConfirmationDialog


# ==========================================
# INITIALIZATION
# ==========================================

func _ready() -> void:
	# This menu must remain usable independently of game processing.
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 50

	build_menu()

	NetworkManager.session_lost.connect(_on_session_lost)


# ==========================================
# MENU CONSTRUCTION
# ==========================================

func build_menu() -> void:
	# Dark background overlay.
	dim_background = ColorRect.new()
	dim_background.name = "DimBackground"
	dim_background.color = Color(0.0, 0.0, 0.0, 0.7)
	dim_background.mouse_filter = Control.MOUSE_FILTER_STOP
	dim_background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim_background)

	# Main menu panel.
	menu_panel = PanelContainer.new()
	menu_panel.name = "MenuPanel"
	menu_panel.custom_minimum_size = Vector2(380.0, 280.0)

	menu_panel.anchor_left = 0.5
	menu_panel.anchor_right = 0.5
	menu_panel.anchor_top = 0.5
	menu_panel.anchor_bottom = 0.5

	menu_panel.offset_left = -190.0
	menu_panel.offset_right = 190.0
	menu_panel.offset_top = -140.0
	menu_panel.offset_bottom = 140.0

	dim_background.add_child(menu_panel)

	# Menu contents.
	var layout = VBoxContainer.new()
	layout.add_theme_constant_override("separation", 16)
	menu_panel.add_child(layout)

	# Title.
	var title = Label.new()
	title.text = "GAME MENU"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 28)
	layout.add_child(title)

	# Informational text.
	var description = Label.new()
	description.text = "The match continues while this menu is open."
	description.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	layout.add_child(description)

	# Connection status.
	status_label = Label.new()
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	layout.add_child(status_label)

	# Resume button.
	resume_button = Button.new()
	resume_button.text = "Resume"
	resume_button.custom_minimum_size = Vector2(0.0, 45.0)
	layout.add_child(resume_button)

	resume_button.pressed.connect(close_menu)

	# Leave game button.
	leave_button = Button.new()
	leave_button.text = "Leave Game"
	leave_button.custom_minimum_size = Vector2(0.0, 45.0)
	layout.add_child(leave_button)

	leave_button.pressed.connect(open_leave_confirmation)

	# Leave confirmation dialog.
	confirmation_dialog = ConfirmationDialog.new()
	confirmation_dialog.title = "Leave Game"
	confirmation_dialog.dialog_text = "Are you sure you want to leave the current game?"
	add_child(confirmation_dialog)

	confirmation_dialog.confirmed.connect(leave_game)

	# Initially hidden.
	dim_background.hide()


# ==========================================
# MENU INPUT
# ==========================================

func _unhandled_key_input(event: InputEvent) -> void:
	if not event.is_action_pressed("ui_cancel"):
		return

	if confirmation_dialog.visible:
		confirmation_dialog.hide()
		get_viewport().set_input_as_handled()
		return

	toggle_menu()
	get_viewport().set_input_as_handled()


func toggle_menu() -> void:
	set_menu_open(not is_open)


func set_menu_open(open: bool) -> void:
	is_open = open
	dim_background.visible = open

	if open:
		resume_button.grab_focus()


func close_menu() -> void:
	set_menu_open(false)


func open_leave_confirmation() -> void:
	confirmation_dialog.popup_centered()


# ==========================================
# LEAVE GAME
# ==========================================

func leave_game() -> void:
	# Disconnect this peer from the multiplayer session.
	if NetworkManager.session_active:
		NetworkManager.disconnect_game()

	var error = get_tree().change_scene_to_file(MAIN_MENU_SCENE_PATH)

	if error != OK:
		push_error("Unable to return to main menu: " + error_string(error))


# ==========================================
# NETWORK CONNECTION
# ==========================================

func _on_session_lost(message: String) -> void:
	# If the host leaves, clients are notified and shown their local menu.
	status_label.text = message
	resume_button.disabled = true
	set_menu_open(true)
