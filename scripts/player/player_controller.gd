class_name PlayerController
extends CharacterBody3D
## The soldier: movement, aiming, weapons, animation, damage and replication.
##
## The whole node tree is built here in code (collision, character model, camera rig,
## weapon sockets, HUD, synchronizer). That keeps the scene file tiny and makes the
## behaviour of every moving part readable in one place.

const MAX_HEALTH := 100.0
const SPEED_JOG := 4.2
const SPEED_SPRINT := 5.8
const SPEED_AIM := 2.0
const SPEED_CROUCH := 1.3
const ACCEL := 46.0
const FRICTION := 54.0
const AIR_CONTROL := 0.28
const JUMP_VELOCITY := 6.05
const GRAVITY := 18.0
const RESPAWN_DELAY := 2.8
const STAND_HEIGHT := 1.82
const CROUCH_HEIGHT := 1.28

## Spawn points, all on the flat ground of the map (y = 0) with at least 3 m of open ground in
## every direction and 12.6 m between neighbours. The previous list put three of the seven
## soldiers inside a shipping container: they spawned wedged in a corridor with the camera
## buried in a wall.
@export var spawns: PackedVector3Array = PackedVector3Array([
	Vector3(-17, 0.05, 17), Vector3(17, 0.05, -17), Vector3(-17, 0.05, -17),
	Vector3(17, 0.05, 17), Vector3(10, 0.05, 0), Vector3(-10, 0.05, -6),
	Vector3(5, 0.05, -13),
])

# --- Replicated state -------------------------------------------------------------------
var sync_pitch := 0.0
var crouching := false
var weapon_slot := 1
var is_dead := false

# --- Runtime ----------------------------------------------------------------------------
var animator: CharacterAnimator
var cam_rig: CameraRig
var weapon_system: WeaponSystem
var hud: Hud
var third_person_weapon: ThirdPersonWeapon
var health := MAX_HEALTH
var sprinting := false
var mouse_captured := true

var _visual: Node3D
var _diesel: Node3D
var _skeleton: Skeleton3D
var _collision: CollisionShape3D
var _fps_camera: Camera3D
var _tps_camera: Camera3D
var _spring: SpringArm3D
var _tps_pivot: Node3D
var _viewmodel_root: Node3D
var _fps_visuals: Array[WeaponVisual] = []
var _tp_visuals: Array[WeaponVisual] = []
var _last_position := Vector3.ZERO
var _remote_speed := 0.0
var _net_pos := Vector3.ZERO
var _net_yaw := 0.0
var _net_send := 0.0
var _crouch_blend := 0.0
var _land_cooldown := 0.0
var _was_on_floor := true
var _reload_visual := -1.0
var _remote_slot := -1
var _view_before_death := false


func _enter_tree() -> void:
	# Each peer owns exactly the soldier named after its peer id (set by world.add_player).
	var pid := String(name).to_int()
	if pid > 0:
		set_multiplayer_authority(pid)


func _ready() -> void:
	collision_layer = 2
	collision_mask = 1
	floor_max_angle = deg_to_rad(48.0)
	floor_snap_length = 0.35
	_build_body()
	_last_position = global_position
	if is_multiplayer_authority():
		_build_camera()
		_build_weapons()
		_build_hud()
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		_teleport_random()
		set_physics_process(true)
	else:
		_build_weapons()
		_visual.visible = true
		_disable_local_authority()
		set_physics_process(true)


func _build_body() -> void:
	_collision = CollisionShape3D.new()
	_collision.name = "Collision"
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.36
	capsule.height = STAND_HEIGHT
	_collision.shape = capsule
	_collision.position = Vector3(0, STAND_HEIGHT * 0.5, 0)
	add_child(_collision)

	_visual = Node3D.new()
	_visual.name = "Visual"
	add_child(_visual)

	var scene := load("res://assets/characters/diesel/Diesel.glb") as PackedScene
	if scene != null:
		_diesel = scene.instantiate()
		_diesel.name = "Diesel"
		_visual.add_child(_diesel)
		_skeleton = _find_skeleton(_diesel)
	if _skeleton != null:
		# Diesel is authored facing +Z while the body aims along -Z: turn the visual round
		# once. The animator then works in the skeleton's own frame, where +Z is the front.
		_diesel.rotation.y = PI
		animator = CharacterAnimator.new()
		animator.name = "Animator"
		_skeleton.add_child(animator)
		if not animator.setup(_skeleton):
			animator = null
		else:
			# The animator knows where and on what each foot lands; the audio director turns
			# that into the per-surface step sound. Without this line the whole game walked
			# in silence.
			animator.footstep.connect(_on_footstep)


func _find_skeleton(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n as Skeleton3D
	for c in n.get_children():
		var r := _find_skeleton(c)
		if r != null:
			return r
	return null


func _build_camera() -> void:
	cam_rig = CameraRig.new()
	cam_rig.name = "CamRig"
	add_child(cam_rig)

	_fps_camera = Camera3D.new()
	_fps_camera.name = "FpsCamera"
	_fps_camera.position = Vector3(0, 1.62, 0)
	_fps_camera.near = 0.02
	_fps_camera.far = 400.0
	_fps_camera.fov = 78.0
	cam_rig.add_child(_fps_camera)

	_viewmodel_root = Node3D.new()
	_viewmodel_root.name = "ViewModel"
	_fps_camera.add_child(_viewmodel_root)

	_tps_pivot = Node3D.new()
	_tps_pivot.name = "TpsPivot"
	_tps_pivot.position = Vector3(0, 1.62, 0)
	cam_rig.add_child(_tps_pivot)

	# The eye camera must live on the pitch pivot. It used to hang directly off the rig, which
	# only ever yawed: in first person the view could not look up or down and shots stayed
	# horizontal no matter where the crosshair was.
	_fps_camera.reparent(_tps_pivot, false)
	_fps_camera.position = Vector3.ZERO

	_spring = SpringArm3D.new()
	_spring.name = "SpringArm"
	_spring.spring_length = CameraRig.TPS_DISTANCE
	_spring.margin = 0.18
	_spring.collision_mask = 1
	_spring.position = Vector3(CameraRig.TPS_SHOULDER, CameraRig.TPS_HEIGHT, 0)
	_tps_pivot.add_child(_spring)

	_tps_camera = Camera3D.new()
	_tps_camera.name = "TpsCamera"
	_tps_camera.near = 0.05
	_tps_camera.far = 400.0
	_tps_camera.fov = 78.0
	_spring.add_child(_tps_camera)

	cam_rig.setup(_fps_camera, _tps_pivot, _spring, _tps_camera, animator)
	cam_rig.ads_fov = 52.0
	cam_rig.mode_changed.connect(_on_camera_mode_changed)


func _build_weapons() -> void:
	# The third person gun exists on EVERY peer: the other players must see the weapon in
	# the hands of the soldier they are looking at, even though only the owner simulates it.
	third_person_weapon = ThirdPersonWeapon.new()
	third_person_weapon.name = "ThirdPersonWeapon"
	add_child(third_person_weapon)
	for w in WeaponDB.all():
		var t := WeaponVisual.new()
		t.name = "Tp_" + String(w.id)
		third_person_weapon.add_child(t)
		t.build(w, false)
		t.visible = false
		_tp_visuals.append(t)

	if not is_multiplayer_authority():
		_apply_visual_slot(weapon_slot)
		return

	weapon_system = WeaponSystem.new()
	weapon_system.name = "WeaponSystem"
	add_child(weapon_system)

	for w in WeaponDB.all():
		var v := WeaponVisual.new()
		v.name = "Fps_" + String(w.id)
		_viewmodel_root.add_child(v)
		v.build(w, true)
		v.visible = false
		_fps_visuals.append(v)

	weapon_system.ammo_changed.connect(_on_ammo_changed)
	weapon_system.weapon_changed.connect(_on_weapon_changed)
	weapon_system.fired.connect(_on_fired)
	weapon_system.recoil_applied.connect(_on_recoil)
	weapon_system.reload_started.connect(_on_reload_started)
	weapon_system.reload_finished.connect(_on_reload_finished)
	weapon_system.reload_aborted.connect(_on_reload_finished)
	weapon_system.hit_confirmed.connect(_on_hit_confirmed)
	weapon_system.ads_changed.connect(_on_ads_changed)

	var first := _fps_visuals[weapon_slot] if _fps_visuals.size() > weapon_slot else null
	var first_tp := _tp_visuals[weapon_slot] if _tp_visuals.size() > weapon_slot else null
	weapon_system.setup(self, _fps_camera, first, first_tp)
	_apply_visual_slot(weapon_slot)


func _build_hud() -> void:
	hud = Hud.new()
	hud.name = "Hud"
	add_child(hud)
	hud.bind(self)
	hud.set_weapon(weapon_system.data)


func _disable_local_authority() -> void:
	# Remote soldiers: no camera, no input, no HUD.
	for cam in find_children("*", "Camera3D", true, false):
		(cam as Camera3D).current = false
	set_process_unhandled_input(false)


# =========================================================================================
#  Input
# =========================================================================================

func _unhandled_input(event: InputEvent) -> void:
	if not is_multiplayer_authority():
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		cam_rig.add_look(event.relative)
		if weapon_system.view != null:
			weapon_system.view.add_sway(event.relative)
		return
	if event.is_action_pressed("capture"):
		_toggle_capture()
		return
	if is_dead:
		return
	if event.is_action_pressed("view_toggle"):
		cam_rig.toggle_mode()
		_apply_visual_slot(weapon_slot)
	elif event.is_action_pressed("shoulder_swap"):
		cam_rig.swap_shoulder()
	elif event.is_action_pressed("reload"):
		weapon_system.request_reload()
	elif event.is_action_pressed("weapon_1"):
		weapon_system.request_switch(0)
	elif event.is_action_pressed("weapon_2"):
		weapon_system.request_switch(1)
	elif event.is_action_pressed("weapon_3"):
		weapon_system.request_switch(2)
	elif event.is_action_pressed("weapon_next"):
		weapon_system.cycle(1)
	elif event.is_action_pressed("weapon_prev"):
		weapon_system.cycle(-1)
	elif event.is_action_pressed("respawn"):
		receive_damage(MAX_HEALTH, 0, false, global_position)


func _toggle_capture() -> void:
	mouse_captured = not mouse_captured
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if mouse_captured else Input.MOUSE_MODE_VISIBLE
	if hud != null:
		hud.crosshair.visible_reticle = mouse_captured


func _process(delta: float) -> void:
	if not is_multiplayer_authority() or cam_rig == null:
		return
	# Look stick.
	var stick := Input.get_vector("look_left", "look_right", "look_up", "look_down")
	cam_rig.add_pad_look(stick, delta)
	cam_rig.base_fov = weapon_system.data.hip_fov if weapon_system.data else 78.0

	# Body yaw follows the view; the camera compensates so aim stays exact.
	var target_yaw := cam_rig.yaw
	if cam_rig.third_person:
		rotation.y = lerp_angle(rotation.y, target_yaw, clampf(delta * 18.0, 0.0, 1.0))
	else:
		rotation.y = target_yaw
	sync_pitch = cam_rig.pitch

	# ADS + fire state.
	var aim_held := Input.is_action_pressed("aim") and mouse_captured
	weapon_system.set_aim(aim_held and not sprinting)
	weapon_system.set_trigger(Input.is_action_pressed("shoot") and mouse_captured)
	if weapon_system.data != null:
		cam_rig.set_ads(weapon_system.ads_weight, weapon_system.data.ads_fov)
	cam_rig.is_dead = is_dead

	if _reload_visual >= 0.0:
		_reload_visual = minf(_reload_visual + delta, 1.0)
		if hud != null:
			hud.crosshair.reload_progress = _reload_visual

	_update_hud()


func _update_hud() -> void:
	if hud == null:
		return
	var spread := weapon_system.current_spread_deg()
	hud.crosshair.spread_deg = spread
	hud.crosshair.ads = weapon_system.ads_weight
	hud.crosshair.tps_ads = cam_rig.third_person
	hud.crosshair.fov = cam_rig.fov
	hud.crosshair.visible_reticle = mouse_captured and not is_dead
	hud.set_stance("ACCROUPI" if crouching else ("SPRINT" if sprinting else "DEBOUT"))


# =========================================================================================
#  Movement
# =========================================================================================

const NET_SEND_INTERVAL := 0.05  # 20 Hz, unreliable: a lost packet is replaced 50 ms later


func _physics_process(delta: float) -> void:
	if not is_multiplayer_authority():
		_update_remote(delta)
		return

	_land_cooldown = maxf(_land_cooldown - delta, 0.0)
	_crouch_blend = move_toward(_crouch_blend, 1.0 if crouching else 0.0, delta * 6.0)

	var input_dir := Input.get_vector("left", "right", "up", "down")
	var wish := (global_transform.basis.x * input_dir.x + global_transform.basis.z * input_dir.y)
	if wish.length() > 1.0:
		wish = wish.normalized()

	var aiming := weapon_system.ads_weight > 0.35
	var want_sprint := Input.is_action_pressed("sprint") and input_dir.y < -0.1 \
			and not crouching and not aiming and is_on_floor() and not is_dead
	sprinting = want_sprint

	var speed := SPEED_JOG
	if crouching:
		speed = SPEED_CROUCH
	elif aiming:
		speed = SPEED_AIM
	elif sprinting:
		speed = SPEED_SPRINT

	if is_dead:
		speed = 0.0
		wish = Vector3.ZERO

	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	if wish.length() > 0.05:
		var target := wish * speed
		var rate := ACCEL if is_on_floor() else ACCEL * AIR_CONTROL
		horizontal = horizontal.move_toward(target, rate * delta)
	elif is_on_floor():
		horizontal = horizontal.move_toward(Vector3.ZERO, FRICTION * delta)

	velocity.x = horizontal.x
	velocity.z = horizontal.z

	if is_on_floor():
		if Input.is_action_just_pressed("jump") and not is_dead:
			if crouching:
				_try_stand()
			else:
				velocity.y = JUMP_VELOCITY
				_was_on_floor = false
				if animator != null:
					animator.notify_jump()
				var surf := _surface_below()
				Audio.jump(surf, global_position)
	else:
		velocity.y -= GRAVITY * delta

	if Input.is_action_just_pressed("crouch") and not is_dead:
		if crouching:
			_try_stand()
		else:
			_set_crouch(true)

	var fall_speed := -velocity.y
	_was_on_floor = is_on_floor()
	move_and_slide()
	if not _was_on_floor and is_on_floor():
		_on_landed(fall_speed)

	# Stream this body to the other peers. Only when somebody is actually connected: in
	# single player this costs nothing at all.
	if multiplayer.has_multiplayer_peer() and not multiplayer.get_peers().is_empty():
		_net_send -= delta
		if _net_send <= 0.0:
			_net_send = NET_SEND_INTERVAL
			net_state.rpc(global_position, rotation.y,
					cam_rig.pitch if cam_rig != null else 0.0, crouching, is_dead, weapon_slot)

	_update_animation(delta)


func _set_crouch(on: bool) -> void:
	if on != crouching:
		if not on and not _can_stand():
			return
		crouching = on
	# The capsule is resynchronised even when the flag did not change: the previous version
	# returned early here, so standing up (or respawning) left the soldier in a crouched
	# hitbox for the rest of the round.
	_apply_capsule()


func _apply_capsule() -> void:
	var h := CROUCH_HEIGHT if crouching else STAND_HEIGHT
	var cap := _collision.shape as CapsuleShape3D
	if cap != null:
		cap.height = h
	_collision.position.y = h * 0.5


func _try_stand() -> void:
	if not crouching or not _can_stand():
		return
	crouching = false
	_apply_capsule()


func _can_stand() -> bool:
	if not crouching:
		return true
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(
		global_position + Vector3.UP * (CROUCH_HEIGHT * 0.9),
		global_position + Vector3.UP * (STAND_HEIGHT + 0.05), 1, [get_rid()])
	return space.intersect_ray(q).is_empty()


func _surface_below() -> StringName:
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * 0.3,
			global_position + Vector3.DOWN * 1.2, 1, [get_rid()])
	var res := space.intersect_ray(q)
	if res.is_empty():
		return &"concrete"
	return AudioDirector.surface_from(res.collider)


func _on_landed(fall_speed: float) -> void:
	if _land_cooldown > 0.0:
		return
	_land_cooldown = 0.12
	var force := clampf(fall_speed / 12.0, 0.0, 1.0)
	if animator != null:
		animator.notify_land(force)
	if fall_speed > 2.2:
		Audio.landing(_surface_below(), global_position, force)
	if cam_rig != null and fall_speed > 4.0:
		cam_rig.add_shake(force * 0.35)


func _update_animation(_delta: float) -> void:
	if animator == null:
		return
	var speed := Vector2(velocity.x, velocity.z).length()
	animator.set_state(speed, sprinting, is_on_floor(), _crouch_blend)
	animator.set_look(cam_rig.pitch, weapon_system.ads_weight)
	# Movement expressed in the body's own frame: the gait then points the feet along the
	# direction the soldier is actually travelling (strafing and backpedalling included)
	# instead of always walking forwards and sliding.
	var local := global_transform.basis.inverse() * Vector3(velocity.x, 0.0, velocity.z)
	animator.set_move_dir(Vector2(local.x, local.z))


## The owner streams its body state; without this every other player was a frozen statue —
## the receiving half (_update_remote) existed but nothing ever sent anything.
@rpc("any_peer", "unreliable_ordered")
func net_state(pos: Vector3, yaw: float, pitch: float, crouch: bool, dead: bool, slot: int) -> void:
	if is_multiplayer_authority():
		return  # only the owner drives its own body
	if multiplayer.get_remote_sender_id() != get_multiplayer_authority():
		return  # and nobody else may drive it for them
	_net_pos = pos
	_net_yaw = yaw
	sync_pitch = pitch
	if crouching != crouch:
		crouching = crouch
		# A remote soldier must not keep a standing hitbox while crouching, or shooters hit
		# the empty air above him.
		_apply_capsule()
	if is_dead != dead:
		is_dead = dead
		if animator != null:
			animator.set_dead(dead)
	if weapon_slot != slot:
		weapon_slot = slot
		_apply_visual_slot(slot)


func _update_remote(delta: float) -> void:
	if _net_pos == Vector3.ZERO:
		_net_pos = global_position  # not a valid world position, just "nothing received yet"
	# Interpolate towards the last packet instead of snapping: at 20 Hz a direct assignment
	# makes the measured speed alternate between zero and 3x, and the gait stutters.
	if global_position.distance_to(_net_pos) > 4.0:
		global_position = _net_pos  # respawn / teleport
	else:
		global_position = global_position.lerp(_net_pos, clampf(delta * 16.0, 0.0, 1.0))
	rotation.y = lerp_angle(rotation.y, _net_yaw, clampf(delta * 12.0, 0.0, 1.0))
	var pos := global_position
	var measured := (pos - _last_position) / maxf(delta, 0.001)
	_last_position = pos
	if measured.length() > 6.0:
		measured = Vector3.ZERO  # teleport / respawn
	_remote_speed = lerpf(_remote_speed, Vector2(measured.x, measured.z).length(), 0.25)
	if animator != null:
		animator.set_state(_remote_speed, _remote_speed > 6.0, absf(measured.y) < 0.4, 1.0 if crouching else 0.0)
		animator.set_look(sync_pitch, 0.0)
		animator.set_dead(is_dead)
		var rlocal := global_transform.basis.inverse() * Vector3(measured.x, 0.0, measured.z)
		animator.set_move_dir(Vector2(rlocal.x, rlocal.z))
	if _remote_slot != weapon_slot:
		_apply_visual_slot(weapon_slot)
	if hud != null:
		hud.visible = false


# =========================================================================================
#  Weapons
# =========================================================================================

func _on_camera_mode_changed(_third_person: bool) -> void:
	# The body and the weapon swap between the world model and the view model.
	_apply_visual_slot(weapon_slot)


func _apply_visual_slot(slot: int) -> void:
	if _tp_visuals.is_empty():
		return
	_remote_slot = slot
	# A remote soldier is always shown in the world; a local one only in third person.
	var third_person_view := cam_rig == null or cam_rig.third_person or not is_multiplayer_authority()
	slot = clampi(slot, 0, _tp_visuals.size() - 1)
	for i in _fps_visuals.size():
		_fps_visuals[i].visible = (i == slot) and not third_person_view and not is_dead
	for i in _tp_visuals.size():
		_tp_visuals[i].visible = (i == slot) and third_person_view and not is_dead
	if weapon_system != null:
		weapon_system.view = _fps_visuals[slot] if slot < _fps_visuals.size() else null
		weapon_system.world_view = _tp_visuals[slot] if slot < _tp_visuals.size() else null
	if third_person_weapon != null:
		third_person_weapon.set_visual(_tp_visuals[slot], animator)
	if _visual != null:
		_visual.visible = third_person_view


func _on_weapon_changed(_data: WeaponData, slot: int) -> void:
	weapon_slot = slot
	_apply_visual_slot(slot)
	if hud != null:
		hud.set_weapon(_data)


func _on_ammo_changed(mag: int, reserve: int) -> void:
	if hud != null and weapon_system.data != null:
		hud.set_ammo(mag, reserve, weapon_system.data.mag_size)


func _on_fired(_data: WeaponData, _spread: float) -> void:
	pass


func _on_recoil(offset: Vector2, shake: float) -> void:
	if cam_rig != null:
		cam_rig.add_recoil(offset)
		cam_rig.add_shake(shake * 0.55)


func _on_reload_started(duration: float, empty: bool) -> void:
	_reload_visual = 0.0
	if animator != null:
		if weapon_system != null and weapon_system.data != null:
			# The support hand follows the same timeline as the magazine and the sound.
			animator.set_reload_timeline(weapon_system.data.reload_phase_out,
					weapon_system.data.reload_phase_in, weapon_system.data.reload_phase_bolt)
		animator.start_reload(duration, empty)
	if hud != null:
		hud.crosshair.reload_progress = 0.0
		hud.set_status("RECHARGEMENT")


func _on_reload_finished() -> void:
	_reload_visual = -1.0
	if animator != null:
		animator.stop_reload()
	if hud != null:
		hud.crosshair.reload_progress = -1.0
		hud.set_status("")


func _on_footstep(surface: StringName, pos: Vector3, strength: float, crouched: bool) -> void:
	Audio.footstep(surface, pos, strength, crouched)


## The crosshair camera: the eye camera in first person, the boom camera in third person.
## WeaponSystem aims along this one so the reticle is always the truth.
func aim_camera() -> Camera3D:
	if cam_rig != null:
		return cam_rig.active_camera()
	return _fps_camera


## Capsule height of the body right now (standing 1.80 m, crouched 1.28 m), used to place the
## headshot line on the victim instead of at a fixed world height.
func capsule_height() -> float:
	var shape := _collision.shape as CapsuleShape3D
	return shape.height if shape != null else STAND_HEIGHT


func _on_hit_confirmed(headshot: bool) -> void:
	if hud != null:
		hud.crosshair.show_hit(headshot)
	Audio.hitmarker(headshot)
	if cam_rig != null:
		cam_rig.add_shake(0.06)


func _on_ads_changed(weight: float) -> void:
	if hud != null:
		hud.crosshair.ads = weight


# =========================================================================================
#  Damage / death / respawn
# =========================================================================================

@rpc("any_peer", "reliable")
func receive_damage(amount: float, from_id: int, headshot: bool, _point: Vector3) -> void:
	if not is_multiplayer_authority() or is_dead:
		return
	health -= amount
	if hud != null:
		hud.set_health(health, MAX_HEALTH)
		hud.flash_damage(clampf(amount / 60.0, 0.1, 0.8))
	if cam_rig != null:
		cam_rig.add_shake(clampf(amount / 90.0, 0.05, 0.5))
	if health <= 0.0:
		health = 0.0
		_die(from_id, headshot)


func _die(_from_id: int, _headshot: bool) -> void:
	is_dead = true
	# Remember the view the player was using so respawning does not silently force third
	# person on someone who plays first person.
	if cam_rig != null:
		_view_before_death = cam_rig.third_person
	weapon_system.set_alive(false)
	if animator != null:
		animator.set_dead(true)
	if hud != null:
		hud.set_status("ÉLIMINÉ")
		hud.crosshair.visible_reticle = false
	if cam_rig != null:
		cam_rig.is_dead = true
		if not cam_rig.third_person:
			cam_rig.third_person = true
			cam_rig.apply_mode(true)
	_apply_visual_slot(weapon_slot)
	# Pause aware: a soldier must not respawn behind the pause menu.
	await get_tree().create_timer(RESPAWN_DELAY, false).timeout
	if not is_inside_tree():
		return
	_respawn()


func _respawn() -> void:
	health = MAX_HEALTH
	is_dead = false
	crouching = false
	_crouch_blend = 0.0
	_apply_capsule()
	weapon_system.set_alive(true)
	if animator != null:
		animator.set_dead(false)
	if hud != null:
		hud.set_health(health, MAX_HEALTH)
		hud.set_status("")
		hud.crosshair.visible_reticle = true
	_teleport_random()
	if cam_rig != null:
		cam_rig.is_dead = false
		cam_rig.third_person = _view_before_death
		cam_rig.apply_mode(_view_before_death)
	_apply_visual_slot(weapon_slot)


func _teleport_random() -> void:
	if spawns.is_empty():
		return
	var pos := spawns[randi() % spawns.size()]
	global_position = pos
	velocity = Vector3.ZERO
	_last_position = pos


func is_sprinting() -> bool:
	return sprinting


func _exit_tree() -> void:
	pass
