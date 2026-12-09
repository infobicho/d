class_name WeaponSystem
extends Node
## Per-player weapon logic: fire control, ballistics, recoil, reload choreography,
## weapon switching, ammo bookkeeping and all the world feedback that comes with them.
##
## Authority model: the owning client simulates its own shots and tells the victim's
## authority about the damage (reliable). Purely cosmetic effects are broadcast with
## call_local so every peer sees the same muzzle flash, tracer and impact.

signal ammo_changed(mag: int, reserve: int)
signal weapon_changed(data: WeaponData, slot: int)
signal fired(data: WeaponData, spread_deg: float)
signal recoil_applied(offset_deg: Vector2, shake: float)
signal reload_started(duration: float, empty: bool)
signal reload_finished()
signal reload_aborted()
signal ads_changed(weight: float)
signal hit_confirmed(headshot: bool)
signal switch_started(slot: int)
signal shot_blocked(reason: String)

const HEAD_HEIGHT_FRACTION := 0.83  # top 17 % of the capsule counts as the head
const STANDING_CAPSULE := 1.80
const HIT_LIMB_HEIGHT := 0.62

var player: CharacterBody3D
var camera: Camera3D
var view: WeaponVisual
var world_view: WeaponVisual

var weapons: Array[WeaponData] = []
var slot := 0
var data: WeaponData

var ammo_by_id: Dictionary = {}       # id -> {mag:int, reserve:int}
var reloading := false
var switching := false
var trigger_held := false
var want_ads := false
var ads_weight := 0.0
var alive := true
var input_enabled := true

var _cooldown := 0.0
var _bloom := 0.0
var _recoil_index := 0
var _recoil_timer := 0.0
var _reload_serial := 0
var _semi_latch := false

var _started := false


func setup(p: CharacterBody3D, cam: Camera3D, fps_view: WeaponVisual, tp_view: WeaponVisual) -> void:
	player = p
	camera = cam
	view = fps_view
	world_view = tp_view
	weapons = WeaponDB.all()
	for w in weapons:
		ammo_by_id[w.id] = {"mag": w.mag_size, "reserve": w.reserve}
	slot = 1 if weapons.size() > 1 else 0
	_equip(slot, true)
	_started = true


# =========================================================================================
#  Input surface (called by PlayerController)
# =========================================================================================

func set_trigger(held: bool) -> void:
	if not input_enabled or not alive:
		trigger_held = false
		return
	if held:
		if not trigger_held:
			_semi_latch = false
		trigger_held = true
	else:
		trigger_held = false


func set_aim(held: bool) -> void:
	if not input_enabled or not alive:
		want_ads = false
		return
	want_ads = held


func request_reload() -> void:
	if not input_enabled or not alive or reloading or switching:
		return
	start_reload()


func request_switch(target: int) -> void:
	if not input_enabled or not alive or switching:
		return
	if target < 0 or target >= weapons.size() or target == slot:
		return
	switch_to(target)


func cycle(direction: int) -> void:
	if weapons.is_empty():
		return
	var next := (slot + direction + weapons.size()) % weapons.size()
	request_switch(next)


# =========================================================================================
#  Frame update
# =========================================================================================

func _physics_process(delta: float) -> void:
	if not _started or not is_multiplayer_authority():
		return
	_cooldown = maxf(_cooldown - delta, 0.0)
	_recoil_timer = maxf(_recoil_timer - delta, 0.0)
	if _recoil_timer <= 0.0:
		_recoil_index = 0
	_bloom = maxf(_bloom - data.spread_recovery * delta, 0.0)

	var target_ads := 1.0 if (want_ads and alive and not reloading and not switching and not _is_sprinting()) else 0.0
	ads_weight = move_toward(ads_weight, target_ads, delta / maxf(data.ads_time, 0.02))
	ads_changed.emit(ads_weight)

	if not alive:
		return

	var can_press := trigger_held and not switching and not reloading and _cooldown <= 0.0
	if can_press:
		if data.fire_mode == WeaponData.FireMode.AUTO or not _semi_latch:
			_try_fire()
			_semi_latch = true
	elif trigger_held and data.fire_mode != WeaponData.FireMode.AUTO:
		_semi_latch = true

	if view != null:
		view.ads_weight = ads_weight
		view.set_locomotion(Vector2(player.velocity.x, player.velocity.z).length(),
				not player.is_on_floor())
	if world_view != null:
		world_view.ads_weight = ads_weight


func _is_sprinting() -> bool:
	if player == null:
		return false
	if player.has_method("is_sprinting"):
		return player.call("is_sprinting")
	return false


# =========================================================================================
#  Firing
# =========================================================================================

func current_spread_deg() -> float:
	var speed := Vector2(player.velocity.x, player.velocity.z).length()
	var base := lerpf(data.spread_hip, data.spread_ads, ads_weight)
	var movement := clampf(speed / 7.0, 0.0, 1.0) * data.spread_move * (1.0 - ads_weight * 0.55)
	var air := 0.0 if player.is_on_floor() else data.spread_air
	var crouch_bonus := 0.85 if player.get("crouching") == true else 1.0
	return clampf((base + movement + air + _bloom) * crouch_bonus, 0.02, 9.0)


func _try_fire() -> void:
	if data == null:
		return
	if reloading:
		if data.fire_mode == WeaponData.FireMode.PUMP and reloading:
			_cancel_reload_for_fire()
		else:
			# A hook for the HUD (and for tests) to tell the player *why* nothing happened.
			shot_blocked.emit("reloading")
			return
	var state: Dictionary = ammo_by_id[data.id]
	if int(state.mag) <= 0:
		_cooldown = 0.25
		_play_dry()
		shot_blocked.emit("empty")
		if data.auto_reload_when_empty:
			start_reload()
		return
	state.mag = int(state.mag) - 1
	ammo_by_id[data.id] = state
	_cooldown = data.fire_interval()
	ammo_changed.emit(int(state.mag), int(state.reserve))

	var spread := current_spread_deg()
	_bloom = minf(_bloom + data.spread_per_shot, data.spread_max)
	_shoot_ray(spread)
	fired.emit(data, spread)

	# Recoil: pattern-driven so the spray is learnable, like a real shooter.
	var idx := mini(_recoil_index, data.recoil_pattern.size() - 1)
	var pattern := data.recoil_pattern[idx]
	_recoil_index += 1
	_recoil_timer = 0.35
	var scale := lerpf(1.0, data.ads_recoil_scale, ads_weight)
	recoil_applied.emit(pattern * scale, data.shake_strength * (1.0 - ads_weight * 0.25))

	if view != null:
		view.kick(data.recoil_visual)
	if world_view != null:
		world_view.kick(data.recoil_visual)

	_broadcast_shot()

	if data.fire_mode == WeaponData.FireMode.PUMP:
		await _wait(data.pump_time * 0.35)
		if not is_inside_tree():
			return
		var vis := active_visual()
		if vis != null:
			vis.play_pump()
		_pump_sequence()


## The camera the crosshair belongs to: the active one, which is the eye camera in first
## person and the boom camera in third person. Shooting from the FPS camera while the third
## person view was up made every shot miss by the boom's pitch: that is the whole reason the
## third person view was unplayable.
func aim_camera() -> Camera3D:
	if player != null and player.has_method("aim_camera"):
		var c: Camera3D = player.aim_camera()
		if c != null:
			return c
	return camera


func _shoot_ray(spread_deg: float) -> void:
	var cam := aim_camera()
	if cam == null:
		return
	var origin := cam.global_position
	var forward := -cam.global_transform.basis.z
	var up := cam.global_transform.basis.y
	var right := cam.global_transform.basis.x
	var mask := 0b11  # world + players
	var exclude: Array[RID] = [player.get_rid()]

	var muzzle_pos := origin
	var vis := active_visual()
	if vis != null:
		muzzle_pos = vis.muzzle_transform().origin

	var space := player.get_world_3d().direct_space_state
	for pellet in data.pellets:
		var dir := _spread_direction(forward, right, up, spread_deg)
		var query := PhysicsRayQueryParameters3D.create(origin, origin + dir * data.range_m, mask, exclude)
		query.collide_with_areas = false
		var res := space.intersect_ray(query)
		var end_point: Vector3
		if res.is_empty():
			end_point = origin + dir * data.range_m
		else:
			end_point = res.position
			_apply_hit(res, dir)
		# Only draw a couple of tracers per shotgun blast: 9 lines is visual noise.
		if pellet < 2 or data.pellets == 1:
			_broadcast_tracer(muzzle_pos, end_point)


# (No "behind the shooter" filter: the ray now starts at the active camera and only the
# shooter's own body is excluded, so a target one metre away takes damage like any other.
# The old camera-to-feet heuristic silently discarded every hit inside 1.5 m.)

func _spread_direction(forward: Vector3, right: Vector3, up: Vector3, spread_deg: float) -> Vector3:
	if spread_deg <= 0.001:
		return forward
	# Uniform point in a cone (sqrt keeps the distribution even, not centre-heavy).
	var angle := deg_to_rad(spread_deg) * sqrt(randf())
	var roll := randf() * TAU
	var offset := right * (cos(roll) * tan(angle)) + up * (sin(roll) * tan(angle))
	return (forward + offset).normalized()


func _apply_hit(res: Dictionary, dir: Vector3) -> void:
	var collider: Object = res.collider
	var point: Vector3 = res.position
	var normal: Vector3 = res.normal
	if collider is CharacterBody3D and collider.has_method("receive_damage"):
		var victim := collider as CharacterBody3D
		var height := point.y - victim.global_position.y
		# The head line follows the victim's own capsule, so a crouched soldier can still be
		# headshot (the fixed 1.50 m line sat above a 1.28 m crouched body).
		var cap := STANDING_CAPSULE
		if victim.has_method("capsule_height"):
			cap = victim.capsule_height()
		var head := height >= cap * HEAD_HEIGHT_FRACTION
		var limb := height <= HIT_LIMB_HEIGHT
		var mult := 1.0
		if head:
			mult = data.headshot_mult
		elif limb:
			mult = data.limb_mult
		var cam_ref := aim_camera()
		var distance := point.distance_to(cam_ref.global_position if cam_ref != null else point)
		var dmg := data.effective_damage(distance) * mult
		# Offline there is nobody to RPC to: apply the damage locally. In a session the victim's
		# authority owns its health, so the hit is sent there.
		if victim.get_multiplayer_authority() == multiplayer.get_unique_id() \
				or not multiplayer.has_multiplayer_peer():
			victim.receive_damage(dmg, multiplayer.get_unique_id(), head, point)
		else:
			victim.rpc_id(victim.get_multiplayer_authority(), "receive_damage",
					dmg, multiplayer.get_unique_id(), head, point)
		var surface := &"flesh"
		_broadcast_impact(point, normal.lerp(-dir, 0.5).normalized(), surface)
		hit_confirmed.emit(head)
	else:
		var surface := AudioDirector.surface_from(collider)
		_broadcast_impact(point, normal, surface)


# =========================================================================================
#  Reload
# =========================================================================================

func start_reload() -> void:
	if reloading or data == null:
		return
	var state: Dictionary = ammo_by_id[data.id]
	if int(state.mag) >= data.mag_size or int(state.reserve) <= 0:
		return
	if data.fire_mode == WeaponData.FireMode.PUMP:
		_shell_reload()
		return
	_do_reload()


func _do_reload() -> void:
	reloading = true
	_reload_serial += 1
	var serial := _reload_serial
	var state: Dictionary = ammo_by_id[data.id]
	var empty := int(state.mag) == 0
	var duration := data.reload_time + (data.reload_empty_extra if empty else 0.0)
	reload_started.emit(duration, empty)
	if view != null:
		view.play_reload(duration, empty, true)
	if world_view != null:
		world_view.play_reload(duration, empty, true)

	# One timeline drives the model, the sound and the physical magazine. The magazine falls
	# exactly when the hand pulls it out, and the fresh one seats exactly when you hear it.
	await _wait(duration * data.reload_phase_out)
	if serial != _reload_serial or not reloading:
		return
	drop_current_magazine()
	_play_mech(data.sound_mag_out, -8.0, 0.04)

	await _wait(duration * (data.reload_phase_in - data.reload_phase_out))
	if serial != _reload_serial or not reloading:
		return
	_play_mech(data.sound_mag_in, -7.0, 0.04)

	await _wait(duration * (data.reload_phase_bolt - data.reload_phase_in))
	if serial != _reload_serial or not reloading:
		return
	if empty:
		_play_mech(data.sound_bolt_release, -7.0, 0.05)

	await _wait(duration * (1.0 - data.reload_phase_bolt))
	if serial != _reload_serial or not reloading:
		return
	_finish_reload()


func _shell_reload() -> void:
	reloading = true
	_reload_serial += 1
	var serial := _reload_serial
	while true:
		var state_now: Dictionary = ammo_by_id[data.id]
		if int(state_now.mag) >= data.mag_size or int(state_now.reserve) <= 0:
			break
		# One shell is one complete loading cycle: the soldier and the model replay the insert
		# pose for every shell instead of freezing after the first one for the rest of the reload.
		reload_started.emit(data.reload_time, false)
		if view != null:
			view.play_reload(data.reload_time, false, false)
		if world_view != null:
			world_view.play_reload(data.reload_time, false, false)
		_play_mech(data.sound_shell_in, -8.0, 0.05)
		if view != null:
			view.play_shell_in()
		# The counter must tick when the shell is seated, half-way through the insert, not
		# the instant the animation starts (it used to run ~0.6 s ahead of the model).
		await _wait(data.reload_time * 0.55)
		if serial != _reload_serial or not is_inside_tree():
			return
		state_now.mag = int(state_now.mag) + 1
		state_now.reserve = int(state_now.reserve) - 1
		ammo_by_id[data.id] = state_now
		ammo_changed.emit(int(state_now.mag), int(state_now.reserve))
		await _wait(data.reload_time * 0.45)
		if serial != _reload_serial or not is_inside_tree():
			return
	_finish_reload()


func _finish_reload() -> void:
	if not reloading:
		return
	var state: Dictionary = ammo_by_id[data.id]
	var needed := data.mag_size - int(state.mag)
	var taken := mini(needed, int(state.reserve))
	state.mag = int(state.mag) + taken
	state.reserve = int(state.reserve) - taken
	# A pump shotgun loads shell by shell and already consumed its reserve; do not double-dip.
	if data.fire_mode == WeaponData.FireMode.PUMP:
		state.mag = mini(int(state.mag), data.mag_size)
	ammo_by_id[data.id] = state
	reloading = false
	ammo_changed.emit(int(state.mag), int(state.reserve))
	reload_finished.emit()


func _cancel_reload_for_fire() -> void:
	_reload_serial += 1
	reloading = false
	reload_aborted.emit()
	if view != null:
		view.abort_reload()
	if world_view != null:
		world_view.abort_reload()


# =========================================================================================
#  Switching
# =========================================================================================

func switch_to(target: int) -> void:
	if switching or target == slot:
		return
	switching = true
	switch_started.emit(target)
	_cancel_reload_for_fire()
	_broadcast_switch(&"lower")
	_tween_switch_down()
	await _wait(data.view_switch_lower)
	if not is_inside_tree():
		return
	_equip(target, false)
	_broadcast_switch(&"raise")
	await _wait(data.view_switch_raise)
	if not is_inside_tree():
		return
	switching = false


func _tween_switch_down() -> void:
	if view == null:
		return
	var tw := create_tween()
	tw.tween_method(func(v: float) -> void: view.set_switch(v), 0.0, 1.0,
			data.view_switch_lower).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)


func _equip(target: int, initial: bool) -> void:
	slot = clampi(target, 0, weapons.size() - 1)
	data = weapons[slot]
	var state: Dictionary = ammo_by_id[data.id]
	ammo_changed.emit(int(state.mag), int(state.reserve))
	weapon_changed.emit(data, slot)
	if view != null:
		view.set_switch(1.0)
		if not initial:
			var tw := create_tween()
			tw.tween_method(func(v: float) -> void: view.set_switch(v), 1.0, 0.0,
					data.view_switch_raise).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		else:
			view.set_switch(0.0)


# =========================================================================================
#  Effects / RPC
# =========================================================================================

func _networked() -> bool:
	var peer := multiplayer.multiplayer_peer
	return peer != null and not (peer is OfflineMultiplayerPeer)


## The model the player is actually looking at: the view model in first person, the world
## model in third person. Effects must come from this one, otherwise in third person the
## muzzle flash and the ejected magazine appear on the hidden first person gun in front of
## the camera instead of on the gun in the soldier's hands.
func active_visual() -> WeaponVisual:
	if view != null and view.visible:
		return view
	if world_view != null and world_view.visible:
		return world_view
	return view if view != null else world_view


## Every cosmetic event is replicated from the FX autoload. It exists on every peer with
## the same path, whereas this WeaponSystem is only built by the client that owns the
## soldier: a remote shot that called an RPC here used to hit a node that did not exist
## on the other machines, which is why nobody else saw the flash, the tracer or the sound.
func _broadcast_shot() -> void:
	var vis := active_visual()
	var muzzle := vis.muzzle_transform() if vis != null else Transform3D(Basis(), player.global_position)
	var eject := vis.eject_transform() if vis != null else muzzle
	# Casings leave the ejection port on the weapon's right side, up and out — not backwards
	# (the barrel is -Z, so the old +Z handed every shell a 180 degree error).
	var dir := (vis.global_transform.basis.x + Vector3.UP * 0.45).normalized() \
			if vis != null else Vector3.RIGHT
	if _networked():
		FX.net_shot.rpc(muzzle, data.id, eject, dir)
	else:
		FX.net_shot(muzzle, data.id, eject, dir)


func _broadcast_tracer(from: Vector3, to: Vector3) -> void:
	if _networked():
		FX.net_tracer.rpc(from, to)
	else:
		FX.net_tracer(from, to)


func _broadcast_impact(point: Vector3, normal: Vector3, surface: StringName) -> void:
	if _networked():
		FX.net_impact.rpc(point, normal, surface)
	else:
		FX.net_impact(point, normal, surface)


func _play_mech(path: String, vol: float, jitter := 0.05) -> void:
	if path.is_empty():
		return
	var at := player.global_position
	if _networked():
		FX.net_mech.rpc(path, at, vol, jitter)
	else:
		FX.net_mech(path, at, vol, jitter)


func _play_dry() -> void:
	_play_mech(data.sound_dry, -8.0, 0.05)


func _broadcast_switch(event: StringName) -> void:
	_play_mech(data.sound_raise if event == &"raise" else data.sound_lower, -11.0, 0.04)


func _pump_sequence() -> void:
	_play_mech(data.sound_pump_back, -6.0, 0.04)
	await _wait(0.13)
	_play_mech(data.sound_pump_fwd, -6.0, 0.04)


func _wait(t: float) -> void:
	if t <= 0.0:
		return
	# process_always = false: a reload or a weapon switch must freeze with the match when the
	# pause menu is up, otherwise the magazine seats itself while time stands still.
	await get_tree().create_timer(t, false).timeout


# =========================================================================================
#  Queries for HUD / controller
# =========================================================================================

func magazine() -> int:
	if data == null:
		return 0
	return int(ammo_by_id[data.id].mag)


func reserve() -> int:
	if data == null:
		return 0
	return int(ammo_by_id[data.id].reserve)


func is_aiming() -> bool:
	return ads_weight > 0.5


func is_busy() -> bool:
	return reloading or switching


func set_alive(v: bool) -> void:
	alive = v
	if not v:
		trigger_held = false
		want_ads = false
		_cancel_reload_for_fire()


## Drops the magazine the player is looking at as a real rigid body: it falls, tumbles and
## rattles on the floor instead of simply disappearing into the animation.
func drop_current_magazine() -> void:
	if data != null and data.fire_mode == WeaponData.FireMode.PUMP:
		return  # pump shotguns are fed through the port, there is no box to drop
	var vis := active_visual()
	if vis == null:
		return
	var mesh := vis.magazine_mesh()
	if mesh == null:
		return
	var xf := vis.magazine.global_transform if vis.magazine != null else vis.global_transform
	FX.drop_mag(xf, mesh, vis.magazine_material())
