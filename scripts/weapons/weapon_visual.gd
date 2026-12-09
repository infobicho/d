class_name WeaponVisual
extends Node3D
## One rendered weapon: model + every procedural animation it needs.
##
## The Aim-Down-Sights pose is *computed* from the model's own iron sights instead of being
## hand-authored: the rear and front sight markers define a line, and the transform solves
## for the position that puts that line on the camera axis. Any weapon automatically gets a
## perfectly aligned sight picture, and swapping models never breaks the aim.


var data: WeaponData
var body: Node3D
var magazine: Node3D
var hands: Node3D
var pump: Node3D
var muzzle: Node3D
var eject_port: Node3D
var sight_rear: Node3D
var sight_front: Node3D

var hip_transform := Transform3D.IDENTITY
var ads_transform := Transform3D.IDENTITY

# Animation state
var ads_weight := 0.0
var switch_weight := 0.0
var bob_phase := 0.0
var bob_amount := 0.0
var reload_weight := 0.0
var pump_offset := 0.0
var pump_offset_target := 0.0

var _kick_pos := 0.0
var _kick_rot := 0.0
var _kick_vel_pos := 0.0
var _kick_vel_rot := 0.0
var _sway := Vector2.ZERO
var _sway_target := Vector2.ZERO
var _mag_rest := Transform3D.IDENTITY
var _pump_rest := Vector3.ZERO
var _reload_serial := 0
var _reload_progress := 0.0
var _reload_active := false
var _mag_visible := true
var _shell_in := 0.0
var _armed := false
## Socket mode: the weapon is positioned by an external socket (character hands) instead of
## by the first person hip/ADS offsets.
var socket_mode := false


func build(weapon: WeaponData, with_hands := true) -> bool:
	data = weapon
	var scene := load(weapon.model_path) as PackedScene
	if scene == null:
		push_error("WeaponVisual: missing model " + weapon.model_path)
		return false
	var inst := scene.instantiate()
	add_child(inst)
	body = _find(inst, "Body")
	magazine = _find(inst, "Magazine")
	hands = _find(inst, "Hands")
	pump = _find(inst, "Pump")
	muzzle = _find(inst, "Muzzle")
	eject_port = _find(inst, "EjectPort")
	sight_rear = _find(inst, "SightRear")
	sight_front = _find(inst, "SightFront")
	if hands != null:
		hands.visible = with_hands
	if pump != null:
		pump.visible = pump.get_child_count() > 0
		_pump_rest = pump.position
	if magazine != null:
		_mag_rest = magazine.transform
	# Hide helper markers if any importer turned them into meshes with a material.
	hip_transform = Transform3D(Basis.from_euler(
			Vector3(deg_to_rad(weapon.view_rotation_deg.x),
					deg_to_rad(weapon.view_rotation_deg.y),
					deg_to_rad(weapon.view_rotation_deg.z))), weapon.view_offset)
	ads_transform = _solve_ads_transform()
	_armed = body != null
	set_process(_armed)
	return _armed


func _find(root: Node, target: String) -> Node3D:
	if String(root.name) == target and root is Node3D:
		return root as Node3D
	for c in root.get_children():
		var r := _find(c, target)
		if r != null:
			return r
	return null


## Puts the iron sight line exactly on the camera axis (-Z), rear sight 135 mm from the eye.
func _solve_ads_transform() -> Transform3D:
	if sight_rear == null or sight_front == null:
		return hip_transform
	var rear := sight_rear.position
	var front := sight_front.position
	var dir := front - rear
	if dir.length() < 0.02:
		return hip_transform
	dir = dir.normalized()
	# The sight line must point along -Z in camera space. Use the minimal rotation from the
	# sight direction to the camera forward axis so the gun keeps its natural roll.
	var rot := Basis(Quaternion(dir, Vector3(0.0, 0.0, -1.0)))
	var eye_relief := 0.135
	var target_rear := Vector3(0.0, 0.0, -eye_relief)
	var origin := target_rear - rot * rear
	return Transform3D(rot, origin)


# =========================================================================================
#  Animation
# =========================================================================================

func kick(strength := 1.0) -> void:
	if data == null:
		return
	_kick_vel_pos += 1.35 * strength
	_kick_vel_rot += 6.0 * strength * data.view_kick_rot / 10.0


func add_sway(delta: Vector2) -> void:
	_sway_target += delta


func set_locomotion(speed: float, airborne: bool) -> void:
	var target := 0.0
	if not airborne:
		target = clampf(speed / 6.0, 0.0, 1.0)
	bob_amount = lerpf(bob_amount, target, 0.12)
	bob_phase += speed * 0.055


func set_switch(weight: float) -> void:
	switch_weight = clampf(weight, 0.0, 1.0)


## Drives the whole reload choreography on the view model: the gun rolls out of the way,
## the magazine falls out, a fresh one is slapped in, the bolt is worked when empty.
func play_reload(duration: float, _empty: bool, has_mag_drop: bool) -> void:
	_reload_serial += 1
	var serial := _reload_serial
	_reload_active = true
	_reload_progress = 0.0
	# Every event sits on the phase the weapon data declares, which is the same phase the
	# audio scheduler and the character animation use.
	var t_out := duration * data.reload_phase_out
	var t_in := duration * data.reload_phase_in
	var t_bolt := duration * data.reload_phase_bolt
	await _wait(maxf(0.02, t_out))
	if serial != _reload_serial:
		return
	if has_mag_drop and magazine != null:
		_mag_visible = false
		magazine.visible = false
	await _wait(maxf(0.05, t_in - t_out))
	if serial != _reload_serial:
		return
	if magazine != null:
		magazine.visible = true
		magazine.transform = _mag_rest.translated(Vector3(0, -0.10, 0))
		_mag_visible = true
	await _wait(maxf(0.05, t_bolt - t_in))
	if serial != _reload_serial:
		return
	await _wait(maxf(0.05, duration - t_bolt))
	if serial != _reload_serial:
		return
	_reload_active = false


func play_pump() -> void:
	pump_offset_target = 1.0
	await _wait(0.16)
	pump_offset_target = 0.0


## One shell pushed into the loading port: the gun rocks towards the port and back.
func play_shell_in() -> void:
	_shell_in = 1.0


func abort_reload() -> void:
	_reload_serial += 1
	_reload_active = false
	if magazine != null and not magazine.visible and _mag_visible:
		magazine.visible = true


func magazine_mesh() -> Mesh:
	if magazine == null:
		return null
	var mi := _first_mesh(magazine)
	return mi.mesh if mi != null else null


func magazine_material() -> Material:
	if magazine == null:
		return null
	var mi := _first_mesh(magazine)
	return mi.material_override if mi != null else null


func _first_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n
	for c in n.get_children():
		var r := _first_mesh(c)
		if r != null:
			return r
	return null


func _wait(t: float) -> void:
	# Pause aware, to stay in step with WeaponSystem._wait: both timelines must stop together.
	await get_tree().create_timer(t, false).timeout


## Grip marker position in weapon space (used by the character arm IK).
func grip_local(marker_name: String, fallback: Vector3) -> Vector3:
	var n := _find(self, marker_name)
	if n == null:
		return fallback
	return n.position


func _process(delta: float) -> void:
	if not _armed:
		return
	# Recoil spring (position and rotation) with critically damped return.
	var stiffness := 190.0
	var damping := 21.0
	_kick_vel_pos += (-stiffness * _kick_pos - damping * _kick_vel_pos) * delta
	_kick_pos += _kick_vel_pos * delta
	_kick_vel_rot += (-stiffness * _kick_rot - damping * _kick_vel_rot) * delta
	_kick_rot += _kick_vel_rot * delta

	_sway = _sway.lerp(_sway_target, clampf(delta * 9.0, 0.0, 1.0))
	_sway_target = _sway_target.lerp(Vector2.ZERO, clampf(delta * 7.0, 0.0, 1.0))

	# Reload pose: roll the weapon inward and dip it so the magazine well is visible.
	var reload_t := 0.0
	if _reload_active:
		reload_t = 1.0
	reload_weight = lerpf(reload_weight, reload_t, clampf(delta * 8.0, 0.0, 1.0))
	_shell_in = maxf(_shell_in - delta * 4.5, 0.0)

	var base := hip_transform.interpolate_with(ads_transform, ads_weight)
	if socket_mode:
		base = Transform3D.IDENTITY
	var bob := Vector3.ZERO
	if bob_amount > 0.001 and not socket_mode:
		var b := (1.0 - ads_weight * 0.75) * bob_amount
		bob = Vector3(sin(bob_phase * 2.0) * 0.012 * b,
				absf(cos(bob_phase)) * 0.014 * b, 0.0)

	var recoil := Vector3(0, _kick_rot * 0.0009, _kick_pos * 0.05)
	var lower := Vector3(0, -0.30 * switch_weight, 0.06 * switch_weight)
	var reload_pos := Vector3(0.03, -0.075, 0.03) * reload_weight
	reload_pos += Vector3(0.012, -0.018, 0.004) * _shell_in
	var sway := Vector3(_sway.x * 0.03, _sway.y * 0.03, 0.0)

	var xf := base
	xf.origin += bob + recoil + lower + reload_pos + sway
	var rot := base.basis.get_euler()
	rot.x += deg_to_rad(_kick_rot * 0.10) * (1.0 - ads_weight * 0.4)
	rot.y += deg_to_rad(18.0) * reload_weight + _sway.x * 0.25
	rot.z += deg_to_rad(-26.0) * reload_weight
	xf.basis = Basis.from_euler(rot)
	transform = xf

	if pump != null:
		pump_offset = lerpf(pump_offset, pump_offset_target, clampf(delta * 18.0, 0.0, 1.0))
		pump.position = _pump_rest + Vector3(0.0, 0.0, 0.085 * pump_offset)
	if magazine != null and magazine.visible and _reload_active:
		# Slide the fresh magazine home during the second half of the reload.
		var target := _mag_rest
		magazine.transform = magazine.transform.interpolate_with(target,
				clampf(delta * 9.0, 0.0, 1.0))


func muzzle_transform() -> Transform3D:
	if muzzle == null:
		return global_transform
	return muzzle.global_transform


func eject_transform() -> Transform3D:
	if eject_port == null:
		return global_transform
	return eject_port.global_transform
