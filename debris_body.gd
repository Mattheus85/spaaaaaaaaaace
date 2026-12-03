extends RigidBody2D

# ---------------------------------------------------------------------------
# Zero-G Derelict Drone & Debris Body (Bounce-Once -> Drift Along Z-Axis)
# Handles both:
#   1) Single detached module chunks (sheared truss, engine, etc.)
#   2) Multi-part abandoned or uncontrollable derelict drones
#
# Behavior:
# - While `has_bounced == false`, stays live on the racing plane (Z = 1.0) on
#   its exact Newtonian velocity & spin.
# - On its FIRST physical impact (wall, racer, missile, etc.), runs exact
#   directional breakapart/rebound physics for any multi-part modules, then
#   disables 2D track collisions and drifts smoothly away along the Z-axis
#   behind the track (perspective scale = 1 / z_depth, dimmed into deep space).
# ---------------------------------------------------------------------------

const STANDARD_GRAVITY := 9.80665
const ShipModuleScript = preload("res://ship_module.gd")

var pixels_per_meter: float = 16.0
var impact_pulse_duration_s: float = 0.05
var tier_strength_multiplier: float = 1.0
var debris_restitution: float = 0.35
var debris_friction: float = 0.45

var has_bounced: bool = false
var z_depth: float = 1.0
var z_vel: float = 0.0
var max_z_depth: float = 7.0
var min_z_depth: float = 0.14

var visual_root: Node2D = null
# For multi-part derelict drones: each dict holds
#   "node", "collider", "name", "role", "mass", "inertia", "com_local_m",
#   "shear_g_limit", "axial_strength_multiplier", "axis_local"
var modular_entries: Array[Dictionary] = []
var collider_to_entry: Dictionary = {}
var spawn_callback: Callable = Callable()

var _prev_linear_velocity: Vector2 = Vector2.ZERO
var _prev_angular_velocity: float = 0.0
var _has_prev_velocity: bool = false
var _ccd_hold_frames: int = 0
var _impact_handled: bool = false


func _ready() -> void:
	gravity_scale = 0.0
	linear_damp = 0.0
	angular_damp = 0.0
	continuous_cd = RigidBody2D.CCD_MODE_CAST_RAY
	if visual_root == null:
		visual_root = get_node_or_null("VisualRoot") as Node2D
	if has_bounced:
		_apply_z_drift_state()
		_update_z_visuals()
	else:
		contact_monitor = true
		max_contacts_reported = 8


func ensure_visual_root() -> Node2D:
	if visual_root == null:
		visual_root = Node2D.new()
		visual_root.name = "VisualRoot"
		add_child(visual_root)
	return visual_root


func enter_z_drift(impact_speed_m_s: float = 6.0, custom_z_vel: float = 0.0, apply_scatter: bool = false) -> void:
	has_bounced = true
	_impact_handled = true
	if absf(custom_z_vel) > 0.0001:
		z_vel = custom_z_vel
	elif absf(z_vel) <= 0.0001:
		# Randomize direction (toward camera -Z or away into deep space +Z) and gentle drift rate
		var speed_boost := clampf(impact_speed_m_s * 0.006, 0.0, 0.10)
		var toward_camera := randf() < 0.5
		if toward_camera:
			z_vel = -(randf_range(0.06, 0.20) + speed_boost * 0.7)
		else:
			z_vel = randf_range(0.07, 0.24) + speed_boost

	if apply_scatter:
		# Subtle 3D glancing-impact scatter so tumbling pieces don't fly in uniform lockstep
		var angle_jitter := randf_range(-0.38, 0.38)
		linear_velocity = linear_velocity.rotated(angle_jitter) * randf_range(0.85, 1.18)
		angular_velocity += randf_range(-1.6, 1.6)

	_apply_z_drift_state()
	_update_z_visuals()


func _apply_z_drift_state() -> void:
	collision_layer = 0
	collision_mask = 0
	contact_monitor = false
	# Moving toward camera (-Z) passes in front of track; away (+Z) drops behind track
	z_index = 10 if z_vel < 0.0 else -5


func _update_z_visuals() -> void:
	if visual_root == null or not is_instance_valid(visual_root):
		return
	var clamped_z := maxf(z_depth, min_z_depth)
	var persp := clampf(1.0 / clamped_z, 0.12, 4.5)
	visual_root.scale = Vector2(persp, persp)
	if z_depth >= 1.0:
		# Drifting away into background space: subtle cooling dim + gentle distant fade
		var depth_t := clampf((z_depth - 1.0) / 3.5, 0.0, 1.0)
		var fade_a := clampf(1.0 - maxf(z_depth - 4.5, 0.0) / maxf(max_z_depth - 4.5, 0.5), 0.0, 1.0)
		visual_root.modulate = Color(
			lerpf(1.0, 0.52, depth_t),
			lerpf(1.0, 0.58, depth_t),
			lerpf(1.0, 0.70, depth_t),
			fade_a
		)
	else:
		# Drifting toward camera foreground: stays crisp, then fades smoothly past the lens
		var fade_a := clampf((z_depth - min_z_depth) / maxf(0.42 - min_z_depth, 0.05), 0.0, 1.0)
		visual_root.modulate = Color(1.0, 1.0, 1.0, fade_a)


func _process(delta: float) -> void:
	if not has_bounced:
		return
	z_depth += z_vel * delta
	_update_z_visuals()
	if z_depth >= max_z_depth or z_depth <= min_z_depth:
		queue_free()


func _integrate_forces(state: PhysicsDirectBodyState2D) -> void:
	if has_bounced or _impact_handled:
		return

	if not _has_prev_velocity:
		_prev_linear_velocity = state.linear_velocity
		_prev_angular_velocity = state.angular_velocity
		_has_prev_velocity = true
		return

	var contact_count := state.get_contact_count()
	if contact_count > 0:
		_impact_handled = true
		var ppm := maxf(pixels_per_meter, 0.001)
		var pulse_s := maxf(impact_pulse_duration_s, 0.005)
		var body_xform: Transform2D = state.transform
		var body_com_world: Vector2 = body_xform * center_of_mass

		var max_close_speed_m_s := 0.0
		var part_hits: Dictionary = {}

		for i in contact_count:
			var contact_world: Vector2 = state.get_contact_collider_position(i)
			var push_normal: Vector2 = state.get_contact_local_normal(i).normalized()
			if push_normal.length_squared() < 0.01:
				continue
			var r_body_px := contact_world - body_com_world
			var v_self_contact := _prev_linear_velocity + Vector2(
				-_prev_angular_velocity * r_body_px.y,
				_prev_angular_velocity * r_body_px.x
			)
			var v_other_contact: Vector2 = state.get_contact_collider_velocity_at_position(i)
			var v_rel_px := v_self_contact - v_other_contact
			var v_close_m_s := maxf(-v_rel_px.dot(push_normal), 0.0) / ppm
			max_close_speed_m_s = maxf(max_close_speed_m_s, v_close_m_s)

			if modular_entries.size() <= 1:
				continue

			var local_shape_idx := state.get_contact_local_shape(i)
			var owner_id := shape_find_owner(local_shape_idx)
			var col_node := shape_owner_get_owner(owner_id) as Node2D
			var entry: Dictionary = collider_to_entry.get(col_node, {})
			if entry.is_empty():
				continue
			var part_node: Node2D = entry["node"]
			if not is_instance_valid(part_node):
				continue

			var mass_factor := 1.0
			var other_obj := state.get_contact_collider_object(i)
			if other_obj is RigidBody2D:
				var m_other := maxf((other_obj as RigidBody2D).mass, 0.01)
				mass_factor = m_other / (maxf(mass, 0.1) + m_other)

			var local_g := ((v_close_m_s * mass_factor) / pulse_s) / STANDARD_GRAVITY
			var pid := part_node.get_instance_id()
			if not part_hits.has(pid) or local_g > float(part_hits[pid]["impact_g"]):
				part_hits[pid] = {
					"entry": entry,
					"impact_g": local_g,
					"contact_world": contact_world,
					"push_normal": push_normal,
					"v_other_contact": v_other_contact,
				}

		var detach_specs: Array[Dictionary] = []
		var shatter_all := false

		if modular_entries.size() > 1:
			for pid in part_hits.keys():
				var hit: Dictionary = part_hits[pid]
				var entry: Dictionary = hit["entry"]
				var impact_g: float = hit["impact_g"]
				var push_normal: Vector2 = hit["push_normal"]
				var axis_world := body_xform.basis_xform(entry["axis_local"] as Vector2).normalized()
				var axial := clampf(absf(push_normal.dot(axis_world)), 0.0, 1.0)
				var axial_mult := maxf(float(entry.get("axial_strength_multiplier", 1.0)), 1.0)
				var limit_g := float(entry["shear_g_limit"]) * tier_strength_multiplier * lerpf(1.0, axial_mult, axial * axial)
				if impact_g <= limit_g:
					continue

				if int(entry["role"]) == ShipModuleScript.ModuleRole.FUEL_TANK:
					shatter_all = true
					break

				var m_part := maxf(float(entry["mass"]), 0.5)
				var i_part := maxf(float(entry["inertia"]), 0.02)
				var part_com_world: Vector2 = body_xform * ((entry["com_local_m"] as Vector2) * ppm)
				var r_part_px := part_com_world - body_com_world
				var v_part_pre := _prev_linear_velocity + Vector2(
					-_prev_angular_velocity * r_part_px.y,
					_prev_angular_velocity * r_part_px.x
				)
				var contact_world: Vector2 = hit["contact_world"]
				var v_other_contact: Vector2 = hit["v_other_contact"]
				var r_tip_m := (contact_world - part_com_world) / ppm
				var v_tip_rel_m := (v_part_pre - v_other_contact) / ppm + Vector2(
					-_prev_angular_velocity * r_tip_m.y,
					_prev_angular_velocity * r_tip_m.x
				)

				var v_n := v_tip_rel_m.dot(push_normal)
				var r_cross_n := r_tip_m.cross(push_normal)
				var denom_n := (1.0 / m_part) + (r_cross_n * r_cross_n) / i_part
				var j_n := -(1.0 + debris_restitution) * minf(v_n, 0.0) / denom_n

				var tangent := Vector2(-push_normal.y, push_normal.x)
				var v_t := v_tip_rel_m.dot(tangent)
				var r_cross_t := r_tip_m.cross(tangent)
				var denom_t := (1.0 / m_part) + (r_cross_t * r_cross_t) / i_part
				var j_t := clampf(-v_t / denom_t, -debris_friction * j_n, debris_friction * j_n)

				var j_si := push_normal * j_n + tangent * j_t
				var v_debris_px := v_part_pre + (j_si / m_part) * ppm
				var w_debris := _prev_angular_velocity + r_tip_m.cross(j_si) / i_part

				detach_specs.append({
					"entry": entry,
					"v_debris_px": v_debris_px,
					"w_debris": w_debris,
					"push_normal": push_normal,
					"impact_speed": max_close_speed_m_s,
				})

		call_deferred(
			"_resolve_first_impact",
			shatter_all,
			detach_specs,
			state.linear_velocity,
			state.angular_velocity,
			max_close_speed_m_s
		)
	else:
		# Hold pre-CCD velocity briefly if Godot CCD pre-brakes 1 frame before reporting contact
		var dv_px := (state.linear_velocity - _prev_linear_velocity).length()
		var slowed := state.linear_velocity.length_squared() < _prev_linear_velocity.length_squared()
		if _ccd_hold_frames == 0 and slowed and dv_px > 24.0:
			_ccd_hold_frames = 2
		elif _ccd_hold_frames > 0:
			_ccd_hold_frames -= 1
			if _ccd_hold_frames == 0:
				_prev_linear_velocity = state.linear_velocity
				_prev_angular_velocity = state.angular_velocity
		else:
			_prev_linear_velocity = state.linear_velocity
			_prev_angular_velocity = state.angular_velocity


func _resolve_first_impact(
	shatter_all: bool,
	detach_specs: Array[Dictionary],
	post_vel_px: Vector2,
	post_ang_vel: float,
	impact_speed_m_s: float
) -> void:
	var ppm := maxf(pixels_per_meter, 0.001)

	if shatter_all and modular_entries.size() > 1:
		var body_com_world := global_transform * center_of_mass
		var all_entries := modular_entries.duplicate()
		for entry in all_entries:
			var part_node: Node2D = entry["node"]
			if not is_instance_valid(part_node):
				continue
			var part_com_world := global_transform * ((entry["com_local_m"] as Vector2) * ppm)
			var r_px := part_com_world - body_com_world
			var v_part := post_vel_px + Vector2(-post_ang_vel * r_px.y, post_ang_vel * r_px.x)
			var out_dir := r_px.normalized() if r_px.length_squared() > 0.1 else Vector2.RIGHT
			_spawn_child_z_piece(entry, v_part + out_dir * (3.0 * ppm), post_ang_vel, out_dir, impact_speed_m_s)
		queue_free()
		return

	for spec in detach_specs:
		var entry: Dictionary = spec["entry"]
		_spawn_child_z_piece(
			entry,
			spec["v_debris_px"] as Vector2,
			float(spec["w_debris"]),
			spec["push_normal"] as Vector2,
			float(spec["impact_speed"])
		)

	if modular_entries.is_empty() and not detach_specs.is_empty():
		queue_free()
		return

	enter_z_drift(impact_speed_m_s, 0.0, true)


func _spawn_child_z_piece(
	entry: Dictionary,
	v_debris_px: Vector2,
	w_debris: float,
	push_normal: Vector2,
	impact_speed_m_s: float
) -> void:
	var part_node: Node2D = entry["node"]
	if not is_instance_valid(part_node):
		return

	var col_poly: Node2D = entry.get("collider", null)
	if is_instance_valid(col_poly):
		collider_to_entry.erase(col_poly)
		if col_poly.get_parent() == self:
			remove_child(col_poly)
		col_poly.queue_free()
	modular_entries.erase(entry)

	var ppm := maxf(pixels_per_meter, 0.001)
	var part_world_xform := part_node.global_transform

	var piece := RigidBody2D.new()
	piece.set_script(get_script())
	piece.name = "%sDebris" % str(entry["name"])
	piece.pixels_per_meter = pixels_per_meter
	piece.mass = maxf(float(entry["mass"]), 0.5)
	piece.inertia = maxf(float(entry["inertia"]), 0.02) * ppm * ppm
	piece.global_position = part_world_xform.origin + push_normal * 1.5
	piece.global_rotation = part_world_xform.get_rotation()
	piece.linear_velocity = v_debris_px
	piece.angular_velocity = w_debris

	var vroot: Node2D = piece.ensure_visual_root()
	part_node.get_parent().remove_child(part_node)
	part_node.owner = null
	part_node.transform = Transform2D.IDENTITY
	vroot.add_child(part_node)

	var parent_node := get_parent()
	if parent_node != null:
		parent_node.add_child(piece)
		piece.enter_z_drift(impact_speed_m_s, 0.0, true)
		if spawn_callback.is_valid():
			spawn_callback.call(piece)
	else:
		piece.queue_free()
