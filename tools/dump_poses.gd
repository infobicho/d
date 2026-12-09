extends Node3D
## Dumps real skeleton poses of the soldier to tools/poses.json so they can be skinned and
## rendered outside the engine (tools/render_character.py). Headless only: no GPU needed.
##
##   godot --headless --path . res://tools/dump_poses.tscn

var _player: Node


func _ready() -> void:
	await get_tree().process_frame
	var scene := load("res://player.tscn") as PackedScene
	_player = scene.instantiate()
	_player.name = "1"
	add_child(_player)
	await get_tree().physics_frame
	await get_tree().process_frame

	var anim: CharacterAnimator = _player.animator
	if anim == null:
		push_error("no animator")
		get_tree().quit(1)
		return
	# Take manual control: the modifier must not advance while we pose it by hand.
	anim.active = false
	var sk: Skeleton3D = anim.skeleton

	# Equip the rifle and put the camera behind the shoulder so the pose is the real one.
	_player.weapon_system._equip(1, true)
	_player.cam_rig.third_person = true
	_player.cam_rig.apply_mode(true)
	_player._apply_visual_slot(1)
	await get_tree().process_frame

	var dt := 1.0 / 60.0
	var frames: Array = []

	# --- walk (jog) ------------------------------------------------------------------
	for i in 120:
		anim.set_state(4.2, false, true, 0.0)
		anim.set_look(0.0, 0.0)
		anim.set_move_dir(Vector2(0, -1))
		anim.update_pose(dt)
	for k in 3:
		for i in 7:
			anim.set_state(4.2, false, true, 0.0)
			anim.set_move_dir(Vector2(0, -1))
			anim.update_pose(dt)
		sk.force_update_all_bone_transforms()
		frames.append(_sample(sk, anim, "walk_%d" % k))

	# --- aiming ----------------------------------------------------------------------
	for i in 50:
		anim.set_state(0.0, false, true, 0.0)
		anim.set_look(deg_to_rad(-4.0), 1.0)
		anim.update_pose(dt)
	sk.force_update_all_bone_transforms()
	frames.append(_sample(sk, anim, "aim"))

	# --- aimed while walking ---------------------------------------------------------
	for i in 45:
		anim.set_state(2.0, false, true, 0.0)
		anim.set_look(deg_to_rad(-4.0), 1.0)
		anim.set_move_dir(Vector2(0, -1))
		anim.update_pose(dt)
	sk.force_update_all_bone_transforms()
	frames.append(_sample(sk, anim, "aim_walk"))

	# --- mid reload (magazine out) ---------------------------------------------------
	anim.set_look(0.0, 0.0)
	anim.start_reload(2.35, true)
	for i in 45:
		anim.set_state(0.0, false, true, 0.0)
		anim.update_pose(dt)
	sk.force_update_all_bone_transforms()
	frames.append(_sample(sk, anim, "reload"))

	var out := {
		"bone_count": sk.get_bone_count(),
		"names": [],
		"frames": frames,
	}
	for i in sk.get_bone_count():
		out.names.append(String(sk.get_bone_name(i)))
	var f := FileAccess.open("res://tools/poses.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(out))
	f.close()
	print("POSES_WRITTEN frames=%d bones=%d" % [frames.size(), sk.get_bone_count()])
	get_tree().quit(0 if frames.size() == 6 else 1)


func _sample(sk: Skeleton3D, anim: CharacterAnimator, label: String) -> Dictionary:
	var d := {"label": label, "bones": [], "weapon": _mat(anim.weapon_transform)}
	for i in sk.get_bone_count():
		d.bones.append({
			"g": _mat(sk.get_bone_global_pose(i)),
			"r": _mat(sk.get_bone_global_rest(i)),
		})
	return d


## Row-major 3x4: three basis rows then the origin.
func _mat(t: Transform3D) -> Array:
	return [
		t.basis.x.x, t.basis.x.y, t.basis.x.z,
		t.basis.y.x, t.basis.y.y, t.basis.y.z,
		t.basis.z.x, t.basis.z.y, t.basis.z.z,
		t.origin.x, t.origin.y, t.origin.z,
	]
