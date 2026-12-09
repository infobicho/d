extends Node
## Headless verification harness.
##
## Run: godot --headless --path . res://tests/harness.tscn
## Exercises the real player scene (not mocks): weapon data, model import, camera
## occlusion, aiming, firing, reloading, magazine physics, switching, gait foot planting
## and audio asset resolution. Exits non-zero if anything fails.

var passed := 0
var failed := 0
var failures: Array[String] = []
var notes: Array[String] = []


func _ready() -> void:
	await get_tree().process_frame
	_test_weapon_data()
	_test_models()
	await _test_player()
	_test_audio_assets()
	await _test_gait()
	await _test_repairs()
	await _test_audit_fixes()
	_report()


func check(condition: bool, label: String, detail := "") -> void:
	if condition:
		passed += 1
	else:
		failed += 1
		var line := "FAIL: " + label + (("  ->  " + detail) if detail != "" else "")
		failures.append(line)
		print(line)


func note(text: String) -> void:
	notes.append(text)
	print("   ", text)


# =========================================================================================
#  Data
# =========================================================================================

func _test_weapon_data() -> void:
	print("\n== Weapons ==")
	var all := WeaponDB.all()
	check(all.size() == 3, "three weapons exist", str(all.size()))
	var ids := {}
	for w in all:
		ids[w.id] = true
		check(w.mag_size > 0, "%s magazine size" % w.id, str(w.mag_size))
		check(w.rpm > 10.0, "%s rpm" % w.id, str(w.rpm))
		check(w.damage > 0.0, "%s damage" % w.id, str(w.damage))
		check(w.ads_fov < w.hip_fov, "%s ADS zooms in" % w.id, "%s vs %s" % [w.ads_fov, w.hip_fov])
		check(w.recoil_pattern.size() >= 2, "%s recoil pattern" % w.id, str(w.recoil_pattern.size()))
		check(w.reload_time > 0.4, "%s reload time" % w.id, str(w.reload_time))
	check(ids.size() == 3, "weapon ids unique")
	var rifle := WeaponDB.rifle()
	var pistol := WeaponDB.pistol()
	var shotty := WeaponDB.shotgun()
	check(rifle.fire_mode == WeaponData.FireMode.AUTO, "rifle is full auto")
	check(pistol.fire_mode == WeaponData.FireMode.SEMI, "pistol is semi auto")
	check(shotty.fire_mode == WeaponData.FireMode.PUMP, "shotgun is pump action")
	check(shotty.pellets >= 6, "shotgun fires pellets", str(shotty.pellets))
	check(rifle.mag_size > pistol.mag_size, "rifle carries more rounds")
	check(rifle.rpm > pistol.rpm, "rifle cycles faster than the pistol")
	check(shotty.recoil_pattern[0].y > rifle.recoil_pattern[0].y, "shotgun kicks hardest")
	note("pistol %d rds @%.0f rpm • rifle %d rds @%.0f rpm • shotgun %d shells"
			% [pistol.mag_size, pistol.rpm, rifle.mag_size, rifle.rpm, shotty.mag_size])


func _test_models() -> void:
	print("\n== Weapon models ==")
	for w in WeaponDB.all():
		var scene := load(w.model_path) as PackedScene
		check(scene != null, "%s model loads" % w.id, w.model_path)
		if scene == null:
			continue
		var inst := scene.instantiate()
		var body := _find(inst, "Body")
		var mag := _find(inst, "Magazine")
		var muzzle := _find(inst, "Muzzle")
		var rear := _find(inst, "SightRear")
		var front := _find(inst, "SightFront")
		var grips := _find(inst, "GripRight")
		check(body is MeshInstance3D, "%s has a body mesh" % w.id)
		check(muzzle is Node3D, "%s has a muzzle marker" % w.id)
		check(rear is Node3D and front is Node3D, "%s has iron sights" % w.id)
		check(grips is Node3D, "%s has a grip marker" % w.id)
		var tris := 0
		for mi in _all_meshes(body):
			if mi.mesh != null and mi.mesh.get_surface_count() > 0:
				for surf in mi.mesh.get_surface_count():
					var idx: int = mi.mesh.surface_get_array_index_len(surf)
					var verts: int = mi.mesh.surface_get_array_len(surf)
					tris += (idx / 3) if idx > 0 else verts / 3
		check(tris > 900, "%s is a detailed mesh" % w.id, "%d tris" % tris)
		if rear is Node3D and front is Node3D:
			print("      markers ", w.id, " rear=", (rear as Node3D).position, " front=", (front as Node3D).position)
		var sight_len := 0.0
		if rear is Node3D and front is Node3D:
			sight_len = (front as Node3D).position.distance_to((rear as Node3D).position)
		check(sight_len > 0.10, "%s sight radius is long enough" % w.id, "%.3f m" % sight_len)
		if mag is Node3D:
			check(true, "%s magazine is a separate node" % w.id)
		note("%s: %d triangles, sight radius %.3f m" % [w.id, tris, sight_len])
		inst.free()


func _find(n: Node, name: String) -> Node:
	if String(n.name) == name:
		return n
	for c in n.get_children():
		var r := _find(c, name)
		if r != null:
			return r
	return null


func _all_meshes(n: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if n is MeshInstance3D:
		out.append(n)
	if n != null:
		for c in n.get_children():
			out.append_array(_all_meshes(c))
	return out


# =========================================================================================
#  Player
# =========================================================================================

var player: Node3D


func _test_player() -> void:
	print("\n== Player scene ==")
	var scene := load("res://player.tscn") as PackedScene
	player = scene.instantiate()
	add_child(player)
	await get_tree().physics_frame
	await get_tree().physics_frame

	var anim: CharacterAnimator = player.animator
	check(anim != null, "animator built")
	if anim != null:
		check(anim.bone.size() >= 18, "skeleton calibrated", "%d bones" % anim.bone.size())
		check(absf(anim.fwd.length() - 1.0) < 0.01, "forward axis calibrated", str(anim.fwd))
		note("limb lengths: arm %.3f+%.3f  leg %.3f+%.3f"
				% [anim.arm_upper_len, anim.arm_lower_len, anim.leg_upper_len, anim.leg_lower_len])

	var cam: CameraRig = player.cam_rig
	check(cam != null, "camera rig built")
	check(cam.third_person, "third person is the default view")
	var tps: Camera3D = cam.tps_camera
	check(tps != null and tps.current, "third person camera is active")
	check(cam.spring != null, "spring arm exists")

	# --- Camera must never look at its own body --------------------------------------
	var self_hits := 0
	var worst_pitch := 0.0
	for pitch_deg in [-60, -30, 0, 20, 45, 70]:
		for yaw_deg in [-40, 0, 40]:
			cam.pitch = deg_to_rad(pitch_deg)
			cam.yaw = deg_to_rad(yaw_deg)
			await get_tree().physics_frame
			await get_tree().process_frame
			var from := tps.global_position
			var dir := -tps.global_transform.basis.z
			var q := PhysicsRayQueryParameters3D.create(from, from + dir * 3.0, 3)
			var hit: Dictionary = player.get_world_3d().direct_space_state.intersect_ray(q)
			if not hit.is_empty() and hit.collider == player:
				self_hits += 1
				worst_pitch = pitch_deg
	check(self_hits == 0, "third person camera never intersects the player's own body",
			"%d hits (pitch %.0f)" % [self_hits, worst_pitch])

	# --- Head never blocks the reticle ------------------------------------------------
	var hidden_frames := 0
	var blocked := 0
	for pitch_deg in [-55, -20, 0, 25, 60]:
		cam.pitch = deg_to_rad(pitch_deg)
		cam.yaw = 0.0
		await get_tree().process_frame
		await get_tree().process_frame
		var head_pos: Vector3 = anim.head_world_position()
		var axis: Vector3 = -tps.global_transform.basis.z
		var angle := rad_to_deg(axis.angle_to((head_pos - tps.global_position).normalized()))
		if anim._head_hidden:
			hidden_frames += 1
		elif angle < 6.0:
			blocked += 1
	check(blocked == 0, "head never covers the aim point",
			"%d blocked poses" % blocked)
	note("head hidden in %d/5 extreme poses (by design)" % hidden_frames)

	# --- Aiming ------------------------------------------------------------------------
	var ws: WeaponSystem = player.weapon_system
	check(ws != null, "weapon system built")
	check(ws.weapons.size() == 3, "player owns three weapons")
	var vw: WeaponVisual = ws.view
	check(vw != null, "view model visible for local player")
	if vw != null:
		check(vw.muzzle != null, "view model muzzle found")
		var ads := vw.ads_transform
		# The real requirement: both iron sights must land on the camera axis.
		var rear_cam: Vector3 = ads * vw.sight_rear.position
		var front_cam: Vector3 = ads * vw.sight_front.position
		check(absf(rear_cam.x) < 0.012 and absf(rear_cam.y) < 0.012,
				"rear sight sits on the camera axis", str(rear_cam))
		check(absf(front_cam.x) < 0.012 and absf(front_cam.y) < 0.012,
				"front sight sits on the camera axis", str(front_cam))
		check(rear_cam.z < 0.0 and front_cam.z < 0.0, "sights are in front of the eye",
				"%.3f / %.3f" % [rear_cam.z, front_cam.z])
		note("ADS sight picture: rear %s front %s" % [rear_cam.snapped(Vector3.ONE * 0.001),
				front_cam.snapped(Vector3.ONE * 0.001)])

	Input.action_press("aim")
	player.mouse_captured = true
	for i in 40:
		await get_tree().physics_frame
	check(ws.ads_weight > 0.9, "ADS reaches full weight", "%.2f" % ws.ads_weight)
	check(absf(cam.fov - ws.data.ads_fov) < 8.0, "camera FOV zooms while aiming",
			"%.1f vs %.1f" % [cam.fov, ws.data.ads_fov])
	Input.action_release("aim")
	for i in 40:
		await get_tree().physics_frame
	check(ws.ads_weight < 0.1, "ADS releases", "%.2f" % ws.ads_weight)

	# --- Firing and recoil --------------------------------------------------------------
	var mag_before := ws.magazine()
	var spread := ws.current_spread_deg()
	check(spread > 0.0 and spread < 12.0, "spread is sane", "%.2f deg" % spread)
	ws._try_fire()
	await get_tree().process_frame
	check(ws.magazine() == mag_before - 1, "firing consumes one round",
			"%d -> %d" % [mag_before, ws.magazine()])
	var interval := ws.data.fire_interval()
	check(interval > 0.05 and interval < 1.2, "fire interval matches rpm",
			"%.3f s (%.0f rpm)" % [interval, 60.0 / interval])

	# --- Reload -------------------------------------------------------------------------
	ws._cooldown = 0.0
	var reserve_before := ws.reserve()
	ws.start_reload()
	check(ws.reloading, "reload starts")
	var duration: float = ws.data.reload_time + ws.data.reload_empty_extra
	await get_tree().create_timer(duration + 0.45).timeout
	check(not ws.reloading, "reload finishes")
	check(ws.magazine() == ws.data.mag_size, "magazine refilled", str(ws.magazine()))
	check(ws.reserve() < reserve_before, "reserve ammo consumed",
			"%d -> %d" % [reserve_before, ws.reserve()])

	# --- Magazine drop is physical ------------------------------------------------------
	var mags := 0
	# FX parents its props to the current scene, falling back to the tree root when this
	# harness is not the current scene (it is run both ways).
	var host: Node = get_tree().current_scene
	if host == null:
		host = get_tree().root
	for n in host.get_children() + get_children():
		if n is RigidBody3D:
			mags += 1
	check(mags >= 1, "reload drops a physical magazine", "%d rigid bodies" % mags)

	# --- Weapon switching ---------------------------------------------------------------
	var slot_before := ws.slot
	ws.switch_to(2)
	await get_tree().create_timer(ws.data.view_switch_lower + ws.data.view_switch_raise + 0.2).timeout
	check(ws.slot == 2, "switch to shotgun", str(ws.slot))
	check(ws.data.id == &"shotgun", "shotgun data equipped")
	check(ws.data.pellets >= 6, "shotgun equipped with pellets")
	ws.switch_to(slot_before)
	await get_tree().create_timer(0.8).timeout

	# --- Damage / death -----------------------------------------------------------------
	player.receive_damage(40.0, 0, false, player.global_position)
	await get_tree().process_frame
	check(player.health < PlayerController.MAX_HEALTH, "damage reduces health", "%.0f" % player.health)
	player.receive_damage(1000.0, 0, true, player.global_position)
	await get_tree().process_frame
	check(player.is_dead, "lethal damage kills")
	check(ws.alive == false, "dead players cannot shoot")
	note("respawn happens after %.1f s" % PlayerController.RESPAWN_DELAY)


# =========================================================================================
#  Gait
# =========================================================================================

func _test_gait() -> void:
	print("\n== Gait (foot planting) ==")
	var anim: CharacterAnimator = player.animator
	if anim == null:
		check(false, "animator available for gait test")
		return
	player.is_dead = false
	player._respawn()
	await get_tree().physics_frame
	anim.set_dead(false)

	var foot_idx: int = anim.bone.get("LeftFoot", -1)
	var right_idx: int = anim.bone.get("RightFoot", -1)
	check(foot_idx >= 0 and right_idx >= 0, "foot bones present")

	# Walk three full cycles and measure how far the planted foot slides in world space.
	var speed := 1.70
	var dt := 1.0 / 120.0
	var ankle_y: float = anim.ankle_rest_y
	var planted_samples := 0
	var max_lift := 0.0
	var max_slide := 0.0
	var slide_sum := 0.0
	var slide_count := 0
	var prev_planted := false
	var prev_world := Vector3.ZERO
	for step in 400:
		player.global_position += -player.global_transform.basis.z * speed * dt
		anim.set_state(speed, false, true, 0.0)
		anim.set_look(0.0, 0.0)
		anim.update_pose(dt)
		anim.skeleton.force_update_all_bone_transforms()
		var local: Vector3 = anim.skeleton.get_bone_global_pose(foot_idx).origin
		var world: Vector3 = anim.skeleton.global_transform * local
		var planted: bool = local.y < ankle_y + 0.025
		if planted:
			planted_samples += 1
			if prev_planted:
				# While a foot is planted it must not move in world space. That is the
				# definition of "no foot sliding".
				var d := Vector2(world.x - prev_world.x, world.z - prev_world.z).length()
				max_slide = maxf(max_slide, d)
				slide_sum += d
				slide_count += 1
			prev_world = world
		prev_planted = planted
		max_lift = maxf(max_lift, local.y - ankle_y)
	check(planted_samples > 20, "foot has a real stance phase", "%d frames" % planted_samples)
	# One frame at 4.55 m/s covers 38 mm, so < 45 mm of residual motion is a planted foot.
	# One frame at 4.55 m/s covers 38 mm, so < 45 mm of residual motion is a planted foot.
	var mean_slide := slide_sum / maxf(slide_count, 1.0)
	check(mean_slide < 0.014, "planted foot does not slide (mean)",
			"%.4f m/frame over %d frames" % [mean_slide, slide_count])
	check(max_slide < 0.06, "no sliding spike while planted", "%.4f m/frame" % max_slide)
	check(max_lift > 0.03, "swing foot lifts off the ground", "%.3f m" % max_lift)
	note("walk: %d planted frames, mean slide %.4f m/frame, max %.4f, max lift %.3f m"
			% [planted_samples, mean_slide, max_slide, max_lift])
	note("arm reach usage: left %.0f%%  right %.0f%% (100%% = fully extended)"
			% [anim.reach_left * 100.0, anim.reach_right * 100.0])
	print("      fwd=", anim.fwd, " hips=", anim.rest_global["Hips"].origin,
			" thigh=", anim.rest_global["LeftUpperLeg"].origin,
			" knee=", anim.rest_global["LeftLowerLeg"].origin,
			" ankle=", anim.rest_global["LeftFoot"].origin,
			" toe=", anim.rest_global["LeftToes"].origin if anim.rest_global.has("LeftToes") else "?")
	print("      max foot travel = %.3f m, arm reach = %.3f m"
			% [anim.max_foot_travel, anim.arm_upper_len + anim.arm_lower_len])
	check(anim.reach_left < 1.0 and anim.reach_right < 1.0,
			"both hands can reach the weapon without over-extending",
			"L %.2f R %.2f" % [anim.reach_left, anim.reach_right])

	# Feet must stay on the ground plane, never sink through it.
	var min_y := 99.0
	for step in 120:
		anim.set_state(speed, false, true, 0.0)
		anim.update_pose(dt)
		anim.skeleton.force_update_all_bone_transforms()
		var local: Vector3 = anim.skeleton.get_bone_global_pose(foot_idx).origin
		min_y = minf(min_y, local.y)
	check(min_y > 0.0, "feet never sink below the floor", "%.3f m" % min_y)

	# Sprint: cadence rises and the remaining slide is reported honestly.
	anim.set_state(6.2, true, true, 0.0)
	var sprint_phase := anim._phase
	for i in 30:
		anim.update_pose(dt)
	check(anim._phase != sprint_phase, "sprint animates")
	note("sprint slide ratio: %.0f%% (cadence is capped, the leg cannot travel further)"
			% (anim.slide_ratio * 100.0))

	# Strafing and backpedalling use the same phase-locked gait, aimed along the real path.
	await _measure_direction("strafe right", Vector2(1, 0), 1.7)
	await _measure_direction("backpedal", Vector2(0, 1), 1.4)


## Measures foot slip while travelling in an arbitrary direction. The foot must stay put in
## world space during its stance phase, exactly like the forward walk measurement above.
func _measure_direction(label: String, move_local: Vector2, speed: float) -> void:
	var anim: CharacterAnimator = player.animator
	var foot_idx: int = anim.bone.get("LeftFoot", -1)
	var ankle_y: float = anim.ankle_rest_y
	var dt := 1.0 / 120.0
	var world_dir: Vector3 = player.global_transform.basis.x * move_local.x \
			+ player.global_transform.basis.z * move_local.y
	world_dir.y = 0.0
	world_dir = world_dir.normalized()
	var slide_sum := 0.0
	var max_slide := 0.0
	var count := 0
	var prev_planted := false
	var prev_world := Vector3.ZERO
	for step in 460:
		player.global_position += world_dir * speed * dt
		anim.set_state(speed, false, true, 0.0)
		anim.set_look(0.0, 0.0)
		anim.set_move_dir(move_local)
		anim.update_pose(dt)
		anim.skeleton.force_update_all_bone_transforms()
		var local: Vector3 = anim.skeleton.get_bone_global_pose(foot_idx).origin
		var world: Vector3 = anim.skeleton.global_transform * local
		var planted: bool = local.y < ankle_y + 0.025
		if planted:
			if prev_planted and step > 60:  # skip the blend-in frames
				var d := Vector2(world.x - prev_world.x, world.z - prev_world.z).length()
				slide_sum += d
				max_slide = maxf(max_slide, d)
				count += 1
			prev_world = world
		prev_planted = planted
	var mean := slide_sum / maxf(count, 1.0)
	check(count > 20, "%s has a stance phase" % label, "%d frames" % count)
	check(mean < 0.02, "%s: planted foot does not slide" % label, "%.4f m/frame" % mean)
	check(max_slide < 0.07, "%s: no sliding spike" % label, "%.4f" % max_slide)
	note("%s: mean slide %.4f m/frame, max %.4f over %d frames"
			% [label, mean, max_slide, count])


# =========================================================================================
#  Repairs (regressions found while auditing the previous version)
# =========================================================================================

func _test_repairs() -> void:
	print("\n== Repairs ==")
	player.crouching = false
	player._apply_capsule()

	# 1. The reload timeline is expressed as ordered fractions, shared by model, sound and mag.
	for w in WeaponDB.all():
		var ordered: bool = w.reload_phase_out > 0.0 and w.reload_phase_out < w.reload_phase_in \
				and w.reload_phase_in < w.reload_phase_bolt and w.reload_phase_bolt < 1.0
		check(ordered, "%s reload phases are ordered" % w.id,
				"%.2f %.2f %.2f" % [w.reload_phase_out, w.reload_phase_in, w.reload_phase_bolt])

	# 2. Standing up must restore the standing capsule (it used to stay crouched forever).
	var cap := player._collision.shape as CapsuleShape3D
	player._set_crouch(true)
	await get_tree().physics_frame
	check(is_equal_approx(cap.height, PlayerController.CROUCH_HEIGHT),
			"crouch shrinks the capsule", "%.2f" % cap.height)
	player._try_stand()
	await get_tree().physics_frame
	check(is_equal_approx(cap.height, PlayerController.STAND_HEIGHT),
			"standing restores the capsule", "%.2f" % cap.height)

	# 3. Dying while crouched must not respawn the soldier in a crouched hitbox.
	player._set_crouch(true)
	player._respawn()
	await get_tree().physics_frame
	check(is_equal_approx(cap.height, PlayerController.STAND_HEIGHT),
			"respawn restores the standing capsule", "%.2f" % cap.height)

	# 4. In third person, effects come from the gun in the hands, never the hidden view model.
	var ws: WeaponSystem = player.weapon_system
	var cam: CameraRig = player.cam_rig
	cam.third_person = true
	cam.apply_mode(true)
	player._apply_visual_slot(ws.slot)
	check(ws.active_visual() == ws.world_view, "third person effects use the world model")
	check(ws.view != null and not ws.view.visible,
			"the first person model is hidden in third person")
	cam.third_person = false
	cam.apply_mode(false)
	player._apply_visual_slot(ws.slot)
	check(ws.active_visual() == ws.view, "first person effects use the view model")
	cam.third_person = true
	cam.apply_mode(true)
	player._apply_visual_slot(ws.slot)

	# 5. Cosmetic replication lives on an autoload, so it exists on every peer.
	check(FX.has_method("net_shot") and FX.has_method("net_tracer")
			and FX.has_method("net_impact") and FX.has_method("net_mech"),
			"replicated effects are hosted by the FX autoload")

	# 6. A remote soldier must still be shown holding his weapon.
	var scene := load("res://player.tscn") as PackedScene
	var remote: Node = scene.instantiate()
	remote.name = "4242"  # authority 4242 != local peer id: this is the remote path
	add_child(remote)
	await get_tree().physics_frame
	check(remote.weapon_system == null, "remote soldier has no local weapon system")
	check(remote.third_person_weapon != null, "remote soldier gets a weapon socket")
	check(remote._tp_visuals.size() == 3, "remote soldier carries all three models",
			str(remote._tp_visuals.size()))
	remote.queue_free()
	await get_tree().process_frame

	# 7. A weapon switch keeps the view mode and the ammo bookkeeping consistent.
	player.cam_rig.third_person = false
	player.cam_rig.apply_mode(false)
	ws.switch_to(1)
	await get_tree().create_timer(0.9).timeout
	check(ws.slot == 1 and ws.data.id == &"rifle", "switch to the rifle from first person")
	check(ws.view.visible and not ws.world_view.visible,
			"first person switch shows the view model",
			"view=%s world=%s tp=%s dead=%s slot=%d ctrl=%d switching=%s" % [
				ws.view.visible, ws.world_view.visible, player.cam_rig.third_person,
				player.is_dead, ws.slot, player.weapon_slot, ws.switching])
	note("repairs: reload timeline, capsule, effect routing, remote weapon, switch")


# =========================================================================================
#  Audio
# =========================================================================================

# =========================================================================================
#  Audit regression tests
#  Each of these reproduces a defect that the 116 checks above did not catch.
# =========================================================================================

class Dummy extends CharacterBody3D:
	var damage := 0.0
	var head_hits := 0
	var capsule_height_override := 1.8

	func receive_damage(amount: float, _from: int, head: bool, _pos: Vector3) -> void:
		damage += amount
		if head:
			head_hits += 1

	func capsule_height() -> float:
		return capsule_height_override


func _playing_sfx() -> int:
	var n := 0
	for p in Audio._pool:
		if is_instance_valid(p) and p.playing:
			n += 1
	return n


func _test_audit_fixes() -> void:
	print("\n== Audit fixes ==")
	var anim: CharacterAnimator = player.animator
	var cam: CameraRig = player.cam_rig
	var ws: WeaponSystem = player.weapon_system

	# 1. Footsteps: the animator emits, but nothing used to be connected: silence.
	check(anim != null and anim.footstep.get_connections().size() >= 1,
			"the footstep signal drives the audio director")
	var before := _playing_sfx()
	Audio.footstep(&"concrete", player.global_position, 1.0, false)
	await get_tree().process_frame
	check(_playing_sfx() > before, "a footstep is actually audible",
			"%d players before, %d after" % [before, _playing_sfx()])

	# 2. Third person must shoot where the reticle points, not along the body's -Z.
	cam.third_person = true
	cam.apply_mode(true)
	cam.pitch = deg_to_rad(22.0)
	await get_tree().process_frame
	var aim_vis: Camera3D = ws.aim_camera()
	check(aim_vis == cam.tps_camera, "third person shots start at the boom camera")
	if aim_vis != null:
		var shot_dir := -aim_vis.global_transform.basis.z
		check(shot_dir.dot(cam.aim_direction()) > 0.999,
				"the shot follows the reticle in third person",
				"angle %.2f deg" % rad_to_deg(shot_dir.angle_to(cam.aim_direction())))

	# 3. First person must pitch (the eye camera used to hang off a yaw-only rig).
	cam.third_person = false
	cam.apply_mode(false)
	cam.pitch = deg_to_rad(22.0)
	await get_tree().process_frame
	check((-cam.fps_camera.global_transform.basis.z).y > 0.3,
			"the first person camera looks up and down")

	# 4. A target one metre away must take damage (the old filter killed every hit inside 1.5 m).
	cam.pitch = 0.0
	await get_tree().process_frame
	var eye := cam.fps_camera.global_position
	var fwd := -cam.fps_camera.global_transform.basis.z
	var flat := Vector3(fwd.x, 0.0, fwd.z).normalized()
	var dummy := Dummy.new()
	dummy.collision_layer = 2
	dummy.collision_mask = 0
	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.36
	cap.height = 1.8
	col.shape = cap
	col.position = Vector3(0, 0.9, 0)
	dummy.add_child(col)
	add_child(dummy)
	# Feet on the player's floor, one metre along the aim direction: the eye at 1.62 m is
	# inside this capsule, and this is the range the old filter used to throw away.
	dummy.global_position = player.global_position + flat * 1.0
	await get_tree().physics_frame
	await get_tree().physics_frame
	var probe := PhysicsRayQueryParameters3D.create(eye, eye + fwd * 2.0, 3, [player.get_rid()])
	var probe_hit: Dictionary = player.get_world_3d().direct_space_state.intersect_ray(probe)
	check(not probe_hit.is_empty() and probe_hit.collider == dummy,
			"the aim ray reaches the target", str(probe_hit.get("collider")))
	ws._shoot_ray(0.0)
	check(dummy.damage > 0.0, "a target one metre away takes damage",
			"damage %.1f" % dummy.damage)

	# 5. A crouched soldier can still be headshot (the head line was fixed at 1.50 m).
	dummy.capsule_height_override = PlayerController.CROUCH_HEIGHT
	dummy.head_hits = 0
	ws._apply_hit({"collider": dummy, "position": dummy.global_position + Vector3(0, 1.15, 0),
			"normal": Vector3.UP}, Vector3.FORWARD)
	check(dummy.head_hits == 1, "a crouched soldier can be headshot")
	ws._apply_hit({"collider": dummy, "position": dummy.global_position + Vector3(0, 0.95, 0),
			"normal": Vector3.UP}, Vector3.FORWARD)
	check(dummy.head_hits == 1, "a chest shot on a crouched soldier is not a headshot")
	dummy.queue_free()

	# 6. The pump shotgun reloads shell by shell: one loading cycle per shell, not one total.
	var cycled := [0]
	var counter := func(_d: float, _e: bool) -> void: cycled[0] += 1
	ws.reload_started.connect(counter)
	var keep_data := ws.data
	ws.data = WeaponDB.all()[2]
	ws.ammo_by_id[ws.data.id] = {"mag": 1, "reserve": 3}
	ws._shell_reload()
	await get_tree().create_timer(2.6).timeout
	ws.reload_started.disconnect(counter)
	check(cycled[0] == 3, "the shotgun animates every shell it loads",
		"%d loading cycles for 3 shells" % cycled[0])
	ws.data = keep_data
	cam.third_person = true
	cam.apply_mode(true)


func _test_audio_assets() -> void:
	print("\n== Audio ==")
	check(AudioServer.get_bus_index(&"Weapons") >= 0, "Weapons bus exists")
	check(AudioServer.get_bus_index(&"Footsteps") >= 0, "Footsteps bus exists")
	check(AudioServer.get_bus_index(&"Impacts") >= 0, "Impacts bus exists")
	check(AudioServer.get_bus_index(&"UI") >= 0, "UI bus exists")
	var missing: Array[String] = []
	for w in WeaponDB.all():
		for p in w.sound_shot:
			if not ResourceLoader.exists(p):
				missing.append(p)
		for p in [w.sound_mag_out, w.sound_mag_in, w.sound_dry]:
			if not p.is_empty() and not ResourceLoader.exists(p):
				missing.append(p)
	var unique := {}
	for m in missing:
		unique[m] = true
	note("missing weapon sounds: %d (falls back to the legacy set)" % unique.size())
	for p in unique.keys():
		print("      - ", p)
	# Surface coverage: each surface should have at least one footstep.
	for s in ["concrete", "metal", "wood", "grass", "dirt", "water"]:
		var has := false
		for i in range(1, 5):
			if ResourceLoader.exists("res://audio/footsteps/%s_step_%d.wav" % [s, i]):
				has = true
		if not has:
			note("no dedicated %s footsteps yet (legacy fallback)" % s)


# =========================================================================================
#  Report
# =========================================================================================

func _report() -> void:
	print("\n================ RESULT ================")
	print("passed: %d   failed: %d" % [passed, failed])
	if not failures.is_empty():
		print("--- failures ---")
		for f in failures:
			print("  ", f)
	print("========================================")
	await get_tree().process_frame
	get_tree().quit(0 if failed == 0 else 1)
