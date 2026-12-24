extends Node
class_name VictoryController

const CHECK_INTERVAL: float = 2

var check_timer: float = 0.0
var game_over: bool = false

# Teams that have joined the game.
var known_team_ids: Array[int] = []

# Teams that have had at least one unit or capture point.
# This prevents a premature victory during game setup.
var activated_team_ids: Array[int] = []

@onready var unit_manager = get_parent()
@onready var capture_point_manager: CapturePointManager = MapContext.get_capture_point_manager()


func _process(delta: float) -> void:
	if game_over:
		return

	# Only the host checks for victory.
	if NetworkManager.session_active and not multiplayer.is_server():
		return

	check_timer += delta

	if check_timer < CHECK_INTERVAL:
		return

	check_timer = 0.0
	check_for_victory()


# ==========================================
# VICTORY CHECKING
# ==========================================

func check_for_victory() -> void:
	remember_teams()

	# Remember when a team first has units or capture points.
	for team_id in known_team_ids:
		if has_team_assets(team_id) and not activated_team_ids.has(team_id):
			activated_team_ids.append(team_id)

	# Don't check until at least two teams have started playing.
	if activated_team_ids.size() < 2:
		return

	var surviving_teams: Array[int] = []

	for team_id in activated_team_ids:
		if not is_team_eliminated(team_id):
			surviving_teams.append(team_id)

	# One remaining team wins.
	if surviving_teams.size() == 1:
		finish_game(surviving_teams[0])

	# Nobody remains: draw.
	elif surviving_teams.is_empty():
		finish_game(0)


func remember_teams() -> void:
	for child in unit_manager.get_children():
		if child is TroopController:
			if child.team_id > 0 and not known_team_ids.has(child.team_id):
				known_team_ids.append(child.team_id)


func has_team_assets(team_id: int) -> bool:
	var has_capture_points = capture_point_manager.get_team_point_count(team_id) > 0
	var has_units = not unit_manager.get_team_units(team_id).is_empty()

	return has_capture_points or has_units


func is_team_eliminated(team_id: int) -> bool:
	var has_capture_points = capture_point_manager.get_team_point_count(team_id) > 0
	var has_units = not unit_manager.get_team_units(team_id).is_empty()

	return not has_capture_points and not has_units


# ==========================================
# GAME OVER
# ==========================================

func finish_game(winning_team_id: int) -> void:
	if NetworkManager.session_active:
		announce_game_over.rpc(winning_team_id)
	else:
		announce_game_over(winning_team_id)


@rpc("authority", "call_local", "reliable")
func announce_game_over(winning_team_id: int) -> void:
	if game_over:
		return

	game_over = true

	var player_team_id: int = 0

	# Find the local player's team.
	for child in unit_manager.get_children():
		if child is TroopController:
			if not NetworkManager.session_active or child.player_peer_id == multiplayer.get_unique_id():
				player_team_id = child.team_id
				break

	var game_over_ui: GameOverUI = get_tree().current_scene.get_node_or_null("GameOverUI")

	if game_over_ui == null:
		push_error("GameOverUI could not be found in the Main scene.")
		return

	game_over_ui.show_game_over(winning_team_id, player_team_id)
