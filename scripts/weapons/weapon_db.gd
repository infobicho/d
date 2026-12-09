class_name WeaponDB
extends RefCounted
## The three weapons of the game. Numbers follow real-world ballistics and cadence:
##   M9      9x19 mm,  semi-auto, 15-round magazine,  ~420 rpm practical split
##   AKM     7.62x39,  full-auto 600 rpm, 30-round magazine, heavy recoil
##   M870    12 gauge, pump action, 6 shells, 9 pellets, brutal close range
## Ordered by slot (1 = sidearm, 2 = rifle, 3 = shotgun).

static func all() -> Array[WeaponData]:
	return [pistol(), rifle(), shotgun()]


static func by_id(id: StringName) -> WeaponData:
	for w in all():
		if w.id == id:
			return w
	return null


static func pistol() -> WeaponData:
	var w := WeaponData.new()
	w.id = &"pistol"
	w.display_name = "M9"
	w.category = "PISTOL"
	w.model_path = "res://imports/weapons/pistol_m9.glb"
	w.damage = 26.0
	w.rpm = 430.0
	w.fire_mode = WeaponData.FireMode.SEMI
	w.mag_size = 15
	w.reserve = 60
	w.reload_time = 1.62
	w.reload_empty_extra = 0.42
	w.spread_hip = 1.9
	w.spread_ads = 0.14
	w.spread_move = 2.2
	w.spread_air = 6.0
	w.spread_per_shot = 0.45
	w.spread_max = 3.6
	w.reload_phase_out = 0.24
	w.reload_phase_in = 0.70
	w.reload_phase_bolt = 0.86
	w.falloff_near = 22.0
	w.falloff_far = 70.0
	w.falloff_min_mult = 0.45
	w.recoil_pattern = PackedVector2Array([
		Vector2(0.00, 1.55), Vector2(-0.14, 1.10), Vector2(0.20, 0.95), Vector2(-0.10, 0.85),
		Vector2(0.24, 0.80), Vector2(-0.20, 0.75), Vector2(0.14, 0.70), Vector2(-0.12, 0.65),
	])
	w.recoil_visual = 0.85
	w.shake_strength = 0.22
	w.ads_fov = 54.0
	w.ads_time = 0.15
	# The model's origin sits at the middle of the gun, so the offset has to clear the whole
	# butt: at -0.285 the pistol's rear sight sat 18 cm from the eye and the gun covered 93 %
	# of the frame height.
	w.view_offset = Vector3(0.145, -0.150, -0.420)
	w.view_rotation_deg = Vector3(0.0, 3.0, 0.0)
	w.view_kick_rot = 8.0
	w.sound_shot = _variants("res://audio/weapons/pistol_fire_", 4, ".wav")
	w.sound_shot_far = "res://audio/weapons/pistol_fire_far.wav"
	w.sound_mag_out = "res://audio/mech/pistol_mag_out.wav"
	w.sound_mag_in = "res://audio/mech/pistol_mag_in.wav"
	w.sound_bolt_release = "res://audio/mech/pistol_slide_release.wav"
	w.shell_kind = "brass"
	w.muzzle_scale = 0.8
	return w


static func rifle() -> WeaponData:
	var w := WeaponData.new()
	w.id = &"rifle"
	w.display_name = "AKM"
	w.category = "RIFLE"
	w.model_path = "res://imports/weapons/akm.glb"
	w.damage = 39.0
	w.rpm = 600.0
	w.fire_mode = WeaponData.FireMode.AUTO
	w.mag_size = 30
	w.reserve = 120
	w.reload_time = 2.35
	w.reload_empty_extra = 0.70
	w.spread_hip = 3.4
	w.spread_ads = 0.09
	w.spread_move = 4.2
	w.spread_air = 9.0
	w.spread_per_shot = 0.22
	w.spread_max = 4.8
	w.spread_recovery = 6.0
	w.reload_phase_out = 0.19     # AK mags rock out of the well before they drop
	w.reload_phase_in = 0.66
	w.reload_phase_bolt = 0.84
	w.falloff_near = 45.0
	w.falloff_far = 140.0
	w.falloff_min_mult = 0.62
	w.headshot_mult = 2.0
	w.recoil_pattern = PackedVector2Array([
		Vector2(0.00, 1.35), Vector2(-0.22, 1.15), Vector2(0.30, 1.05), Vector2(-0.28, 0.95),
		Vector2(0.38, 0.90), Vector2(-0.35, 0.88), Vector2(0.42, 0.82), Vector2(-0.40, 0.80),
		Vector2(0.30, 0.78), Vector2(-0.26, 0.75), Vector2(0.34, 0.72), Vector2(-0.30, 0.70),
	])
	w.recoil_visual = 1.0
	w.shake_strength = 0.30
	w.ads_fov = 46.0
	w.ads_time = 0.20
	# At the old -0.315 the rifle's butt ended 6 mm BEHIND the camera plane and the receiver
	# filled two thirds of the screen. A small yaw brings the muzzle in towards the reticle.
	w.view_offset = Vector3(0.135, -0.185, -0.720)
	w.view_rotation_deg = Vector3(0.0, 4.0, 0.0)
	w.view_kick_rot = 5.5
	w.sound_shot = _variants("res://audio/weapons/ak_fire_", 4, ".wav")
	w.sound_shot_far = "res://audio/weapons/ak_fire_far.wav"
	w.sound_mag_out = "res://audio/mech/ak_mag_out.wav"
	w.sound_mag_in = "res://audio/mech/ak_mag_in.wav"
	w.sound_bolt_release = "res://audio/mech/ak_bolt_release.wav"
	w.shell_kind = "brass"
	w.muzzle_scale = 1.25
	return w


static func shotgun() -> WeaponData:
	var w := WeaponData.new()
	w.id = &"shotgun"
	w.display_name = "M870"
	w.category = "SHOTGUN"
	w.model_path = "res://imports/weapons/shotgun_m870.glb"
	w.damage = 13.5
	w.rpm = 75.0
	w.fire_mode = WeaponData.FireMode.PUMP
	w.pellets = 9
	w.range_m = 45.0
	w.mag_size = 6
	w.reserve = 30
	w.reload_time = 0.62          # per shell, see WeaponSystem (shell-by-shell reload)
	w.reload_empty_extra = 0.25
	w.pump_time = 0.58
	w.auto_reload_when_empty = false
	w.spread_hip = 5.2
	w.spread_ads = 1.55
	w.spread_move = 2.0
	w.spread_air = 5.0
	w.spread_per_shot = 0.0
	w.spread_max = 6.0
	w.falloff_near = 9.0
	w.falloff_far = 34.0
	w.falloff_min_mult = 0.22
	w.headshot_mult = 1.6
	w.recoil_pattern = PackedVector2Array([Vector2(0.0, 3.6), Vector2(0.35, 2.9)])
	w.recoil_visual = 1.7
	w.shake_strength = 0.65
	w.ads_fov = 60.0
	w.ads_time = 0.22
	w.recoil_recovery = 5.0
	# The worst offender: -0.300 left the butt 29 mm in front of the eye, so the shotgun
	# walled off the whole viewport.
	w.view_offset = Vector3(0.145, -0.180, -0.720)
	w.view_rotation_deg = Vector3(0.0, 4.0, 0.0)
	w.view_kick_rot = 14.0
	w.sound_shot = _variants("res://audio/weapons/shotgun_fire_", 3, ".wav")
	w.sound_shot_far = "res://audio/weapons/shotgun_fire_far.wav"
	w.sound_pump_back = "res://audio/mech/shotgun_pump_back.wav"
	w.sound_pump_fwd = "res://audio/mech/shotgun_pump_fwd.wav"
	w.sound_shell_in = "res://audio/mech/shotgun_shell_in.wav"
	w.sound_mag_in = "res://audio/mech/shotgun_shell_in.wav"
	w.shell_kind = "shell"
	w.muzzle_scale = 1.8
	return w


static func _variants(base: String, count: int, ext: String) -> Array[String]:
	var out: Array[String] = []
	for i in range(1, count + 1):
		out.append(base + str(i) + ext)
	return out
