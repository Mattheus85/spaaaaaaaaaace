extends Control

# ---------------------------------------------------------------------------
# Animated Visual Stat Bar (Forza-style, no hard numbers)
# Displays a crisp stat title on the left and a smoothly animated horizontal
# fill bar on the right scaled from global low (0.0) to global high (1.0).
# ---------------------------------------------------------------------------

@export var stat_label: String = "STAT"
@export var bar_color: Color = Color(0.28, 0.82, 1.0, 1.0)
@export var track_bg_color: Color = Color(0.08, 0.12, 0.18, 0.92)
@export var border_color: Color = Color(0.26, 0.44, 0.60, 0.65)
@export var label_width: float = 118.0
@export var font_size: int = 16

var _target_value: float = 0.0
var _display_value: float = 0.0
var _initialized: bool = false


func _ready() -> void:
	custom_minimum_size = Vector2(260.0, 28.0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_value(norm_value: float, instant: bool = false) -> void:
	_target_value = clampf(norm_value, 0.0, 1.0)
	if instant or not _initialized:
		_display_value = _target_value
		_initialized = true
	queue_redraw()


func _process(delta: float) -> void:
	if absf(_display_value - _target_value) > 0.001:
		var alpha := 1.0 - exp(-12.0 * delta)
		_display_value = lerpf(_display_value, _target_value, alpha)
		if absf(_display_value - _target_value) <= 0.001:
			_display_value = _target_value
		queue_redraw()


func _draw() -> void:
	var h := size.y
	var w := size.x
	if w <= label_width + 20.0 or h <= 8.0:
		return

	var font := ThemeDB.fallback_font
	if font != null:
		var text_size := font.get_string_size(stat_label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
		var text_y := (h + text_size.y * 0.65) * 0.5
		draw_string(font, Vector2(0.0, text_y), stat_label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(0.86, 0.94, 1.0, 0.95))

	var bar_x := label_width
	var bar_h := minf(h - 6.0, 18.0)
	var bar_y := (h - bar_h) * 0.5
	var bar_w := maxf(w - bar_x, 10.0)
	var bar_rect := Rect2(Vector2(bar_x, bar_y), Vector2(bar_w, bar_h))

	# Recessed bar track
	draw_rect(bar_rect, track_bg_color, true)

	# Subtle 25% / 50% / 75% divider ticks for instant visual scale reading
	for step_i in range(1, 4):
		var tx := bar_x + bar_w * (float(step_i) * 0.25)
		draw_line(Vector2(tx, bar_y + 2.0), Vector2(tx, bar_y + bar_h - 2.0), Color(0.35, 0.52, 0.68, 0.28), 1.0)

	# Smooth fill bar
	var pad := 2.0
	var inner_w := maxf(bar_w - pad * 2.0, 0.0)
	var inner_h := maxf(bar_h - pad * 2.0, 0.0)
	var fill_w := inner_w * clampf(_display_value, 0.0, 1.0)
	if fill_w > 0.5 and inner_h > 0.0:
		var fill_rect := Rect2(Vector2(bar_x + pad, bar_y + pad), Vector2(fill_w, inner_h))
		draw_rect(fill_rect, bar_color, true)
		# Crisp leading edge highlight
		var tip_w := minf(3.0, fill_w)
		var tip_rect := Rect2(Vector2(fill_rect.position.x + fill_w - tip_w, bar_y + pad), Vector2(tip_w, inner_h))
		draw_rect(tip_rect, Color(1.0, 1.0, 1.0, 0.65), true)

	draw_rect(bar_rect, border_color, false, 1.2)
