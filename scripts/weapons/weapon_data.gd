class_name WeaponData
extends Resource
## Immutable description of one weapon. Everything that differs between weapons lives here:
## ballistics, recoil pattern, animation timings, view-model placement, sounds.
## Tuning a weapon never requires touching code.

enum FireMode { SEMI, AUTO, PUMP }

@export var id: StringName = &"pistol"
@export var display_name: String = "M9"
@export var category: String = "PISTOL"
@export var model_path: String = "res://imports/weapons/pistol_m9.glb"

# --- Ballistics --------------------------------------------------------------------------
@export var damage: float = 26.0
@export var rpm: float = 420.0
@export var fire_mode: FireMode = FireMode.SEMI
@export var pellets: int = 1
@export var range_m: float = 120.0
@export var falloff_near: float = 28.0
@export var falloff_far: float = 90.0
@export var falloff_min_mult: float = 0.55
@export var headshot_mult: float = 2.1
@export var limb_mult: float = 0.8

# --- Ammo --------------------------------------------------------------------------------
@export var mag_size: int = 15
@export var reserve: int = 60
@export var reload_time: float = 1.75
@export var reload_empty_extra: float = 0.45
@export var pump_time: float = 0.55
@export var auto_reload_when_empty: bool = true

# --- Accuracy (degrees, half-angle) ------------------------------------------------------
@export var spread_hip: float = 2.4
@export var spread_ads: float = 0.18
@export var spread_move: float = 2.6
@export var spread_air: float = 7.0
@export var spread_per_shot: float = 0.35
@export var spread_max: float = 5.5
@export var spread_recovery: float = 7.0

# --- Recoil ------------------------------------------------------------------------------
## Degrees per shot, cycled: x = yaw, y = pitch. Reset after 0.35 s without firing.
@export var recoil_pattern: PackedVector2Array = PackedVector2Array([
	Vector2(0.00, 1.40), Vector2(-0.16, 1.20), Vector2(0.22, 1.05), Vector2(-0.10, 0.95),
	Vector2(0.30, 0.90), Vector2(-0.26, 0.85), Vector2(0.16, 0.80), Vector2(-0.18, 0.75),
])
@export var recoil_recovery: float = 9.0
@export var recoil_visual: float = 1.0
@export var shake_strength: float = 0.35
@export var ads_recoil_scale: float = 0.72

# --- Reload choreography -------------------------------------------------------------------
## Fractions of the whole reload at which each event happens. The animation, the sound and
## the physical magazine drop all read these numbers, so they can never drift apart.
@export var reload_phase_out: float = 0.22     # the magazine leaves the well
@export var reload_phase_in: float = 0.72      # the fresh magazine seats
@export var reload_phase_bolt: float = 0.88    # charging handle / slide release

# --- Aiming ------------------------------------------------------------------------------
@export var ads_fov: float = 52.0
@export var ads_time: float = 0.17
@export var hip_fov: float = 78.0

# --- View model --------------------------------------------------------------------------
@export var view_offset: Vector3 = Vector3(0.165, -0.155, -0.30)
@export var view_rotation_deg: Vector3 = Vector3(0.0, 0.0, 0.0)
@export var view_kick_rot: float = 7.0
@export var view_switch_lower: float = 0.22
@export var view_switch_raise: float = 0.26

# --- Audio -------------------------------------------------------------------------------
@export var sound_shot: Array[String] = []
@export var sound_shot_far: String = ""
@export var sound_mag_out: String = "res://audio/mech/mag_out.wav"
@export var sound_mag_in: String = "res://audio/mech/mag_in.wav"
@export var sound_bolt_release: String = "res://audio/mech/bolt_release.wav"
@export var sound_pump_back: String = "res://audio/mech/shotgun_pump_back.wav"
@export var sound_pump_fwd: String = "res://audio/mech/shotgun_pump_fwd.wav"
@export var sound_shell_in: String = "res://audio/mech/shotgun_shell_in.wav"
@export var sound_dry: String = "res://audio/mech/dry_fire.wav"
@export var sound_raise: String = "res://audio/mech/weapon_raise.wav"
@export var sound_lower: String = "res://audio/mech/weapon_lower.wav"

# --- Feedback ----------------------------------------------------------------------------
@export var shell_kind: String = "brass"   # brass | shell
@export var muzzle_scale: float = 1.0


func fire_interval() -> float:
	return 60.0 / maxf(rpm, 1.0)


func is_automatic() -> bool:
	return fire_mode == FireMode.AUTO


func effective_damage(distance: float) -> float:
	var t := clampf(inverse_lerp(falloff_near, falloff_far, distance), 0.0, 1.0)
	return damage * lerpf(1.0, falloff_min_mult, t)
