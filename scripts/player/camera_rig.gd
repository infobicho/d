class_name CameraRig
extends Node3D
## First / third person camera with a proper over-the-shoulder view.
##
## Why the third person camera is built this way:
##   - the pivot sits at eye height on the body, so pitch never detaches the view;
##   - the spring arm is offset to the *right shoulder* (PUBG / Gears style), which puts the
##     character's head on the left of the screen instead of on top of the crosshair;
##   - the crosshair is always the exact camera axis, and bullets are traced from that axis,
##     so "where I look" and "where I hit" can never disagree;
##   - if the head still comes within a few degrees of the aim axis (extreme angles, wall
##     pressed against the camera) the head bone is hidden instead of blocking the shot;
##   - shoulder swap (Q) mirrors the offset in one smooth move for corner peeking.
## Aiming (ADS) tightens the FOV and pulls the shoulder camera in, exactly like a TPS
## shooter does — the sight picture is the screen centre, not a fake scope.

signal mode_changed(third_person: bool)

const PITCH_MIN := -72.0
const PITCH_MAX := 80.0
const TPS_DISTANCE := 2.55
const TPS_SHOULDER := 0.58
const TPS_HEIGHT := 0.30
const TPS_ADS_DISTANCE := 1.12
const TPS_ADS_SHOULDER := 0.40
const TPS_ADS_HEIGHT := 0.22
const FPS_EYE_HEIGHT := 0.0
const MOUSE_SENS_SCALE := 0.0022

var third_person := true
var yaw := 0.0
var pitch := 0.0
var base_fov := 78.0
var fov := 78.0
var ads_weight := 0.0
var ads_fov := 52.0
var shoulder_side := 1.0
var is_dead := false

var fps_camera: Camera3D
var tps_camera: Camera3D
var spring: SpringArm3D
var pivot: Node3D
var head: CharacterAnimator

var _recoil_recover := Vector2.ZERO
var _shake_trauma := 0.0
var _shake_time := 0.0
var _shoulder_current := 1.0
var _distance_current := TPS_DISTANCE
var _head_hidden := false

var _noise := FastNoiseLite.new()


func setup(p_fps: Camera3D, p_pivot: Node3D, p_spring: SpringArm3D, p_tps: Camera3D,
		p_head: CharacterAnimator) -> void:
	fps_camera = p_fps
	pivot = p_pivot
	spring = p_spring
	tps_camera = p_tps
	head = p_head
	_noise.seed = 12345
	_noise.frequency = 0.9
	apply_mode(true)


## The options slider writes Global.sensitivity; these two helpers turn it into a multiplier
## around the shipped default, so the default feel is unchanged and the slider now does
## something. Before, both options sliders were decorative.
const DEFAULT_MOUSE := 0.005
const DEFAULT_PAD := 0.010


func _mouse_sens_scale() -> float:
	return Global.sensitivity / DEFAULT_MOUSE


func _pad_sens_scale() -> float:
	return Global.controller_sensitivity / DEFAULT_PAD


func apply_mode(force_tp := false) -> void:
	if force_tp:
		third_person = true
	# Only one camera may be current.
	if third_person:
		if fps_camera != null:
			fps_camera.current = false
		if tps_camera != null:
			tps_camera.current = true
	else:
		if tps_camera != null:
			tps_camera.current = false
		if fps_camera != null:
			fps_camera.current = true
	mode_changed.emit(third_person)


func toggle_mode() -> void:
	if is_dead:
		return
	third_person = not third_person
	apply_mode()


func swap_shoulder() -> void:
	shoulder_side = -shoulder_side


func add_look(relative: Vector2) -> void:
	if is_dead:
		return
	# Aiming slows the look speed, and the third person view is slightly slower than FPS.
	var sens := MOUSE_SENS_SCALE * _mouse_sens_scale() * lerpf(1.0, 0.72, ads_weight)
	if third_person:
		sens *= 0.92
	yaw -= relative.x * sens
	pitch = clampf(pitch - relative.y * sens, deg_to_rad(PITCH_MIN), deg_to_rad(PITCH_MAX))


func add_pad_look(axis: Vector2, delta: float) -> void:
	if is_dead or axis.length() < 0.05:
		return
	var speed := 2.4 * _pad_sens_scale() * lerpf(1.0, 0.65, ads_weight)
	yaw -= axis.x * speed * delta
	pitch = clampf(pitch - axis.y * speed * delta,
			deg_to_rad(PITCH_MIN), deg_to_rad(PITCH_MAX))


## Pattern recoil: kicks the view immediately, then recovers most (not all) of it.
func add_recoil(offset_deg: Vector2, recover_ratio := 0.72) -> void:
	var rad := Vector2(deg_to_rad(offset_deg.x), deg_to_rad(offset_deg.y))
	yaw += rad.x
	pitch = clampf(pitch + rad.y, deg_to_rad(PITCH_MIN), deg_to_rad(PITCH_MAX))
	_recoil_recover += rad * recover_ratio


func add_shake(amount: float) -> void:
	_shake_trauma = clampf(_shake_trauma + amount, 0.0, 1.0)


func set_ads(weight: float, target_fov: float) -> void:
	ads_weight = clampf(weight, 0.0, 1.0)
	ads_fov = target_fov


func active_camera() -> Camera3D:
	if third_person:
		return tps_camera if tps_camera != null else fps_camera
	return fps_camera


func aim_origin() -> Vector3:
	var cam := active_camera()
	return cam.global_position if cam != null else global_position


func aim_direction() -> Vector3:
	var cam := active_camera()
	if cam == null:
		return -global_transform.basis.z
	return -cam.global_transform.basis.z


func head_hidden() -> bool:
	return _head_hidden


# =========================================================================================
#  Per-frame update
# =========================================================================================

func _process(delta: float) -> void:
	if fps_camera == null or tps_camera == null:
		return

	# --- pitch + yaw ---------------------------------------------------------------------
	# The body carries the yaw; this node only applies the residual so the view is always
	# exactly on the aim axis even while the body is still turning towards it.
	var parent_yaw := 0.0
	var parent := get_parent() as Node3D
	if parent != null:
		parent_yaw = parent.rotation.y
	rotation = Vector3(0.0, yaw - parent_yaw, 0.0)
	if pivot != null:
		pivot.rotation = Vector3(pitch, 0.0, 0.0)

	# --- recoil recovery -----------------------------------------------------------------
	if _recoil_recover.length_squared() > 1e-10:
		var back := _recoil_recover * clampf(9.0 * delta, 0.0, 1.0)
		_recoil_recover -= back
		yaw -= back.x
		pitch = clampf(pitch - back.y, deg_to_rad(PITCH_MIN), deg_to_rad(PITCH_MAX))

	# --- field of view -------------------------------------------------------------------
	var target_fov := lerpf(base_fov, ads_fov, ads_weight)
	if third_person:
		target_fov = lerpf(base_fov, ads_fov * 1.06, ads_weight)
	fov = lerpf(fov, target_fov, clampf(delta * 14.0, 0.0, 1.0))
	fps_camera.fov = fov
	tps_camera.fov = fov

	# --- third person arm ----------------------------------------------------------------
	_shoulder_current = lerpf(_shoulder_current, shoulder_side, clampf(delta * 9.0, 0.0, 1.0))
	var want_dist := lerpf(TPS_DISTANCE, TPS_ADS_DISTANCE, ads_weight)
	var want_shoulder := lerpf(TPS_SHOULDER, TPS_ADS_SHOULDER, ads_weight) * _shoulder_current
	var want_height := lerpf(TPS_HEIGHT, TPS_ADS_HEIGHT, ads_weight)
	_distance_current = lerpf(_distance_current, want_dist, clampf(delta * 12.0, 0.0, 1.0))
	if spring != null:
		spring.position = Vector3(want_shoulder, want_height, 0.0)
		spring.spring_length = _distance_current
		spring.margin = 0.18
		spring.collision_mask = 1

	# --- camera shake --------------------------------------------------------------------
	if _shake_trauma > 0.0:
		_shake_trauma = maxf(_shake_trauma - delta * 2.6, 0.0)
		_shake_time += delta * 38.0
		var s := _shake_trauma * _shake_trauma
		var cam := active_camera()
		if cam != null:
			cam.rotation = Vector3(
				_noise.get_noise_2d(_shake_time, 0.0) * s * 0.035,
				_noise.get_noise_2d(0.0, _shake_time) * s * 0.035,
				_noise.get_noise_2d(_shake_time, _shake_time) * s * 0.05)
	else:
		# Whichever camera took the shake must also lose it: before, only the first person
		# camera was reset, so after a single shot the third person boom kept a permanent
		# random tilt of up to a degree.
		var shaken := active_camera()
		if shaken != null and shaken.rotation != Vector3.ZERO:
			shaken.rotation = shaken.rotation.lerp(Vector3.ZERO, clampf(delta * 12.0, 0.0, 1.0))

	# --- head occlusion ------------------------------------------------------------------
	_update_head_visibility()

	# --- eye height follows crouch -------------------------------------------------------
	var eye := 1.62
	if head != null:
		eye = head.eye_height()
	if pivot != null:
		pivot.position.y = lerpf(pivot.position.y, eye, clampf(delta * 12.0, 0.0, 1.0))


func _update_head_visibility() -> void:
	if head == null:
		return
	if not third_person:
		if _head_hidden:
			_head_hidden = false
			head.set_head_hidden(false)
		return
	var cam := tps_camera
	if cam == null:
		return
	var head_pos := head.head_world_position()
	var to_head := head_pos - cam.global_position
	var dist := to_head.length()
	var hidden := false
	if dist < 0.85:
		hidden = true
	elif dist < 3.2:
		var axis := -cam.global_transform.basis.z
		var angle := rad_to_deg(axis.angle_to(to_head.normalized()))
		hidden = angle < 6.5
	if hidden != _head_hidden:
		_head_hidden = hidden
		head.set_head_hidden(hidden)
