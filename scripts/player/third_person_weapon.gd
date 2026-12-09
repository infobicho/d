class_name ThirdPersonWeapon
extends Node3D
## Socket that carries the weapon in the character's hands. The animator owns the socket
## transform (so the gun follows the torso, the aim and the reload), and this node simply
## forwards its grip markers back to the animator so the arm IK closes on the real model.

var visual: WeaponVisual
var animator: CharacterAnimator
var _recoil := 0.0
var _recoil_vel := 0.0


func set_visual(v: WeaponVisual, anim: CharacterAnimator) -> void:
	visual = v
	animator = anim
	if visual != null:
		visual.socket_mode = true
		# Visibility is owned by PlayerController._apply_visual_slot(): forcing it visible
		# here used to keep the world model rendered inside the first person camera.
		_refresh_grips()


func kick(strength: float) -> void:
	_recoil_vel += strength * 3.2


func _refresh_grips() -> void:
	if visual == null or animator == null:
		return
	var gr := visual.grip_local("GripRight", Vector3(0.0, -0.02, 0.055))
	var gl := visual.grip_local("GripLeft", Vector3(0.0, 0.02, -0.30))
	animator.set_weapon_grips(gr, gl)


func _process(delta: float) -> void:
	if visual == null or animator == null:
		return
	var sk := animator.skeleton
	if sk == null:
		return
	_recoil_vel += (-180.0 * _recoil - 20.0 * _recoil_vel) * delta
	_recoil += _recoil_vel * delta
	var xf := sk.global_transform * animator.weapon_transform
	# Recoil is applied here so the socket itself stays physically consistent.
	xf.basis = xf.basis * Basis(Vector3.RIGHT, deg_to_rad(_recoil))
	global_transform = xf
