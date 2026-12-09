extends Node3D
## Numeric report on how the first person weapon is framed, in hip fire and in ADS.
##
##   godot --path . res://tests/pose_check.tscn
##
## It prints only numbers and never touches the camera's "current" flag, so it is safe to run
## from the editor without anything on screen changing. For pictures of the same states, use
## res://tests/visual_bench.tscn instead.
##
## The thing it guards against: the weapon models have their origin in the middle of the gun,
## so a hip offset that looks sane in metres can push the butt past the camera plane, and the
## gun then covers most of the screen.

var player: Node3D
var _fps_camera: Camera3D


func _ready() -> void:
	var scene := load("res://player.tscn") as PackedScene
	player = scene.instantiate()
	player.name = "1"
	add_child(player)
	await get_tree().physics_frame
	await get_tree().physics_frame
	await get_tree().physics_frame
	_report()


func _report() -> void:
	var ws: WeaponSystem = player.weapon_system
	var rig: CameraRig = player.cam_rig
	if ws == null or rig == null:
		print("pose_check: no weapon system (the scene must be the authority)")
		return
	_fps_camera = rig.fps_camera
	print("\n=========== first person weapon framing ===========")
	print("the gun should cover well under half the frame, and nothing should sit in front of")
	print("the eye (a value below ~0.15 m means the model is in the camera's face)")
	for slot in 3:
		ws._equip(slot, true)
		player._apply_visual_slot(slot)
		var vis: WeaponVisual = ws.view
		if vis == null:
			continue
		print("\n%s  hip_offset=%s  rot=%s" % [ws.data.id, ws.data.view_offset, ws.data.view_rotation_deg])
		for mode in ["hip", "ads"]:
			ws.ads_weight = 0.0 if mode == "hip" else 1.0
			vis.ads_weight = ws.ads_weight
			for i in 3:
				vis._process(0.016)
			var near := _nearest_vertex(vis)
			var cover := _screen_bbox(vis)
			print("   %-4s nearest geometry %.3f m, projected %.0f%% wide x %.0f%% tall"
					% [mode, near, cover.x, cover.y])
	print("===================================================\n")


func _meshes(n: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		out.append_array(_meshes(c))
	return out


func _nearest_vertex(vis: Node3D) -> float:
	var inv: Transform3D = _fps_camera.global_transform.affine_inverse()
	var nearest := 1e9
	for mi in _meshes(vis):
		if not mi.is_visible_in_tree() or mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for v in verts:
				nearest = minf(nearest, (inv * (mi.global_transform * v)).length())
	return nearest


func _screen_bbox(vis: Node3D) -> Vector2:
	var inv: Transform3D = _fps_camera.global_transform.affine_inverse()
	var half_h := tan(deg_to_rad(_fps_camera.fov * 0.5))
	var half_w := half_h * (16.0 / 9.0)
	var mn := Vector2(1e9, 1e9)
	var mx := Vector2(-1e9, -1e9)
	for mi in _meshes(vis):
		if not mi.is_visible_in_tree() or mi.mesh == null:
			continue
		var a := mi.mesh.get_aabb()
		for corner in 8:
			var p := a.position + Vector3(
					a.size.x if (corner & 1) else 0.0,
					a.size.y if (corner & 2) else 0.0,
					a.size.z if (corner & 4) else 0.0)
			var c := inv * (mi.global_transform * p)
			if c.z > -0.05:
				continue
			var n := Vector2((c.x / -c.z) / half_w, (c.y / -c.z) / half_h)
			mn = mn.min(n)
			mx = mx.max(n)
	if mn.x > mx.x:
		return Vector2.ZERO
	return Vector2((mx.x - mn.x) * 0.5, (mx.y - mn.y) * 0.5) * 100.0
