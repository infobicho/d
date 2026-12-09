class_name CharacterAnimator
extends SkeletonModifier3D
## Full-body procedural animation for the soldier, written from scratch so the project no
## longer depends on an external animation addon.
##
## Design (the same layering a production shooter uses):
##   1. Gait      — foot targets are generated from a phase-locked walk/run cycle whose
##                  stride length is *derived from the actual speed*, so the planted foot
##                  never slides. Stance/swing split changes with speed (walk 60/40,
##                  sprint 35/65), which is what makes a sprint read as a sprint.
##   2. Leg IK    — analytic two-bone solve per leg. Knees always bend forward, feet roll
##                  from heel strike through flat to toe-off.
##   3. Spine     — forward lean and counter-rotation scale with speed; the torso also
##                  pitches and twists with the aim, and the shoulders protract when
##                  aiming so both hands can reach the weapon.
##   4. Arm IK    — both arms solve to markers on the weapon; the support hand traces a
##                  real reload path (magazine well, new magazine, seat, tap).
##   5. Head      — stabilised against the body (counter-pitch/counter-roll) and hidden
##                  when the third person camera would be blocked by it.
##
## Everything is calibrated at runtime from the skeleton itself (bone axes, limb lengths,
## model facing), so it cannot be knocked out by a re-import of the character.

signal footstep(surface: StringName, position: Vector3, strength: float, crouched: bool)
signal landed(force: float)

const BONE_NAMES := [
	"Hips", "Spine", "Chest", "UpperChest", "Neck", "Head",
	"LeftShoulder", "LeftUpperArm", "LeftLowerArm", "LeftHand",
	"RightShoulder", "RightUpperArm", "RightLowerArm", "RightHand",
	"LeftUpperLeg", "LeftLowerLeg", "LeftFoot",
	"RightUpperLeg", "RightLowerLeg", "RightFoot",
]

@export var walk_speed := 2.0
@export var run_speed := 4.2
@export var sprint_speed := 5.8

var skeleton: Skeleton3D
var bone: Dictionary = {}          # name -> index
var rest_global: Dictionary = {}   # name -> Transform3D
var rest_local: Dictionary = {}    # name -> Transform3D
var fwd := Vector3(0, 0, -1)       # character forward in skeleton space
var right := Vector3(1, 0, 0)

var arm_upper_len := 0.28
var arm_lower_len := 0.26
var leg_upper_len := 0.42
var leg_lower_len := 0.42
var shoulder_half_width := 0.19
var hip_rest_y := 1.0
var hip_joint_rest_y := 0.95
var ankle_rest_y := 0.09
var max_foot_travel := 0.6
var slide_ratio := 0.0

# --- State fed by the controller ---------------------------------------------------------
var move_speed := 0.0
## Direction of travel in the body's own frame (x = right, y = forward). The gait plane is
## built from it, so strafing and backpedalling plant the feet along the real path instead
## of playing a forward walk while the body slides sideways.
var move_dir := Vector2(0.0, -1.0)
var sprinting := false
var on_floor := true
var crouch := 0.0
var aim_pitch := 0.0
var ads := 0.0
var dead := false
var reload_t := -1.0
var reload_empty := false
var land_impact := 0.0
var jump_boost := 0.0

# --- Derived ----------------------------------------------------------------------------
var _phase := 0.0
var _gait_weight := 0.0
var _prev_stance := [true, true]
var _calibrated := false
var _head_hidden := false
var weapon_transform := Transform3D.IDENTITY
var weapon_ready := false
var _time := 0.0
var reach_left := 0.0
var reach_right := 0.0

# Grip points, in weapon space, refined from the model when one is mounted.
var grip_right := Vector3(0.0, -0.02, 0.055)
var grip_left := Vector3(0.0, 0.02, -0.30)


func setup(sk: Skeleton3D) -> bool:
	skeleton = sk
	for n: String in BONE_NAMES:
		var idx := sk.find_bone(n)
		if idx < 0:
			# Tolerate suffix differences between rig versions.
			for i in sk.get_bone_count():
				if String(sk.get_bone_name(i)).ends_with(n):
					idx = i
					break
		if idx >= 0:
			bone[n] = idx
			rest_global[n] = sk.get_bone_global_rest(idx)
			rest_local[n] = sk.get_bone_rest(idx)
	if not bone.has("Hips") or not bone.has("LeftUpperLeg") or not bone.has("RightHand"):
		push_error("CharacterAnimator: skeleton is missing required humanoid bones")
		return false
	_calibrate()
	_calibrated = true
	active = true
	update_pose(0.016)
	return true


func _calibrate() -> void:
	# Limb lengths straight from the rest skeleton.
	arm_upper_len = rest_global["LeftUpperArm"].origin.distance_to(rest_global["LeftLowerArm"].origin)
	arm_lower_len = rest_global["LeftLowerArm"].origin.distance_to(rest_global["LeftHand"].origin)
	leg_upper_len = rest_global["LeftUpperLeg"].origin.distance_to(rest_global["LeftLowerLeg"].origin)
	leg_lower_len = rest_global["LeftLowerLeg"].origin.distance_to(rest_global["LeftFoot"].origin)
	shoulder_half_width = absf(rest_global["LeftUpperArm"].origin.x)
	if shoulder_half_width < 0.05:
		shoulder_half_width = 0.19
	hip_rest_y = rest_global["Hips"].origin.y
	ankle_rest_y = rest_global["LeftFoot"].origin.y
	# How far the planted foot can travel horizontally before the leg locks straight.
	# Measure from the actual hip joint (thigh head), not from the pelvis bone origin.
	var hip_joint_y: float = rest_global["LeftUpperLeg"].origin.y
	var drop := hip_joint_y - 0.02 - ankle_rest_y
	var leg_total := leg_upper_len + leg_lower_len
	max_foot_travel = 2.0 * sqrt(maxf(leg_total * leg_total - drop * drop, 0.01)) * 0.94
	hip_joint_rest_y = hip_joint_y

	# Facing: the toes sit in front of the ankle, which is unambiguous even when the mesh
	# has been exported with a different axis convention than Godot's -Z.
	var toe: int = _find_bone_suffix("LeftToes")
	if toe >= 0:
		var toe_pos := skeleton.get_bone_global_rest(toe).origin
		var ankle_pos: Vector3 = rest_global["LeftFoot"].origin
		var dir: Vector3 = toe_pos - ankle_pos
		dir.y = 0.0
		if dir.length() > 0.02:
			fwd = dir.normalized()
	# IMPORTANT: never force the forward axis to -Z. Diesel's toes point towards +Z in
	# skeleton space; the visual model is rotated 180 degrees in PlayerController so that
	# this local +Z is the body's aim direction. Flipping `fwd` here (the previous version
	# did) pointed the rifle out of the soldier's back and bent the knees the wrong way.
	right = fwd.cross(Vector3.UP).normalized()


func _find_bone_suffix(suffix: String) -> int:
	for i in skeleton.get_bone_count():
		if String(skeleton.get_bone_name(i)).ends_with(suffix):
			return i
	return -1


# =========================================================================================
#  Controller-facing state
# =========================================================================================

func set_state(speed: float, is_sprinting: bool, grounded: bool, crouch_amount: float) -> void:
	move_speed = speed
	sprinting = is_sprinting
	on_floor = grounded
	crouch = clampf(crouch_amount, 0.0, 1.0)


func set_move_dir(local: Vector2) -> void:
	if local.length_squared() > 0.0025:
		move_dir = local.normalized()


func set_look(pitch: float, ads_weight: float) -> void:
	aim_pitch = pitch
	ads = ads_weight


func notify_jump() -> void:
	jump_boost = 1.0


func notify_land(force: float) -> void:
	land_impact = clampf(force, 0.0, 1.0)
	landed.emit(land_impact)


func start_reload(duration: float, empty: bool) -> void:
	reload_t = 0.0
	reload_empty = empty
	_reload_duration = maxf(duration, 0.3)


func stop_reload() -> void:
	reload_t = -1.0


var _reload_duration := 1.6
var _mirror: Dictionary = {}


func set_dead(v: bool) -> void:
	dead = v
	if v:
		reload_t = -1.0


func set_head_hidden(v: bool) -> void:
	if v == _head_hidden:
		return
	_head_hidden = v
	var idx: int = bone.get("Head", -1)
	if idx >= 0:
		var s := 0.001 if v else 1.0
		skeleton.set_bone_pose_scale(idx, Vector3.ONE * s)


func head_world_position() -> Vector3:
	var idx: int = bone.get("Head", -1)
	if idx < 0 or skeleton == null:
		return Vector3.ZERO
	return skeleton.global_transform * skeleton.get_bone_global_pose(idx).origin


func eye_height() -> float:
	var base := 1.62
	return lerpf(base, 1.18, crouch)


## The weapon socket: where the gun sits relative to the body. Used by the third person
## weapon node and by the arm IK so both always agree.
func set_weapon_grips(g_right: Vector3, g_left: Vector3) -> void:
	grip_right = g_right
	grip_left = g_left
	weapon_ready = true


func _compute_weapon_transform() -> Transform3D:
	var aim := clampf(aim_pitch, deg_to_rad(-55.0), deg_to_rad(55.0))
	# Diesel has short arms (0.42 m shoulder->wrist), so the weapon is held close to the
	# chest, the way a real operator holds a rifle at the ready, and the support hand sits
	# on the magazine well instead of far out on the handguard.
	# Carried against the chest, not out at arm's length: Diesel's arms are 0.415 m long, and
	# pushing the weapon further forward is what made the support hand over-extend.
	var height := lerpf(1.38, 1.46, ads)
	var lateral := lerpf(0.035, 0.02, ads)
	var forward_off := lerpf(0.16, 0.20, ads)
	height -= crouch * 0.30
	forward_off -= crouch * 0.06
	# Recoil-less socket; visual recoil lives on the weapon model itself.
	var pos := right * lateral + Vector3.UP * (height - land_impact * 0.04) + fwd * forward_off
	var dir := (fwd * cos(aim) + Vector3.UP * sin(aim)).normalized()
	var gun_basis := Basis.looking_at(dir, Vector3.UP)
	# A small cant looks human; the gun is never perfectly level.
	gun_basis = gun_basis * Basis(Vector3(0, 0, 1), deg_to_rad(-4.0 + 8.0 * ads))
	if reload_t >= 0.0:
		var r := _reload_curve(reload_t)
		pos += right * (0.05 * r) + Vector3.UP * (-0.12 * r) + fwd * (0.02 * r)
		gun_basis = gun_basis * Basis(Vector3(1, 0, 0), deg_to_rad(18.0 * r))
		gun_basis = gun_basis * Basis(Vector3(0, 0, 1), deg_to_rad(-22.0 * r))
	return Transform3D(gun_basis, pos)


func _reload_curve(t: float) -> float:
	var x := clampf(t / maxf(_reload_duration, 0.2), 0.0, 1.0)
	# Rise fast, hold while the magazine is out, settle at the end.
	return sin(clampf(x * 1.35, 0.0, 1.0) * PI)


# =========================================================================================
#  Pose construction
# =========================================================================================

func _process_modification() -> void:
	update_pose(get_process_delta_time())


func update_pose(delta: float) -> void:
	if not _calibrated or skeleton == null:
		return
	_time += delta
	if dead:
		_build_death_pose()
		return

	if reload_t >= 0.0:
		reload_t += delta
		if reload_t > _reload_duration:
			reload_t = -1.0
	land_impact = maxf(land_impact - delta * 4.0, 0.0)
	jump_boost = maxf(jump_boost - delta * 3.0, 0.0)

	_mirror.clear()
	var speed := move_speed
	var idle := speed < 0.2
	# How long a foot stays planted: walkers keep contact 62% of the cycle, sprinters 36%.
	var stance_ratio := lerpf(0.62, 0.36,
			clampf((speed - walk_speed) / maxf(sprint_speed - walk_speed, 0.1), 0.0, 1.0))
	# The pelvis drops as the stride lengthens. Real running does exactly this, and it is
	# what lets the leg reach further without locking straight. Without it the foot target
	# is unreachable and the foot skates across the ground.
	var speed_ratio := clampf(speed / maxf(sprint_speed, 0.1), 0.0, 1.0)
	var hip_drop := lerpf(0.075, 0.13, speed_ratio)
	var drop := hip_joint_rest_y - hip_drop - ankle_rest_y
	var leg_total := leg_upper_len + leg_lower_len
	max_foot_travel = 2.0 * sqrt(maxf(leg_total * leg_total - drop * drop, 0.01)) * 0.94

	var cycle_time := 0.72
	var travel := 0.0
	if idle:
		_phase = 0.0
		slide_ratio = 0.0
	else:
		# Cadence follows from "one stride per stance phase": this is what keeps the
		# planted foot stationary in world space instead of sliding with the body.
		cycle_time = clampf(max_foot_travel / maxf(stance_ratio * speed, 0.05), 0.26, 0.95)
		travel = minf(max_foot_travel, speed * stance_ratio * cycle_time)
		var required := speed * stance_ratio * cycle_time
		slide_ratio = clampf((required - travel) / maxf(required, 0.001), 0.0, 1.0)
		_phase = fmod(_phase + delta / cycle_time, 1.0)
	var stride := travel
	_gait_weight = move_toward(_gait_weight, 0.0 if idle else 1.0, delta * 4.5)
	# The gait plane follows the actual direction of travel (forward, backward or sideways).
	var gdir: Vector3 = right * move_dir.x + fwd * (-move_dir.y)
	if gdir.length_squared() < 1e-4:
		gdir = fwd
	gdir = gdir.normalized()
	var gright: Vector3 = gdir.cross(Vector3.UP).normalized()
	# Backpedalling is shorter and more cautious than walking forward.
	if gdir.dot(fwd) < -0.35:
		stride *= 0.82
	var hip_base := hip_rest_y - hip_drop
	hip_base = lerpf(hip_base, hip_rest_y - 0.40, crouch)
	hip_base -= land_impact * 0.14
	hip_base += jump_boost * 0.04
	var bob := 0.0
	if not idle:
		bob = -absf(sin(_phase * TAU)) * lerpf(0.016, 0.04, clampf(speed / sprint_speed, 0.0, 1.0)) * _gait_weight

	# --- pelvis -------------------------------------------------------------------------
	var hips_global: Transform3D = rest_global["Hips"]
	var pelvis_rot := Basis()
	var sway := 0.0
	if not idle:
		sway = sin(_phase * TAU) * deg_to_rad(2.6) * clampf(speed / run_speed, 0.0, 1.4)
		pelvis_rot = Basis(Vector3.UP, sway) * Basis(Vector3.RIGHT, deg_to_rad(-3.0)) \
			* Basis(gdir, sin(_phase * TAU) * deg_to_rad(3.2))
	pelvis_rot = pelvis_rot * Basis(Vector3.RIGHT, deg_to_rad(lerpf(0.0, 6.0, crouch)))
	var hips_pos_delta := Vector3(0.0, bob + (hip_base - rest_global["Hips"].origin.y), 0.0)
	var hips_new := Transform3D(pelvis_rot * hips_global.basis, hips_global.origin + hips_pos_delta)
	_set_global("Hips", hips_new, true)

	# --- legs ---------------------------------------------------------------------------
	var foot_l := _foot_target(0, _phase, stance_ratio, stride, idle, speed, gdir, gright)
	var foot_r := _foot_target(1, fmod(_phase + 0.5, 1.0), stance_ratio, stride, idle, speed, gdir, gright)
	# Stopping used to snap the feet to the idle stance in one frame. Blending the gait out
	# over a quarter of a second makes the stop read as the soldier settling his weight.
	if _gait_weight < 0.999:
		foot_l = foot_l.lerp(_idle_foot(0), 1.0 - _gait_weight)
		foot_r = foot_r.lerp(_idle_foot(1), 1.0 - _gait_weight)
	_solve_leg("Left", hips_new, foot_l, gright)
	_solve_leg("Right", hips_new, foot_r, gright)

	# --- spine + chest ------------------------------------------------------------------
	var lean := lerpf(2.0, 9.0, clampf(speed / sprint_speed, 0.0, 1.0)) + crouch * 14.0
	var counter := 0.0
	if not idle:
		counter = -sin(_phase * TAU) * deg_to_rad(4.0) * clampf(speed / run_speed, 0.0, 1.2)
	# Aiming twists the torso so the support hand can reach the fore-end.
	var twist := deg_to_rad(-10.0 * ads)
	var chest_global := hips_new
	chest_global = _apply_delta("Spine", Basis(Vector3.RIGHT, deg_to_rad(lean * 0.55))
			* Basis(Vector3.UP, counter * 0.5 + twist * 0.4), hips_new)
	chest_global = _apply_delta("Chest", Basis(Vector3.RIGHT, deg_to_rad(lean * 0.30))
			* Basis(Vector3.UP, counter * 0.5 + twist * 0.6), chest_global)
	var upper_global := _apply_delta("UpperChest",
			Basis(Vector3.RIGHT, deg_to_rad(aim_pitch * 0.22))
			* Basis(Vector3.UP, twist), chest_global)
	_apply_delta("Neck", Basis(Vector3.RIGHT, deg_to_rad(-aim_pitch * 0.28)), upper_global)
	_apply_delta("Head", Basis(Vector3.RIGHT, deg_to_rad(-aim_pitch * 0.32))
			* Basis(Vector3.BACK, -pelvis_rot.get_euler().z * 0.6), rest_global["Neck"])

	# --- arms ---------------------------------------------------------------------------
	weapon_transform = _compute_weapon_transform()
	_solve_arms(upper_global)

	# --- footsteps ----------------------------------------------------------------------
	if on_floor and not idle:
		_emit_footsteps(foot_l, foot_r, speed)


func _idle_foot(index: int) -> Vector3:
	var side := 1.0 if index == 0 else -1.0
	var jitter := sin(_time * 1.6 + index * 2.0) * 0.004
	return right * (0.105 * side) + Vector3.UP * (ankle_rest_y + jitter) + fwd * (0.02 * side)


func _foot_target(index: int, phase: float, stance_ratio: float, stride: float, idle: bool,
		speed: float, gdir: Vector3, gright: Vector3) -> Vector3:
	var side := 1.0 if index == 0 else -1.0
	var lateral := gright * (0.105 * side)
	var ankle_y := ankle_rest_y
	if idle:
		return _idle_foot(index)
	if not on_floor:
		# Tuck the legs while airborne: knees up, feet slightly back.
		return lateral + Vector3.UP * (ankle_y + 0.32) + fwd * (-0.18 if index == 0 else 0.10)
	var in_stance := phase < stance_ratio
	var z := 0.0
	var lift := 0.0
	if in_stance:
		var t := phase / stance_ratio
		z = lerpf(stride * 0.5, -stride * 0.5, t)
	else:
		var t := (phase - stance_ratio) / maxf(1.0 - stance_ratio, 0.001)
		# Ease the swing so the foot accelerates then lands softly.
		var e := t * t * (3.0 - 2.0 * t)
		z = lerpf(-stride * 0.5, stride * 0.5, e)
		lift = sin(t * PI) * lerpf(0.07, 0.16, clampf(speed / sprint_speed, 0.0, 1.0))
	return lateral + Vector3.UP * (ankle_y + lift) + gdir * z


func _solve_leg(side: String, hips_new: Transform3D, target: Vector3, gright: Vector3) -> void:
	var upper_name := side + "UpperLeg"
	var lower_name := side + "LowerLeg"
	var foot_name := side + "Foot"
	if not bone.has(upper_name):
		return
	var hip_pos: Vector3 = hips_new * (rest_global["Hips"].affine_inverse() * rest_global[upper_name]).origin
	var to_target: Vector3 = target - hip_pos
	var l1 := leg_upper_len
	var l2 := leg_lower_len
	var dist := clampf(to_target.length(), absf(l1 - l2) + 0.02, l1 + l2 - 0.004)
	var dn: Vector3 = to_target.normalized()
	if dn.length_squared() < 0.5:
		dn = Vector3.DOWN
	# Knee bends forward: pole vector orthogonal to the leg axis, in the forward direction.
	var pole: Vector3 = fwd - dn * fwd.dot(dn)
	if pole.length_squared() < 1e-6:
		pole = right.cross(dn)
	pole = pole.normalized()
	var cos_a := clampf((l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist), -1.0, 1.0)
	var a := acos(cos_a)
	var knee: Vector3 = hip_pos + (dn * cos(a) + pole * sin(a)) * l1
	var ankle: Vector3 = hip_pos + dn * dist
	var u1: Vector3 = (knee - hip_pos).normalized()
	var u2: Vector3 = (ankle - knee).normalized()
	var thigh_global := _align_global(rest_global[upper_name], u1)
	_set_global(upper_name, thigh_global)
	var shin_global := _align_global(rest_global[lower_name], u2)
	_set_global(lower_name, shin_global)
	# Foot roll: the ankle stays under the shin, the sole pitches for heel strike and toe-off.
	if bone.has(foot_name):
		var foot_pitch := clampf(-(ankle.y - target.y) * 6.0 - (0.06 if not on_floor else 0.0), -0.45, 0.45)
		var roll := Basis(gright, foot_pitch)
		_set_global(foot_name, Transform3D(roll * rest_global[foot_name].basis, ankle))


func _solve_arms(upper_global: Transform3D) -> void:
	var gun := weapon_transform
	# Wrist sits slightly behind the palm marker along the grip axis.
	var wrist_r := gun * (grip_right + Vector3(0.0, -0.015, 0.070))
	# The support hand sits back along the weapon towards the body, on the magazine well.
	var wrist_l := gun * (grip_left + Vector3(0.0, -0.020, 0.105))
	if reload_t >= 0.0:
		wrist_l = _reload_hand_target(gun)
	_solve_arm("Left", upper_global, wrist_l, gun)
	_solve_arm("Right", upper_global, wrist_r, gun)


## Timeline of the support hand during a reload, as fractions of the whole reload. WeaponSystem
## pushes the current weapon's own phases here so the hand, the magazine and the sounds agree;
## hardcoded values used to seat the new magazine a third of a second after the sound.
var _reload_out := 0.24
var _reload_in := 0.62
var _reload_bolt := 0.86


func set_reload_timeline(out: float, into: float, bolt: float) -> void:
	_reload_out = clampf(out, 0.05, 0.55)
	_reload_in = clampf(into, _reload_out + 0.05, 0.9)
	_reload_bolt = clampf(bolt, _reload_in, 1.0)


func _reload_hand_target(gun: Transform3D) -> Vector3:
	var x := clampf(reload_t / maxf(_reload_duration, 0.2), 0.0, 1.0)
	var magwell := gun * Vector3(0.0, -0.12, 0.02)
	var pouch := gun * Vector3(0.0, -0.34, 0.10)
	var offset := Vector3.ZERO
	if x < _reload_out:
		offset = magwell.lerp(pouch, x / _reload_out)
	elif x < _reload_in:
		offset = pouch
	elif x < _reload_bolt:
		offset = pouch.lerp(magwell, (x - _reload_in) / maxf(_reload_bolt - _reload_in, 0.01))
	else:
		offset = magwell
	return offset


func _solve_arm(side: String, upper_global: Transform3D, wrist_target: Vector3, gun: Transform3D) -> void:
	var upper_name := side + "UpperArm"
	var lower_name := side + "LowerArm"
	var hand_name := side + "Hand"
	if not bone.has(upper_name):
		return
	var shoulder_bone := side + "Shoulder"
	var shoulder_parent := upper_global
	var shoulder_ref := "UpperChest"
	if bone.has(shoulder_bone):
		shoulder_parent = _apply_delta(shoulder_bone,
				Basis(Vector3.UP, deg_to_rad(-6.0 if side == "Left" else 6.0) * ads), upper_global)
		shoulder_ref = shoulder_bone
	var shoulder_pos: Vector3 = shoulder_parent * (rest_global[shoulder_ref].affine_inverse()
			* rest_global[upper_name]).origin
	var to_target: Vector3 = wrist_target - shoulder_pos
	var reach := arm_upper_len + arm_lower_len - 0.005
	if to_target.length() > reach:
		to_target = to_target.normalized() * reach
	var raw_len := to_target.length()
	if side == "Left":
		reach_left = raw_len / maxf(reach, 0.001)
	else:
		reach_right = raw_len / maxf(reach, 0.001)
	var dist := clampf(raw_len, 0.12, reach)
	var dn: Vector3 = to_target.normalized()
	var side_sign := -1.0 if side == "Left" else 1.0
	var pole: Vector3 = (right * side_sign + Vector3.DOWN * 0.55)
	pole = (pole - dn * pole.dot(dn))
	if pole.length_squared() < 1e-6:
		pole = Vector3.DOWN
	pole = pole.normalized()
	var cos_a := clampf((arm_upper_len * arm_upper_len + dist * dist
			- arm_lower_len * arm_lower_len) / (2.0 * arm_upper_len * dist), -1.0, 1.0)
	var a := acos(cos_a)
	var elbow: Vector3 = shoulder_pos + (dn * cos(a) + pole * sin(a)) * arm_upper_len
	var wrist: Vector3 = shoulder_pos + dn * dist
	var u1: Vector3 = (elbow - shoulder_pos).normalized()
	var u2: Vector3 = (wrist - elbow).normalized()
	_set_global(upper_name, _align_global(rest_global[upper_name], u1))
	_set_global(lower_name, _align_global(rest_global[lower_name], u2))
	if bone.has(hand_name):
		# The hand follows the weapon: it is the last link, so its global is authoritative.
		var hand_global := Transform3D(gun.basis * rest_global[hand_name].basis.orthonormalized(),
				wrist)
		_set_global(hand_name, hand_global)


func _build_death_pose() -> void:
	# A controlled collapse: knees fold, torso folds forward, arms drop. Cheap, stable,
	# and it reads correctly at the distance other players see it.
	var hips := Transform3D(rest_global["Hips"].basis, rest_global["Hips"].origin
			+ Vector3(0, -0.55, 0))
	_set_global("Hips", hips)
	var spine: Transform3D = _apply_delta("Spine", Basis(Vector3.RIGHT, deg_to_rad(38.0)), hips)
	_apply_delta("Chest", Basis(Vector3.RIGHT, deg_to_rad(26.0)), spine)
	_apply_delta("Neck", Basis(Vector3.RIGHT, deg_to_rad(30.0)), rest_global["Chest"])
	for side: String in ["Left", "Right"]:
		var side_sign := 1.0 if side == "Left" else -1.0
		var leg: String = side + "UpperLeg"
		if bone.has(leg):
			_set_global(leg, _align_global(rest_global[leg], Vector3.DOWN + right * side_sign * 0.25))
			_set_global(side + "LowerLeg", _align_global(rest_global[side + "LowerLeg"],
					Vector3.DOWN * 0.6 + fwd * 0.8))
		var arm: String = side + "UpperArm"
		if bone.has(arm):
			_set_global(arm, _align_global(rest_global[arm], Vector3.DOWN * 0.8 + fwd * 0.4))


# =========================================================================================
#  Helpers
# =========================================================================================

func _align_global(rest: Transform3D, dir: Vector3) -> Transform3D:
	var rest_dir := rest.basis.y.normalized()
	var q := Quaternion(rest_dir, dir.normalized())
	return Transform3D(Basis(q) * rest.basis, rest.origin)


func _set_global(bone_name: String, desired: Transform3D, move_origin := false) -> void:
	var idx: int = bone.get(bone_name, -1)
	if idx < 0:
		return
	var parent_idx := skeleton.get_bone_parent(idx)
	var parent_basis := Basis.IDENTITY
	var parent_origin := Vector3.ZERO
	if parent_idx >= 0:
		var pg := _global_pose(parent_idx)
		parent_basis = pg.basis
		parent_origin = pg.origin
	var local_q := Quaternion(parent_basis).inverse() * Quaternion(desired.basis)
	skeleton.set_bone_pose_rotation(idx, local_q)
	if move_origin:
		var local_origin := parent_basis.inverse() * (desired.origin - parent_origin)
		skeleton.set_bone_pose_position(idx, local_origin)
	_mirror[idx] = Transform3D(parent_basis * Basis(local_q), desired.origin)


func _global_pose(idx: int) -> Transform3D:
	if _mirror.has(idx):
		return _mirror[idx]
	var parent_idx := skeleton.get_bone_parent(idx)
	var parent := Transform3D.IDENTITY
	if parent_idx >= 0:
		parent = _global_pose(parent_idx)
	return parent * skeleton.get_bone_rest(idx)


func _apply_delta(bone_name: String, delta: Basis, parent_global: Transform3D) -> Transform3D:
	var idx: int = bone.get(bone_name, -1)
	if idx < 0:
		return parent_global
	skeleton.set_bone_pose_position(idx, rest_local[bone_name].origin)
	var new_local: Basis = rest_local[bone_name].basis * delta
	skeleton.set_bone_pose_rotation(idx, new_local.get_rotation_quaternion())
	var result := Transform3D(parent_global.basis * new_local, parent_global * rest_local[bone_name].origin)
	_mirror[idx] = result
	return result


func _emit_footsteps(foot_l: Vector3, foot_r: Vector3, speed: float) -> void:
	var feet: Array[Vector3] = [foot_l, foot_r]
	for i in 2:
		var standing: bool = feet[i].y <= ankle_rest_y + 0.022
		var was: bool = _prev_stance[i]
		_prev_stance[i] = standing
		if standing and not was:
			_strike(feet[i], speed)


func _strike(foot_pos: Vector3, speed: float) -> void:
	var from := skeleton.global_transform * (foot_pos + Vector3.UP * 0.45)
	var to := skeleton.global_transform * (foot_pos - Vector3.UP * 0.25)
	var space := skeleton.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(from, to, 1)
	var res := space.intersect_ray(q)
	var surface := &"concrete"
	var pos := skeleton.global_transform * foot_pos
	if not res.is_empty():
		surface = AudioDirector.surface_from(res.collider)
		pos = res.position
	var strength := clampf(speed / run_speed, 0.55, 1.6)
	footstep.emit(surface, pos, strength, crouch > 0.5)
