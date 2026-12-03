extends Control

# ---------------------------------------------------------------------------
# SPAAAAAAAAAACE — Gamepad + Mouse Main Menu & Forza-Style Drone Garage
# Flows:
#   1) Quick Race (Standard Drones):
#      Title -> Mode -> Track -> Weight Class -> Tech Tier (T1-T4) -> Launch
#   2) Custom Garage (Build-a-Drone):
#      Title -> Mode -> Track -> Chassis (Dart/Vector/Titan) ->
#      Part Builder (Hull / Thruster / RCS / Coolant incl. None) with live
#      Forza League + PI badge (D/C/B/A/S/X) & 4 global visual stat bars -> Launch
# ---------------------------------------------------------------------------

enum Screen {
	TITLE,
	MODE,
	TRACK,
	WEIGHT,
	TIER,
	GARAGE,
}

const StatBarScript = preload("res://stat_bar.gd")

var _current_screen: Screen = Screen.TITLE
var _preview_cache: Dictionary = {} # "<type>_<seed>" -> preview dict
var _preview_track: Node = null
var _pulse_time: float = 0.0
var _show_hard_stats: bool = false

# Screen containers
var _title_box: Control = null
var _press_start_label: Label = null
var _mode_box: Control = null
var _track_box: Control = null
var _weight_box: Control = null
var _tier_box: Control = null
var _garage_box: Control = null
var _footer_label: Label = null

# Mode buttons
var _btn_quick_race: Button = null
var _btn_custom_garage: Button = null
var _btn_control_style: Button = null
var _control_style_desc_label: Label = null
var _btn_telemetry_toggle: Button = null
var _btn_quit: Button = null

# Track screen widgets
var _track_buttons: Array[Button] = []
var _track_preview: Control = null
var _track_name_label: Label = null
var _track_meta_label: Label = null
var _track_blurb_label: Label = null
var _btn_reroll: Button = null
var _focused_track_idx: int = 0

# Weight / Chassis select widgets
var _weight_hdr_label: Label = null
var _weight_buttons: Array[Button] = []
var _weight_title_label: Label = null
var _weight_blurb_label: Label = null
var _weight_bars: Dictionary = {}
var _focused_weight_idx: int = 0

# Standard Tech Tier widgets
var _tier_buttons: Array[Button] = []
var _tier_header_label: Label = null
var _tier_badge: Dictionary = {}
var _tier_record_label: Label = null
var _tier_bars: Dictionary = {}
var _tier_blurb_label: Label = null
var _focused_tier_num: int = 1

# Custom Garage (Build-a-Drone) widgets
var _garage_header_label: Label = null
var _garage_slot_buttons: Array[Button] = [] # 0=Hull, 1=Thruster, 2=RCS, 3=Coolant
var _garage_launch_btn: Button = null
var _garage_badge: Dictionary = {}
var _garage_record_label: Label = null
var _garage_bars: Dictionary = {}
var _garage_note_label: Label = null


func _ready() -> void:
	get_tree().paused = false
	set_anchors_preset(Control.PRESET_FULL_RECT)

	# Lightweight hidden Track helper strictly for fast pure-geometry minimap previews
	var track_script := load("res://track.gd") as Script
	_preview_track = StaticBody2D.new()
	_preview_track.name = "PreviewTrackHelper"
	_preview_track.visible = false
	_preview_track.set_script(track_script)

	_build_ui()

	_focused_track_idx = GameState.selected_track_index
	_focused_weight_idx = GameState.selected_weight_class
	_focused_tier_num = GameState.selected_tech_tier

	if GameState.skip_title_screen:
		_show_screen(Screen.MODE)
	else:
		_show_screen(Screen.TITLE)


func _exit_tree() -> void:
	if _preview_track != null and is_instance_valid(_preview_track):
		_preview_track.free()
		_preview_track = null


func _process(delta: float) -> void:
	_pulse_time += delta
	if _current_screen == Screen.TITLE and _press_start_label != null:
		var alpha := 0.55 + 0.45 * sin(_pulse_time * 4.0)
		_press_start_label.modulate = Color(1.0, 1.0, 1.0, alpha)


func _input(event: InputEvent) -> void:
	# Intercept X toggle (Visual Bars <-> Full Hard Stats) and Garage D-pad/Stick Left/Right
	# BEFORE Godot's built-in Control focus system consumes ui_left / ui_right.
	if _current_screen == Screen.WEIGHT or _current_screen == Screen.TIER or _current_screen == Screen.GARAGE:
		var toggle_pressed := false
		if event is InputEventJoypadButton:
			var jb := event as InputEventJoypadButton
			toggle_pressed = jb.pressed and jb.button_index == JOY_BUTTON_X
		elif event is InputEventKey:
			var ke := event as InputEventKey
			toggle_pressed = ke.pressed and not ke.echo and (ke.keycode == KEY_X or ke.keycode == KEY_TAB)
		if toggle_pressed:
			_toggle_stats_view()
			get_viewport().set_input_as_handled()
			return

	if _current_screen == Screen.GARAGE:
		var focused_slot := _get_focused_garage_slot_index()
		if focused_slot >= 0:
			if event.is_action_pressed("ui_left"):
				_step_garage_slot(focused_slot, -1)
				get_viewport().set_input_as_handled()
				return
			elif event.is_action_pressed("ui_right"):
				_step_garage_slot(focused_slot, 1)
				get_viewport().set_input_as_handled()
				return


func _unhandled_input(event: InputEvent) -> void:
	if _current_screen == Screen.TITLE:
		if (
			(InputMap.has_action("pause") and event.is_action_pressed("pause"))
			or event.is_action_pressed("ui_accept")
			or (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT)
		):
			GameState.skip_title_screen = true
			_show_screen(Screen.MODE)
			get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("ui_cancel"):
		_go_back()
		get_viewport().set_input_as_handled()
		return

	if _current_screen == Screen.TRACK and _focused_track_idx == GameState.RANDOM_TRACK_INDEX:
		if InputMap.has_action("ui_reroll") and event.is_action_pressed("ui_reroll"):
			_on_reroll_pressed()
			get_viewport().set_input_as_handled()
		return

	if _current_screen == Screen.GARAGE:
		if InputMap.has_action("pause") and event.is_action_pressed("pause"):
			_launch_custom_garage_race()
			get_viewport().set_input_as_handled()
			return


func _toggle_stats_view() -> void:
	_show_hard_stats = not _show_hard_stats
	match _current_screen:
		Screen.WEIGHT:
			_refresh_weight_details(_focused_weight_idx, true)
		Screen.TIER:
			_refresh_tier_details(_focused_tier_num, true)
		Screen.GARAGE:
			_refresh_garage_ui(true)


func _get_focused_garage_slot_index() -> int:
	var owner := get_viewport().gui_get_focus_owner() if get_viewport() != null else null
	if owner == null:
		return -1
	for i in _garage_slot_buttons.size():
		if _garage_slot_buttons[i] == owner:
			return i
	return -1


func _go_back() -> void:
	match _current_screen:
		Screen.MODE:
			GameState.skip_title_screen = false
			_show_screen(Screen.TITLE)
		Screen.TRACK:
			_show_screen(Screen.MODE)
		Screen.WEIGHT:
			_show_screen(Screen.TRACK)
		Screen.TIER, Screen.GARAGE:
			_show_screen(Screen.WEIGHT)


func _show_screen(screen: Screen) -> void:
	_current_screen = screen
	_title_box.visible = (screen == Screen.TITLE)
	_mode_box.visible = (screen == Screen.MODE)
	_track_box.visible = (screen == Screen.TRACK)
	_weight_box.visible = (screen == Screen.WEIGHT)
	_tier_box.visible = (screen == Screen.TIER)
	_garage_box.visible = (screen == Screen.GARAGE)

	match screen:
		Screen.TITLE:
			_footer_label.text = "START / A / CLICK: Begin"
		Screen.MODE:
			_footer_label.text = "D-Pad / Stick: Navigate   |   A: Select   |   B: Back"
			_refresh_control_style_ui()
			_refresh_telemetry_button()
			if GameState.custom_build_mode and _btn_custom_garage != null:
				_btn_custom_garage.grab_focus()
			else:
				_btn_quick_race.grab_focus()
		Screen.TRACK:
			_footer_label.text = "D-Pad / Stick: Select Track   |   A: Confirm   |   X / R: Re-roll Random   |   B: Back"
			_refresh_track_preview(_focused_track_idx)
			var idx := clampi(_focused_track_idx, 0, _track_buttons.size() - 1)
			_track_buttons[idx].grab_focus()
		Screen.WEIGHT:
			_weight_hdr_label.text = "SELECT CHASSIS" if GameState.custom_build_mode else "SELECT WEIGHT CLASS"
			_footer_label.text = "D-Pad / Stick: Choose Chassis   |   A: Confirm   |   X: Toggle Stats   |   B: Back"
			_refresh_weight_details(_focused_weight_idx, true)
			var idx := clampi(_focused_weight_idx, 0, _weight_buttons.size() - 1)
			_weight_buttons[idx].grab_focus()
		Screen.TIER:
			_footer_label.text = "D-Pad / Stick: Choose Tech Tier   |   A: Launch Race   |   X: Toggle Stats   |   B: Back"
			_refresh_tier_button_badges()
			_refresh_tier_details(_focused_tier_num, true)
			var idx := clampi(_focused_tier_num - 1, 0, _tier_buttons.size() - 1)
			_tier_buttons[idx].grab_focus()
		Screen.GARAGE:
			_footer_label.text = "Up/Down: Slot   |   Left/Right: Swap Tier   |   A: Next   |   X: Toggle Stats   |   Start: Launch   |   B: Back"
			_refresh_garage_ui(true)
			if not _garage_slot_buttons.is_empty():
				_garage_slot_buttons[0].grab_focus()


# ---------------------------------------------------------------------------
# Track Screen Logic
# ---------------------------------------------------------------------------
func _refresh_track_preview(track_idx: int) -> void:
	_focused_track_idx = clampi(track_idx, 0, GameState.get_track_option_count() - 1)
	var info: Dictionary = GameState.get_track_info(_focused_track_idx)
	var t_type: int = int(info["track_type"])
	var seed_val: int = int(info["seed"])
	var is_random: bool = bool(info.get("is_random", false))

	_track_name_label.text = str(info["name"])
	_track_blurb_label.text = str(info["blurb"])
	_btn_reroll.visible = is_random

	var cache_key := "%d_%d" % [t_type, seed_val]
	var geom: Dictionary
	if _preview_cache.has(cache_key):
		geom = _preview_cache[cache_key]
	else:
		geom = _preview_track.build_preview_geometry(seed_val, t_type)
		_preview_cache[cache_key] = geom

	var outer_pts: PackedVector2Array = geom.get("outer", PackedVector2Array())
	var inner_pts: PackedVector2Array = geom.get("inner", PackedVector2Array())
	var start_pt: Vector2 = geom.get("start", Vector2.ZERO)
	var length_km: float = float(geom.get("length_px", 0.0)) / (16.0 * 1000.0)
	var turn_deg: float = float(geom.get("total_turn_deg", 0.0))
	var type_label: String = _preview_track.get_track_type_label(t_type)

	_track_meta_label.text = "%s   |   Seed #%d   |   %.2f km   |   %.0f° Total Turn" % [
		type_label, seed_val, length_km, turn_deg
	]
	if _track_preview != null and _track_preview.has_method("set_preview_geometry"):
		_track_preview.set_preview_geometry(outer_pts, inner_pts, start_pt)


func _refresh_telemetry_button() -> void:
	if _btn_telemetry_toggle != null:
		_btn_telemetry_toggle.text = "Show Telemetry: %s" % ("ON" if GameState.show_telemetry else "OFF")


func _refresh_control_style_ui() -> void:
	if _btn_control_style != null:
		_btn_control_style.text = "Control Style: %s" % GameState.get_control_style_name()
	if _control_style_desc_label != null:
		_control_style_desc_label.text = GameState.get_control_style_description()


func _on_reroll_pressed() -> void:
	GameState.reroll_random_track()
	_refresh_track_preview(GameState.RANDOM_TRACK_INDEX)


func _on_track_selected(track_idx: int) -> void:
	GameState.selected_track_index = clampi(track_idx, 0, GameState.get_track_option_count() - 1)
	_focused_track_idx = GameState.selected_track_index
	_show_screen(Screen.WEIGHT)


# ---------------------------------------------------------------------------
# Weight / Chassis Select Logic
# ---------------------------------------------------------------------------
func _refresh_weight_details(weight_idx: int, instant: bool = false) -> void:
	_focused_weight_idx = clampi(weight_idx, 0, 2)
	var preview_tier := GameState.selected_tech_tier if not GameState.custom_build_mode else 1
	var stats: Dictionary = GameState.compute_ship_stats(_focused_weight_idx, preview_tier)
	_weight_title_label.text = GameState.SIZE_DISPLAY_NAMES[_focused_weight_idx]
	_weight_blurb_label.text = GameState.SIZE_BLURBS[_focused_weight_idx]
	if not stats.is_empty():
		_apply_stat_bars(_weight_bars, stats, instant)


func _on_weight_selected(weight_idx: int) -> void:
	GameState.selected_weight_class = clampi(weight_idx, 0, 2)
	_focused_weight_idx = GameState.selected_weight_class
	if GameState.custom_build_mode:
		_show_screen(Screen.GARAGE)
	else:
		_show_screen(Screen.TIER)


# ---------------------------------------------------------------------------
# Standard Quick-Pick Tech Tier Logic
# ---------------------------------------------------------------------------
func _refresh_tier_button_badges() -> void:
	for t_idx in range(4):
		var tier_num := t_idx + 1
		var stats: Dictionary = GameState.compute_ship_stats(GameState.selected_weight_class, tier_num)
		var badge_txt := ""
		if not stats.is_empty():
			badge_txt = "   [%s %d]" % [str(stats["league"]), int(stats["pi"])]
		_tier_buttons[t_idx].text = "%s%s" % [GameState.TIER_NAMES[t_idx], badge_txt]


func _refresh_tier_details(tier_num: int, instant: bool = false) -> void:
	_focused_tier_num = clampi(tier_num, 1, 4)
	var track_info: Dictionary = GameState.get_active_track_info()
	var weight_name := GameState.SIZE_DISPLAY_NAMES[GameState.selected_weight_class]
	var stats: Dictionary = GameState.compute_ship_stats(GameState.selected_weight_class, _focused_tier_num)

	_tier_header_label.text = "%s   •   %s   •   %s" % [
		str(track_info["name"]),
		weight_name,
		GameState.TIER_NAMES[_focused_tier_num - 1],
	]
	_tier_blurb_label.text = GameState.TIER_BLURBS[_focused_tier_num - 1]

	if not stats.is_empty():
		_apply_league_badge(_tier_badge, stats)
		_apply_stat_bars(_tier_bars, stats, instant)
		_update_league_record_label(_tier_record_label, str(stats["league"]))


func _on_tier_selected(tier_num: int) -> void:
	GameState.set_standard_loadout(GameState.selected_weight_class, tier_num)
	GameState.launched_from_menu = true
	GameState.skip_title_screen = true
	get_tree().change_scene_to_file("res://level.tscn")


# ---------------------------------------------------------------------------
# Custom Garage (Build-a-Drone) Logic
# ---------------------------------------------------------------------------
func _step_garage_slot(slot_idx: int, delta_dir: int) -> void:
	match slot_idx:
		0: # Hull (1..4)
			GameState.selected_hull_tier = ((GameState.selected_hull_tier - 1 + delta_dir + 4) % 4) + 1
		1: # Main Thruster (1..4)
			GameState.selected_engine_tier = ((GameState.selected_engine_tier - 1 + delta_dir + 4) % 4) + 1
		2: # RCS (1..4)
			GameState.selected_rcs_tier = ((GameState.selected_rcs_tier - 1 + delta_dir + 4) % 4) + 1
		3: # Coolant / HMS (0=None .. 4)
			GameState.selected_hms_tier = (GameState.selected_hms_tier + delta_dir + 5) % 5
	_refresh_garage_ui(false)


func _refresh_garage_ui(instant: bool = false) -> void:
	var s := GameState.selected_weight_class
	var ht := clampi(GameState.selected_hull_tier, 1, 4)
	var et := clampi(GameState.selected_engine_tier, 1, 4)
	var rt := clampi(GameState.selected_rcs_tier, 1, 4)
	var ct := clampi(GameState.selected_hms_tier, 0, 4)

	var track_info: Dictionary = GameState.get_active_track_info()
	_garage_header_label.text = "%s   •   %s" % [str(track_info["name"]), GameState.SIZE_DISPLAY_NAMES[s]]

	var stats: Dictionary = GameState.compute_custom_ship_stats(s, ht, et, rt, ct)
	if stats.is_empty():
		return

	_garage_slot_buttons[0].text = "HULL          [T%d] %s" % [ht, str(stats["hull_name"])]
	_garage_slot_buttons[1].text = "THRUSTER      [T%d] %s" % [et, str(stats["engine_name"])]
	_garage_slot_buttons[2].text = "RCS           [T%d] %s" % [rt, str(stats["rcs_name"])]
	if ct == 0:
		_garage_slot_buttons[3].text = "COOLANT       None (Uncooled)"
	else:
		_garage_slot_buttons[3].text = "COOLANT       [T%d] %s" % [ct, str(stats["hms_name"])]

	_apply_league_badge(_garage_badge, stats)
	_apply_stat_bars(_garage_bars, stats, instant)
	_update_league_record_label(_garage_record_label, str(stats["league"]))

	if ct == 0:
		_garage_note_label.text = "Uncooled build: lighter chassis — Main Engine melts in %.1f s of Overburn." % float(stats["engine_melt_time_s"])
		_garage_note_label.add_theme_color_override("font_color", Color(1.0, 0.58, 0.24, 0.95))
	else:
		_garage_note_label.text = "D-Pad Left/Right swaps tiers (wraps around) — press X for full hard stats."
		_garage_note_label.add_theme_color_override("font_color", Color(0.70, 0.86, 0.98, 0.85))


func _on_garage_slot_activated(slot_idx: int) -> void:
	# Option A: pressing A advances cleanly down to the next slot (and onto LAUNCH RACE)
	if slot_idx < 3 and slot_idx + 1 < _garage_slot_buttons.size():
		_garage_slot_buttons[slot_idx + 1].grab_focus()
	elif _garage_launch_btn != null:
		_garage_launch_btn.grab_focus()


func _launch_custom_garage_race() -> void:
	GameState.launched_from_menu = true
	GameState.skip_title_screen = true
	get_tree().change_scene_to_file("res://level.tscn")


# ---------------------------------------------------------------------------
# Shared Forza Badge, Stat Bars & Per-League Record Helpers
# ---------------------------------------------------------------------------
func _apply_league_badge(badge: Dictionary, stats: Dictionary) -> void:
	var league: String = str(stats["league"])
	var pi: int = int(stats["pi"])
	var col: Color = stats["league_color"] as Color
	var code: String = str(stats["build_code"])

	var box_panel: PanelContainer = badge["letter_panel"]
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.corner_radius_top_left = 6
	sb.corner_radius_top_right = 6
	sb.corner_radius_bottom_right = 6
	sb.corner_radius_bottom_left = 6
	sb.content_margin_left = 14.0
	sb.content_margin_right = 14.0
	sb.content_margin_top = 4.0
	sb.content_margin_bottom = 4.0
	box_panel.add_theme_stylebox_override("panel", sb)

	var letter_lbl: Label = badge["letter_label"]
	letter_lbl.text = league

	var pi_lbl: Label = badge["pi_label"]
	pi_lbl.text = "%d" % pi
	pi_lbl.add_theme_color_override("font_color", col.lightened(0.25))

	var title_lbl: Label = badge["title_label"]
	title_lbl.text = "UNLIMITED CLASS" if league == "X" else "%s LEAGUE" % league

	var code_lbl: Label = badge["code_label"]
	code_lbl.text = "BUILD %s" % code


func _format_hard_stats_text(stats: Dictionary) -> String:
	var hms_tier := int(stats.get("hms_tier", 1))
	var thermal_block := ""
	if hms_tier <= 0:
		thermal_block = (
			"THERMAL:    NONE (Uncooled — 0 kW Rad / 0 kW Xfer)\n"
			+ "OVERBURN:   %.0f kW   |   MELT TIME: %.2f s"
		) % [float(stats["overburn_heat_kw"]), float(stats["engine_melt_time_s"])]
	else:
		thermal_block = (
			"THERMAL:    %.0f kW OB  |  %.1f kW Rad  |  %.0f kW Xfer\n"
			+ "HEAT BUS:   %.0f kJ Capacity"
		) % [
			float(stats["overburn_heat_kw"]),
			float(stats["max_cool_kw"]),
			float(stats["transfer_rate_kw"]),
			float(stats["heat_cap_kj"]),
		]

	return (
		"MASS:       %.1f kg Wet  /  %.1f kg Dry\n"
		+ "FUEL:       %.0f kg  (%.1f s Full Burn @ %.0f s Isp)\n"
		+ "THRUST:     %.2f kN   |   OB: %.2f kN\n"
		+ "ACCEL:      %.2f → %.2f G   |   OB: %.2f → %.2f G  (Wet→Dry)\n"
		+ "ATTITUDE:   %.1f rad/s²  |  %.2f kN·m  |  180°: %.2f s\n"
		+ "DURABILITY: %.2f× Hull  (Shear %.0f G / Axial %.0f G)\n"
		+ "%s"
	) % [
		float(stats["wet_mass"]),
		float(stats["dry_mass"]),
		float(stats["fuel_cap"]),
		float(stats["burn_time_s"]),
		float(stats["isp"]),
		float(stats["max_thrust_kn"]),
		float(stats["overburn_thrust_kn"]),
		float(stats["accel_wet_g"]),
		float(stats["accel_dry_g"]),
		float(stats["overburn_accel_wet_g"]),
		float(stats["overburn_accel_dry_g"]),
		float(stats["turn_wet_rad_s2"]),
		float(stats["rcs_torque_nm"]) / 1000.0,
		float(stats["flip_180_s"]),
		float(stats["hull_strength_mult"]),
		float(stats["truss_shear_g"]),
		float(stats["truss_axial_g"]),
		thermal_block,
	]


func _apply_stat_bars(bars: Dictionary, stats: Dictionary, instant: bool) -> void:
	if bars.has("accel"):
		bars["accel"].set_value(float(stats["accel_bar"]), instant)
	if bars.has("turn"):
		bars["turn"].set_value(float(stats["turn_bar"]), instant)
	if bars.has("thermal"):
		bars["thermal"].set_value(float(stats["thermal_bar"]), instant)
	if bars.has("durability"):
		bars["durability"].set_value(float(stats["durability_bar"]), instant)
	if bars.has("hard_label"):
		(bars["hard_label"] as Label).text = _format_hard_stats_text(stats)
	if bars.has("bars_box"):
		(bars["bars_box"] as Control).visible = not _show_hard_stats
	if bars.has("hard_panel"):
		(bars["hard_panel"] as Control).visible = _show_hard_stats
	if bars.has("toggle_btn"):
		(bars["toggle_btn"] as Button).text = "[X] Show Stat Bars" if _show_hard_stats else "[X] Show Hard Stats"


func _update_league_record_label(lbl: Label, league: String) -> void:
	var best: Dictionary = GameState.get_best_time_for_league(GameState.selected_track_index, league)
	if not best.is_empty():
		var code_str := str(best.get("build_code", ""))
		var suffix := (" [%s]" % code_str) if not code_str.is_empty() else ""
		lbl.text = "BEST (%s LEAGUE):  %s  —  %s%s" % [
			league,
			GameState.format_time(float(best["time"])),
			str(best.get("ship_class", "")),
			suffix,
		]
		lbl.add_theme_color_override("font_color", Color(0.35, 1.0, 0.68, 1.0))
	else:
		lbl.text = "BEST (%s LEAGUE):  --:--.--  (No Record Yet)" % league
		lbl.add_theme_color_override("font_color", Color(0.70, 0.85, 0.96, 0.88))


# ---------------------------------------------------------------------------
# UI Construction Helpers
# ---------------------------------------------------------------------------
func _make_panel_style(border_col: Color = Color(0.25, 0.75, 1.0, 0.45)) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.06, 0.10, 0.84)
	sb.border_width_left = 1
	sb.border_width_top = 1
	sb.border_width_right = 1
	sb.border_width_bottom = 1
	sb.border_color = border_col
	sb.corner_radius_top_left = 8
	sb.corner_radius_top_right = 8
	sb.corner_radius_bottom_right = 8
	sb.corner_radius_bottom_left = 8
	sb.content_margin_left = 24.0
	sb.content_margin_top = 20.0
	sb.content_margin_right = 24.0
	sb.content_margin_bottom = 20.0
	return sb


func _make_menu_button(text: String, min_size: Vector2 = Vector2(280.0, 48.0)) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = min_size
	btn.add_theme_font_size_override("font_size", 20)
	return btn


func _create_league_badge_widget(parent: Node) -> Dictionary:
	var container := PanelContainer.new()
	var panel_sb := _make_panel_style(Color(0.30, 0.62, 0.90, 0.50))
	panel_sb.content_margin_left = 14.0
	panel_sb.content_margin_right = 14.0
	panel_sb.content_margin_top = 10.0
	panel_sb.content_margin_bottom = 10.0
	container.add_theme_stylebox_override("panel", panel_sb)
	parent.add_child(container)

	var hbox := HBoxContainer.new()
	hbox.alignment = BoxContainer.ALIGNMENT_BEGIN
	hbox.add_theme_constant_override("separation", 16)
	container.add_child(hbox)

	var letter_panel := PanelContainer.new()
	letter_panel.custom_minimum_size = Vector2(56.0, 52.0)
	hbox.add_child(letter_panel)

	var letter_label := Label.new()
	letter_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	letter_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	letter_label.add_theme_font_size_override("font_size", 32)
	letter_label.add_theme_color_override("font_color", Color(0.04, 0.06, 0.10, 1.0))
	letter_label.text = "D"
	letter_panel.add_child(letter_label)

	var pi_label := Label.new()
	pi_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	pi_label.add_theme_font_size_override("font_size", 34)
	pi_label.text = "100"
	hbox.add_child(pi_label)

	var meta_v := VBoxContainer.new()
	meta_v.alignment = BoxContainer.ALIGNMENT_CENTER
	meta_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	meta_v.add_theme_constant_override("separation", 2)
	hbox.add_child(meta_v)

	var title_label := Label.new()
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	title_label.add_theme_font_size_override("font_size", 18)
	title_label.add_theme_color_override("font_color", Color(0.92, 0.97, 1.0, 0.96))
	title_label.text = "D LEAGUE"
	meta_v.add_child(title_label)

	var code_label := Label.new()
	code_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	code_label.add_theme_font_size_override("font_size", 13)
	code_label.add_theme_color_override("font_color", Color(0.62, 0.78, 0.92, 0.85))
	code_label.text = "BUILD S-1111"
	meta_v.add_child(code_label)

	return {
		"root": container,
		"letter_panel": letter_panel,
		"letter_label": letter_label,
		"pi_label": pi_label,
		"title_label": title_label,
		"code_label": code_label,
	}


func _create_stat_bars_block(parent: Node) -> Dictionary:
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 8)
	parent.add_child(outer)

	var bars_box := VBoxContainer.new()
	bars_box.add_theme_constant_override("separation", 10)
	outer.add_child(bars_box)

	var specs := [
		{"key": "accel", "label": "ACCEL", "color": Color(0.24, 0.80, 1.00, 1.0)},
		{"key": "turn", "label": "TURN", "color": Color(0.28, 0.94, 0.62, 1.0)},
		{"key": "thermal", "label": "THERMAL", "color": Color(1.00, 0.58, 0.18, 1.0)},
		{"key": "durability", "label": "DURABILITY", "color": Color(0.72, 0.62, 1.00, 1.0)},
	]

	var result := {"bars_box": bars_box}
	for spec in specs:
		var bar := Control.new()
		bar.set_script(StatBarScript)
		bar.stat_label = str(spec["label"])
		bar.bar_color = spec["color"] as Color
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bars_box.add_child(bar)
		result[str(spec["key"])] = bar

	var hard_panel := PanelContainer.new()
	var hard_sb := _make_panel_style(Color(0.26, 0.50, 0.72, 0.55))
	hard_sb.bg_color = Color(0.03, 0.05, 0.09, 0.90)
	hard_sb.content_margin_left = 14.0
	hard_sb.content_margin_right = 14.0
	hard_sb.content_margin_top = 10.0
	hard_sb.content_margin_bottom = 10.0
	hard_panel.add_theme_stylebox_override("panel", hard_sb)
	hard_panel.visible = false
	outer.add_child(hard_panel)

	var hard_label := Label.new()
	hard_label.add_theme_font_size_override("font_size", 14)
	hard_label.add_theme_color_override("font_color", Color(0.88, 0.96, 1.0, 0.96))
	hard_panel.add_child(hard_label)

	var toggle_row := HBoxContainer.new()
	toggle_row.alignment = BoxContainer.ALIGNMENT_END
	outer.add_child(toggle_row)

	var toggle_btn := Button.new()
	toggle_btn.text = "[X] Show Hard Stats"
	toggle_btn.focus_mode = Control.FOCUS_NONE
	toggle_btn.custom_minimum_size = Vector2(180.0, 30.0)
	toggle_btn.add_theme_font_size_override("font_size", 13)
	toggle_btn.pressed.connect(_toggle_stats_view)
	toggle_row.add_child(toggle_btn)

	result["hard_panel"] = hard_panel
	result["hard_label"] = hard_label
	result["toggle_btn"] = toggle_btn
	return result


func _build_ui() -> void:
	# Background Milky Way + subtle dark scrim so menu text pops crisply
	var bg := TextureRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.texture = load("res://resources/milky_way/milky-way-3.jpg") as Texture2D
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	bg.modulate = Color(0.55, 0.62, 0.75, 1.0)
	add_child(bg)

	var scrim := ColorRect.new()
	scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	scrim.color = Color(0.02, 0.04, 0.08, 0.45)
	add_child(scrim)

	# --- 1. TITLE SCREEN ---
	_title_box = VBoxContainer.new()
	_title_box.set_anchors_preset(Control.PRESET_CENTER)
	_title_box.offset_left = -420.0
	_title_box.offset_right = 420.0
	_title_box.offset_top = -140.0
	_title_box.offset_bottom = 140.0
	_title_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_title_box.add_theme_constant_override("separation", 24)
	add_child(_title_box)

	var title_lbl := Label.new()
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_lbl.add_theme_font_size_override("font_size", 78)
	title_lbl.add_theme_color_override("font_color", Color(0.86, 0.96, 1.0, 1.0))
	title_lbl.add_theme_color_override("font_outline_color", Color(0.05, 0.35, 0.70, 0.9))
	title_lbl.add_theme_constant_override("outline_size", 8)
	title_lbl.text = "SPAAAAAAAAAACE"
	_title_box.add_child(title_lbl)

	var sub_lbl := Label.new()
	sub_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub_lbl.add_theme_font_size_override("font_size", 22)
	sub_lbl.add_theme_color_override("font_color", Color(0.58, 0.85, 1.0, 0.92))
	sub_lbl.text = "Zero-G Newtonian Orbital Racing"
	_title_box.add_child(sub_lbl)

	_press_start_label = Label.new()
	_press_start_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_press_start_label.add_theme_font_size_override("font_size", 30)
	_press_start_label.add_theme_color_override("font_color", Color(0.35, 1.0, 0.72, 1.0))
	_press_start_label.text = "PRESS START"
	_title_box.add_child(_press_start_label)

	# --- 2. MODE SELECT (Standard Quick-Pick vs Custom Build-a-Drone Garage) ---
	_mode_box = PanelContainer.new()
	_mode_box.set_anchors_preset(Control.PRESET_CENTER)
	_mode_box.offset_left = -270.0
	_mode_box.offset_right = 270.0
	_mode_box.offset_top = -270.0
	_mode_box.offset_bottom = 270.0
	_mode_box.add_theme_stylebox_override("panel", _make_panel_style())
	add_child(_mode_box)

	var mode_v := VBoxContainer.new()
	mode_v.alignment = BoxContainer.ALIGNMENT_CENTER
	mode_v.add_theme_constant_override("separation", 14)
	_mode_box.add_child(mode_v)

	var mode_title := Label.new()
	mode_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	mode_title.add_theme_font_size_override("font_size", 32)
	mode_title.add_theme_color_override("font_color", Color(0.86, 0.96, 1.0, 1.0))
	mode_title.text = "SELECT MODE"
	mode_v.add_child(mode_title)

	_btn_quick_race = _make_menu_button("Quick Race (Standard Drones)", Vector2(410.0, 54.0))
	_btn_quick_race.pressed.connect(func() -> void:
		GameState.custom_build_mode = false
		_show_screen(Screen.TRACK)
	)
	mode_v.add_child(_btn_quick_race)

	_btn_custom_garage = _make_menu_button("Custom Garage (Build-a-Drone)", Vector2(410.0, 54.0))
	_btn_custom_garage.pressed.connect(func() -> void:
		GameState.custom_build_mode = true
		_show_screen(Screen.TRACK)
	)
	mode_v.add_child(_btn_custom_garage)

	_btn_control_style = _make_menu_button("Control Style: Point", Vector2(410.0, 48.0))
	_btn_control_style.pressed.connect(func() -> void:
		GameState.cycle_control_style()
		_refresh_control_style_ui()
	)
	mode_v.add_child(_btn_control_style)

	_control_style_desc_label = Label.new()
	_control_style_desc_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_control_style_desc_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_control_style_desc_label.custom_minimum_size = Vector2(410.0, 38.0)
	_control_style_desc_label.add_theme_font_size_override("font_size", 14)
	_control_style_desc_label.add_theme_color_override("font_color", Color(0.66, 0.86, 1.0, 0.92))
	mode_v.add_child(_control_style_desc_label)

	_btn_telemetry_toggle = _make_menu_button("Show Telemetry: OFF", Vector2(410.0, 46.0))
	_btn_telemetry_toggle.pressed.connect(func() -> void:
		GameState.toggle_telemetry()
		_refresh_telemetry_button()
	)
	mode_v.add_child(_btn_telemetry_toggle)

	_btn_quit = _make_menu_button("Quit", Vector2(410.0, 46.0))
	_btn_quit.pressed.connect(func() -> void: get_tree().quit())
	mode_v.add_child(_btn_quit)

	# --- 3. TRACK SELECT ---
	_track_box = PanelContainer.new()
	_track_box.set_anchors_preset(Control.PRESET_CENTER)
	_track_box.offset_left = -520.0
	_track_box.offset_right = 520.0
	_track_box.offset_top = -290.0
	_track_box.offset_bottom = 290.0
	_track_box.add_theme_stylebox_override("panel", _make_panel_style())
	add_child(_track_box)

	var track_outer := VBoxContainer.new()
	track_outer.add_theme_constant_override("separation", 16)
	_track_box.add_child(track_outer)

	var track_hdr := Label.new()
	track_hdr.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	track_hdr.add_theme_font_size_override("font_size", 30)
	track_hdr.text = "SELECT TRACK"
	track_outer.add_child(track_hdr)

	var track_cols := HBoxContainer.new()
	track_cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	track_cols.add_theme_constant_override("separation", 24)
	track_outer.add_child(track_cols)

	var track_list := VBoxContainer.new()
	track_list.custom_minimum_size = Vector2(330.0, 0.0)
	track_list.add_theme_constant_override("separation", 10)
	track_cols.add_child(track_list)

	_track_buttons.clear()
	for i in range(GameState.get_track_option_count()):
		var info := GameState.get_track_info(i)
		var btn_label := "%d. %s" % [i + 1, str(info["name"])]
		var btn := _make_menu_button(btn_label, Vector2(320.0, 52.0))
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.focus_entered.connect(_refresh_track_preview.bind(i))
		btn.mouse_entered.connect(_refresh_track_preview.bind(i))
		btn.pressed.connect(_on_track_selected.bind(i))
		track_list.add_child(btn)
		_track_buttons.append(btn)

	var track_right := VBoxContainer.new()
	track_right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	track_right.size_flags_vertical = Control.SIZE_EXPAND_FILL
	track_right.add_theme_constant_override("separation", 10)
	track_cols.add_child(track_right)

	_track_name_label = Label.new()
	_track_name_label.add_theme_font_size_override("font_size", 26)
	_track_name_label.add_theme_color_override("font_color", Color(0.85, 0.96, 1.0, 1.0))
	track_right.add_child(_track_name_label)

	_track_meta_label = Label.new()
	_track_meta_label.add_theme_font_size_override("font_size", 15)
	_track_meta_label.add_theme_color_override("font_color", Color(0.50, 0.85, 1.0, 0.95))
	track_right.add_child(_track_meta_label)

	var preview_script := load("res://track_preview.gd") as Script
	_track_preview = Control.new()
	_track_preview.name = "TrackPreview"
	_track_preview.set_script(preview_script)
	_track_preview.custom_minimum_size = Vector2(400.0, 290.0)
	_track_preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_track_preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	track_right.add_child(_track_preview)

	_track_blurb_label = Label.new()
	_track_blurb_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_track_blurb_label.add_theme_font_size_override("font_size", 15)
	_track_blurb_label.add_theme_color_override("font_color", Color(0.80, 0.90, 0.98, 0.92))
	track_right.add_child(_track_blurb_label)

	_btn_reroll = _make_menu_button("Re-roll Random Track  [X / R]", Vector2(280.0, 42.0))
	_btn_reroll.pressed.connect(_on_reroll_pressed)
	_btn_reroll.visible = false
	track_right.add_child(_btn_reroll)

	# --- 4. CHASSIS / WEIGHT CLASS SELECT (Visual Bars, 3 Chassis Options) ---
	_weight_box = PanelContainer.new()
	_weight_box.set_anchors_preset(Control.PRESET_CENTER)
	_weight_box.offset_left = -480.0
	_weight_box.offset_right = 480.0
	_weight_box.offset_top = -235.0
	_weight_box.offset_bottom = 235.0
	_weight_box.add_theme_stylebox_override("panel", _make_panel_style())
	add_child(_weight_box)

	var w_outer := VBoxContainer.new()
	w_outer.add_theme_constant_override("separation", 18)
	_weight_box.add_child(w_outer)

	_weight_hdr_label = Label.new()
	_weight_hdr_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_weight_hdr_label.add_theme_font_size_override("font_size", 30)
	_weight_hdr_label.text = "SELECT CHASSIS"
	w_outer.add_child(_weight_hdr_label)

	var w_cols := HBoxContainer.new()
	w_cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	w_cols.add_theme_constant_override("separation", 28)
	w_outer.add_child(w_cols)

	var w_list := VBoxContainer.new()
	w_list.custom_minimum_size = Vector2(300.0, 0.0)
	w_list.alignment = BoxContainer.ALIGNMENT_CENTER
	w_list.add_theme_constant_override("separation", 14)
	w_cols.add_child(w_list)

	_weight_buttons.clear()
	for i in range(3):
		var btn := _make_menu_button(GameState.SIZE_DISPLAY_NAMES[i], Vector2(290.0, 62.0))
		btn.focus_entered.connect(_refresh_weight_details.bind(i, false))
		btn.mouse_entered.connect(_refresh_weight_details.bind(i, false))
		btn.pressed.connect(_on_weight_selected.bind(i))
		w_list.add_child(btn)
		_weight_buttons.append(btn)

	var w_right := VBoxContainer.new()
	w_right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	w_right.alignment = BoxContainer.ALIGNMENT_CENTER
	w_right.add_theme_constant_override("separation", 16)
	w_cols.add_child(w_right)

	_weight_title_label = Label.new()
	_weight_title_label.add_theme_font_size_override("font_size", 26)
	_weight_title_label.add_theme_color_override("font_color", Color(0.85, 0.96, 1.0, 1.0))
	w_right.add_child(_weight_title_label)

	_weight_blurb_label = Label.new()
	_weight_blurb_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_weight_blurb_label.add_theme_font_size_override("font_size", 16)
	_weight_blurb_label.add_theme_color_override("font_color", Color(0.75, 0.90, 1.0, 0.95))
	w_right.add_child(_weight_blurb_label)

	_weight_bars = _create_stat_bars_block(w_right)

	# --- 5. STANDARD TECH TIER SELECT (Quick-Pick T1-T4 w/ Forza Badge & 4 Bars) ---
	_tier_box = PanelContainer.new()
	_tier_box.set_anchors_preset(Control.PRESET_CENTER)
	_tier_box.offset_left = -540.0
	_tier_box.offset_right = 540.0
	_tier_box.offset_top = -275.0
	_tier_box.offset_bottom = 275.0
	_tier_box.add_theme_stylebox_override("panel", _make_panel_style())
	add_child(_tier_box)

	var t_outer := VBoxContainer.new()
	t_outer.add_theme_constant_override("separation", 14)
	_tier_box.add_child(t_outer)

	var t_hdr := Label.new()
	t_hdr.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t_hdr.add_theme_font_size_override("font_size", 30)
	t_hdr.text = "STANDARD DRONE — SELECT TIER"
	t_outer.add_child(t_hdr)

	_tier_header_label = Label.new()
	_tier_header_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_tier_header_label.add_theme_font_size_override("font_size", 16)
	_tier_header_label.add_theme_color_override("font_color", Color(0.55, 0.85, 1.0, 0.95))
	t_outer.add_child(_tier_header_label)

	var t_cols := HBoxContainer.new()
	t_cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	t_cols.add_theme_constant_override("separation", 28)
	t_outer.add_child(t_cols)

	var t_list := VBoxContainer.new()
	t_list.custom_minimum_size = Vector2(390.0, 0.0)
	t_list.alignment = BoxContainer.ALIGNMENT_CENTER
	t_list.add_theme_constant_override("separation", 12)
	t_cols.add_child(t_list)

	_tier_buttons.clear()
	for t_idx in range(4):
		var tier_num := t_idx + 1
		var btn := _make_menu_button(GameState.TIER_NAMES[t_idx], Vector2(380.0, 58.0))
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.add_theme_font_size_override("font_size", 18)
		btn.focus_entered.connect(_refresh_tier_details.bind(tier_num, false))
		btn.mouse_entered.connect(_refresh_tier_details.bind(tier_num, false))
		btn.pressed.connect(_on_tier_selected.bind(tier_num))
		t_list.add_child(btn)
		_tier_buttons.append(btn)

	var t_right := VBoxContainer.new()
	t_right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t_right.alignment = BoxContainer.ALIGNMENT_CENTER
	t_right.add_theme_constant_override("separation", 14)
	t_cols.add_child(t_right)

	_tier_badge = _create_league_badge_widget(t_right)

	_tier_record_label = Label.new()
	_tier_record_label.add_theme_font_size_override("font_size", 18)
	t_right.add_child(_tier_record_label)

	_tier_bars = _create_stat_bars_block(t_right)

	_tier_blurb_label = Label.new()
	_tier_blurb_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tier_blurb_label.add_theme_font_size_override("font_size", 15)
	_tier_blurb_label.add_theme_color_override("font_color", Color(0.75, 0.90, 1.0, 0.92))
	t_right.add_child(_tier_blurb_label)

	# --- 6. CUSTOM GARAGE (BUILD-A-DRONE SCREEN) ---
	_garage_box = PanelContainer.new()
	_garage_box.set_anchors_preset(Control.PRESET_CENTER)
	_garage_box.offset_left = -580.0
	_garage_box.offset_right = 580.0
	_garage_box.offset_top = -285.0
	_garage_box.offset_bottom = 285.0
	_garage_box.add_theme_stylebox_override("panel", _make_panel_style(Color(0.32, 0.84, 1.0, 0.65)))
	add_child(_garage_box)

	var g_outer := VBoxContainer.new()
	g_outer.add_theme_constant_override("separation", 14)
	_garage_box.add_child(g_outer)

	var g_hdr := Label.new()
	g_hdr.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	g_hdr.add_theme_font_size_override("font_size", 30)
	g_hdr.text = "CUSTOM GARAGE — BUILD-A-DRONE"
	g_outer.add_child(g_hdr)

	_garage_header_label = Label.new()
	_garage_header_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_garage_header_label.add_theme_font_size_override("font_size", 16)
	_garage_header_label.add_theme_color_override("font_color", Color(0.55, 0.85, 1.0, 0.95))
	g_outer.add_child(_garage_header_label)

	var g_cols := HBoxContainer.new()
	g_cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	g_cols.add_theme_constant_override("separation", 28)
	g_outer.add_child(g_cols)

	var g_left := VBoxContainer.new()
	g_left.custom_minimum_size = Vector2(540.0, 0.0)
	g_left.alignment = BoxContainer.ALIGNMENT_CENTER
	g_left.add_theme_constant_override("separation", 12)
	g_cols.add_child(g_left)

	_garage_slot_buttons.clear()
	for slot_idx in range(4):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		g_left.add_child(row)

		var prev_btn := Button.new()
		prev_btn.text = "◀"
		prev_btn.custom_minimum_size = Vector2(44.0, 52.0)
		prev_btn.focus_mode = Control.FOCUS_NONE
		prev_btn.add_theme_font_size_override("font_size", 18)
		prev_btn.pressed.connect(_step_garage_slot.bind(slot_idx, -1))
		row.add_child(prev_btn)

		var slot_btn := Button.new()
		slot_btn.custom_minimum_size = Vector2(430.0, 52.0)
		slot_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slot_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		slot_btn.add_theme_font_size_override("font_size", 17)
		slot_btn.pressed.connect(_on_garage_slot_activated.bind(slot_idx))
		row.add_child(slot_btn)
		_garage_slot_buttons.append(slot_btn)

		var next_btn := Button.new()
		next_btn.text = "▶"
		next_btn.custom_minimum_size = Vector2(44.0, 52.0)
		next_btn.focus_mode = Control.FOCUS_NONE
		next_btn.add_theme_font_size_override("font_size", 18)
		next_btn.pressed.connect(_step_garage_slot.bind(slot_idx, 1))
		row.add_child(next_btn)

	_garage_launch_btn = _make_menu_button("LAUNCH RACE", Vector2(534.0, 56.0))
	_garage_launch_btn.add_theme_color_override("font_color", Color(0.40, 1.0, 0.72, 1.0))
	_garage_launch_btn.pressed.connect(_launch_custom_garage_race)
	g_left.add_child(_garage_launch_btn)

	# Wire explicit vertical focus chain and lock left/right on part rows so D-pad Left/Right
	# always cycles part tiers cleanly instead of shifting GUI focus sideways.
	for i in range(4):
		var b := _garage_slot_buttons[i]
		b.focus_neighbor_top = _garage_slot_buttons[i - 1].get_path() if i > 0 else _garage_launch_btn.get_path()
		b.focus_neighbor_bottom = _garage_slot_buttons[i + 1].get_path() if i < 3 else _garage_launch_btn.get_path()
		b.focus_neighbor_left = b.get_path()
		b.focus_neighbor_right = b.get_path()
	_garage_launch_btn.focus_neighbor_top = _garage_slot_buttons[3].get_path()
	_garage_launch_btn.focus_neighbor_bottom = _garage_slot_buttons[0].get_path()

	var g_right := VBoxContainer.new()
	g_right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g_right.alignment = BoxContainer.ALIGNMENT_CENTER
	g_right.add_theme_constant_override("separation", 16)
	g_cols.add_child(g_right)

	_garage_badge = _create_league_badge_widget(g_right)

	_garage_record_label = Label.new()
	_garage_record_label.add_theme_font_size_override("font_size", 18)
	g_right.add_child(_garage_record_label)

	_garage_bars = _create_stat_bars_block(g_right)

	_garage_note_label = Label.new()
	_garage_note_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_garage_note_label.add_theme_font_size_override("font_size", 14)
	g_right.add_child(_garage_note_label)

	# Bottom Footer Hint Bar
	_footer_label = Label.new()
	_footer_label.anchor_left = 0.0
	_footer_label.anchor_right = 1.0
	_footer_label.anchor_top = 1.0
	_footer_label.anchor_bottom = 1.0
	_footer_label.offset_top = -46.0
	_footer_label.offset_bottom = -14.0
	_footer_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_footer_label.add_theme_font_size_override("font_size", 16)
	_footer_label.add_theme_color_override("font_color", Color(0.70, 0.86, 1.0, 0.85))
	add_child(_footer_label)
