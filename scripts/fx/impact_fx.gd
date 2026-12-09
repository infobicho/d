extends Node
## World feedback: bullet holes, sparks, smoke, tracers, ejected brass, dropped magazines,
## and muzzle flashes. Everything is pooled and capped so a full-auto fight never tanks
## the frame rate, and every effect is created in code (no prefab dependencies).
##
## Autoload name: FX.

const MAX_DECALS := 72
const MAX_TRACERS := 24
const MAX_SHELLS := 32
const MAX_MAGS := 8

var _decals: Array[MeshInstance3D] = []
var _decal_index := 0
var _tracers: Array[MeshInstance3D] = []
var _tracer_index := 0
var _shells: Array[Node3D] = []
var _mags: Array[Node3D] = []
## Diagnostic counter used by tests/mp_net.gd: replicated gunshots received by this peer.
var shots_seen := 0

var _hole_texture: Texture2D
var _spark_mesh: QuadMesh
var _spark_material: StandardMaterial3D
var _smoke_material: StandardMaterial3D
var _tracer_mesh: CylinderMesh
var _tracer_material: StandardMaterial3D
var _flash_material: StandardMaterial3D


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_hole_texture = _make_bullet_hole_texture()
	_build_shared_resources()


# =========================================================================================
#  Public API
# =========================================================================================

func spawn_impact(pos: Vector3, normal: Vector3, surface: StringName, flesh := false) -> void:
	var host := _host()
	if host == null:
		return
	Audio.impact(surface, pos)
	if flesh:
		_blood(pos, normal)
		return
	_decal(pos, normal)
	_sparks(pos, normal, surface)
	if surface == &"metal":
		_ricochet_smoke(pos, normal)


func tracer(from: Vector3, to: Vector3) -> void:
	var host := _host()
	if host == null:
		return
	var mat: StandardMaterial3D = _tracer_material
	if mat == null:
		return
	var mi := _next_tracer(host)
	if mi == null:
		return
	var dist := from.distance_to(to)
	if dist < 0.2:
		return
	mi.mesh = _tracer_mesh
	mi.material_override = mat
	mi.visible = true
	mi.scale = Vector3(1, dist, 1)
	var shot_dir := (to - from).normalized()
	var up := Vector3.UP if absf(shot_dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	mi.global_transform = Transform3D(Basis.looking_at(shot_dir, up), (from + to) * 0.5)
	# Tracers live for a single frame or two: hide them on the next tick.
	get_tree().create_timer(0.045).timeout.connect(func() -> void:
		if is_instance_valid(mi):
			mi.visible = false)


func eject_shell(at: Vector3, direction: Vector3, kind: String) -> void:
	var host := _host()
	if host == null:
		return
	if _shells.size() >= MAX_SHELLS:
		var old: Node3D = _shells.pop_front()
		if is_instance_valid(old):
			old.queue_free()
	var body := RigidBody3D.new()
	body.collision_layer = 4
	body.collision_mask = 1
	body.gravity_scale = 1.2
	body.continuous_cd = false
	var mesh := CylinderMesh.new()
	if kind == "shell":
		mesh.top_radius = 0.0105
		mesh.bottom_radius = 0.0105
		mesh.height = 0.058
		mesh.radial_segments = 10
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.42, 0.06, 0.05)
		m.metallic = 0.35
		m.roughness = 0.45
		body.add_child(_mesh_instance(mesh, m))
	else:
		mesh.top_radius = 0.0045
		mesh.bottom_radius = 0.0048
		mesh.height = 0.019
		mesh.radial_segments = 8
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.72, 0.55, 0.22)
		m.metallic = 1.0
		m.roughness = 0.28
		body.add_child(_mesh_instance(mesh, m))
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.012, 0.012, 0.03 if kind != "shell" else 0.06)
	shape.shape = box
	body.add_child(shape)
	host.add_child(body)
	body.global_position = at
	body.rotation = Vector3(randf() * TAU, randf() * TAU, randf() * TAU)
	var right := direction.cross(Vector3.UP).normalized()
	body.linear_velocity = right * randf_range(1.6, 3.2) + Vector3.UP * randf_range(1.2, 2.2) \
		+ direction * randf_range(0.4, 1.4)
	body.angular_velocity = Vector3(randf_range(-16, 16), randf_range(-16, 16), randf_range(-16, 16))
	_shells.append(body)
	_auto_free(body, 5.0)
	body.body_entered.connect(_on_shell_hit.bind(body, kind))


func drop_mag(xform: Transform3D, mesh: Mesh, material: Material, kind := "mag") -> void:
	var host := _host()
	if host == null or mesh == null:
		return
	if _mags.size() >= MAX_MAGS:
		var old: Node3D = _mags.pop_front()
		if is_instance_valid(old):
			old.queue_free()
	var body := RigidBody3D.new()
	body.collision_layer = 4
	body.collision_mask = 1
	body.gravity_scale = 1.0
	body.add_child(_mesh_instance(mesh, material))
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = mesh.get_aabb().size.max(Vector3(0.02, 0.02, 0.02))
	shape.shape = box
	shape.position = mesh.get_aabb().get_center()
	body.add_child(shape)
	host.add_child(body)
	body.global_transform = xform
	body.linear_velocity = Vector3(randf_range(-0.25, 0.25), -0.4, randf_range(-0.25, 0.25))
	body.angular_velocity = Vector3(randf_range(-3, 3), randf_range(-3, 3), randf_range(-3, 3))
	_mags.append(body)
	_auto_free(body, 20.0)
	body.body_entered.connect(_on_mag_hit.bind(body, kind))


func muzzle_flash(parent: Node3D, scale := 1.0) -> void:
	if parent == null:
		return
	var flash := Node3D.new()
	var quad := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(0.22, 0.22) * scale
	quad.mesh = qm
	quad.material_override = _flash_material
	quad.rotation.z = randf() * TAU
	flash.add_child(quad)
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.72, 0.34)
	light.light_energy = 3.4 * scale
	light.omni_range = 4.5 * scale
	light.shadow_enabled = false
	flash.add_child(light)
	parent.add_child(flash)
	var tw := create_tween()
	tw.tween_property(light, "light_energy", 0.0, 0.055)
	tw.tween_callback(flash.queue_free)


# =========================================================================================
#  Replicated cosmetic events
# =========================================================================================
# These live on the FX autoload, not on the player's WeaponSystem. An autoload exists on
# every peer at the same path, while a WeaponSystem is only built by the client that owns
# that soldier. Routing them here is what makes a remote player's gun actually fire for
# everybody else: flash, tracer, cartridge case, gunshot and mechanical sounds.

@rpc("call_local", "unreliable_ordered")
func net_shot(muzzle: Transform3D, weapon_id: StringName, eject: Transform3D, eject_dir: Vector3) -> void:
	shots_seen += 1
	var data := WeaponDB.by_id(weapon_id)
	if data == null:
		return
	var cam := get_viewport().get_camera_3d()
	var distant := cam != null and cam.global_position.distance_to(muzzle.origin) > 30.0
	Audio.shot(data, muzzle.origin, distant)
	_flash_at(muzzle, data.muzzle_scale)
	if not distant:
		eject_shell(eject.origin, eject_dir, data.shell_kind)


@rpc("call_local", "unreliable_ordered")
func net_tracer(from: Vector3, to: Vector3) -> void:
	tracer(from, to)


@rpc("call_local", "reliable")
func net_impact(point: Vector3, normal: Vector3, surface: StringName) -> void:
	spawn_impact(point, normal, surface, surface == &"flesh")


@rpc("call_local", "unreliable_ordered")
func net_mech(path: String, pos: Vector3, vol: float, jitter: float) -> void:
	Audio.mech(path, pos, vol, jitter)


## Muzzle flash at a world transform, for peers that do not have the weapon model.
func _flash_at(xf: Transform3D, scale := 1.0) -> void:
	var host := _host()
	if host == null:
		return
	var holder := Node3D.new()
	var flash := Node3D.new()
	flash.name = "NetMuzzleFlash"
	var quad := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(0.22, 0.22) * scale
	quad.mesh = qm
	quad.material_override = _flash_material
	quad.rotation.z = randf() * TAU
	flash.add_child(quad)
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.72, 0.34)
	light.light_energy = 3.4 * scale
	light.omni_range = 4.5 * scale
	light.shadow_enabled = false
	flash.add_child(light)
	holder.add_child(flash)
	host.add_child(holder)
	holder.global_transform = xf
	var tw := create_tween()
	tw.tween_property(light, "light_energy", 0.0, 0.055)
	tw.tween_callback(holder.queue_free)


# =========================================================================================
#  Internals
# =========================================================================================

func _host() -> Node:
	var scene := get_tree().current_scene
	if scene == null:
		scene = get_tree().root
	return scene


func _mesh_instance(mesh: Mesh, material: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = material
	return mi


func _auto_free(node: Node, delay: float) -> void:
	var t := get_tree().create_timer(delay)
	t.timeout.connect(func() -> void:
		if is_instance_valid(node):
			node.queue_free())


func _decal(pos: Vector3, normal: Vector3) -> void:
	var host := _host()
	if host == null:
		return
	if _decals.is_empty():
		for i in MAX_DECALS:
			var mi := MeshInstance3D.new()
			var quad := QuadMesh.new()
			quad.size = Vector2(0.11, 0.11)
			mi.mesh = quad
			var mat := StandardMaterial3D.new()
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mat.albedo_texture = _hole_texture
			mat.albedo_color = Color(1, 1, 1, 1)
			mat.cull_mode = BaseMaterial3D.CULL_DISABLED
			mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
			mi.material_override = mat
			mi.visible = false
			host.add_child(mi)
			_decals.append(mi)
	var d := _decals[_decal_index % _decals.size()]
	_decal_index += 1
	d.visible = true
	d.global_position = pos + normal * 0.004
	var up := Vector3.UP if absf(normal.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
	d.look_at(d.global_position + normal, up)
	d.rotate_object_local(Vector3.FORWARD, randf() * TAU)
	var s := randf_range(0.75, 1.35)
	d.scale = Vector3(s, s, s)


func _sparks(pos: Vector3, normal: Vector3, surface: StringName) -> void:
	var host := _host()
	if host == null:
		return
	var p := GPUParticles3D.new()
	p.amount = 10 if surface == &"metal" else 6
	p.lifetime = 0.32
	p.one_shot = true
	p.explosiveness = 1.0
	p.local_coords = false
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.028, 0.028)
	mesh.material = _spark_material
	p.draw_pass_1 = mesh
	var pm := ParticleProcessMaterial.new()
	pm.direction = normal
	pm.spread = 55.0
	pm.initial_velocity_min = 2.4
	pm.initial_velocity_max = 6.5
	pm.gravity = Vector3(0, -9.8, 0)
	pm.scale_min = 0.6
	pm.scale_max = 1.4
	pm.color = Color(1.0, 0.75, 0.35)
	p.process_material = pm
	host.add_child(p)
	p.global_position = pos + normal * 0.02
	p.emitting = true
	_auto_free(p, 0.7)


func _ricochet_smoke(pos: Vector3, normal: Vector3) -> void:
	var host := _host()
	if host == null:
		return
	var p := GPUParticles3D.new()
	p.amount = 4
	p.lifetime = 0.5
	p.one_shot = true
	p.explosiveness = 1.0
	p.local_coords = false
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.14, 0.14)
	mesh.material = _smoke_material
	p.draw_pass_1 = mesh
	var pm := ParticleProcessMaterial.new()
	pm.direction = normal
	pm.spread = 30.0
	pm.initial_velocity_min = 0.3
	pm.initial_velocity_max = 1.1
	pm.gravity = Vector3(0, 0.4, 0)
	pm.scale_min = 0.7
	pm.scale_max = 1.8
	pm.color = Color(0.55, 0.55, 0.55, 0.35)
	p.process_material = pm
	host.add_child(p)
	p.global_position = pos + normal * 0.03
	p.emitting = true
	_auto_free(p, 1.0)


func _blood(pos: Vector3, normal: Vector3) -> void:
	var host := _host()
	if host == null:
		return
	var p := GPUParticles3D.new()
	p.amount = 8
	p.lifetime = 0.4
	p.one_shot = true
	p.explosiveness = 1.0
	p.local_coords = false
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.05, 0.05)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.albedo_color = Color(0.45, 0.03, 0.03)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh.material = m
	p.draw_pass_1 = mesh
	var pm := ParticleProcessMaterial.new()
	pm.direction = normal
	pm.spread = 40.0
	pm.initial_velocity_min = 0.8
	pm.initial_velocity_max = 2.6
	pm.gravity = Vector3(0, -9.8, 0)
	pm.scale_min = 0.6
	pm.scale_max = 1.5
	p.process_material = pm
	host.add_child(p)
	p.global_position = pos
	p.emitting = true
	_auto_free(p, 0.8)


func _next_tracer(host: Node) -> MeshInstance3D:
	if _tracers.is_empty():
		for i in MAX_TRACERS:
			var created := MeshInstance3D.new()
			created.visible = false
			host.add_child(created)
			_tracers.append(created)
	var mi := _tracers[_tracer_index % _tracers.size()]
	_tracer_index += 1
	return mi


func _on_shell_hit(_body: Node, shell: Node3D, kind: String) -> void:
	if not is_instance_valid(shell):
		return
	var p := shell.global_position
	var sound := "res://audio/mech/shell_bounce_1.wav"
	if kind == "shell":
		sound = "res://audio/mech/shell_bounce_2.wav"
	Audio.mech(sound, p, -15.0, 0.16)


func _on_mag_hit(_body: Node, mag: Node3D, _kind: String) -> void:
	if not is_instance_valid(mag):
		return
	Audio.mech("res://audio/mech/mag_drop_1.wav", mag.global_position, -10.0, 0.12)


func _build_shared_resources() -> void:
	_spark_mesh = QuadMesh.new()
	_spark_material = StandardMaterial3D.new()
	_spark_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_spark_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_spark_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_spark_material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_spark_material.albedo_color = Color(1.0, 0.82, 0.45)
	_spark_material.albedo_texture = _make_soft_dot(24, 2.0)

	_smoke_material = StandardMaterial3D.new()
	_smoke_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_smoke_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_smoke_material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_smoke_material.albedo_color = Color(0.6, 0.6, 0.6, 0.3)
	_smoke_material.albedo_texture = _make_soft_dot(32, 1.3)

	_tracer_mesh = CylinderMesh.new()
	_tracer_mesh.top_radius = 0.0035
	_tracer_mesh.bottom_radius = 0.0035
	_tracer_mesh.height = 1.0
	_tracer_mesh.radial_segments = 5
	_tracer_mesh.rings = 1
	_tracer_material = StandardMaterial3D.new()
	_tracer_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_tracer_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_tracer_material.albedo_color = Color(1.0, 0.78, 0.42, 0.55)
	_tracer_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA

	_flash_material = StandardMaterial3D.new()
	_flash_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_flash_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_flash_material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_flash_material.albedo_texture = _make_muzzle_texture()
	_flash_material.albedo_color = Color(1.0, 0.85, 0.55)


func _make_soft_dot(size: int, power: float) -> ImageTexture:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := (size - 1) * 0.5
	for y in size:
		for x in size:
			var d := Vector2(x - c, y - c).length() / c
			var a := clampf(1.0 - d, 0.0, 1.0)
			a = pow(a, power)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	return ImageTexture.create_from_image(img)


func _make_bullet_hole_texture() -> ImageTexture:
	var size := 48
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := (size - 1) * 0.5
	var rng := RandomNumberGenerator.new()
	rng.seed = 2024
	for y in size:
		for x in size:
			var d := Vector2(x - c, y - c).length() / c
			var hole := 1.0 - smoothstep(0.18, 0.34, d)
			var ring := (1.0 - smoothstep(0.30, 0.95, d)) * 0.55
			var grain := rng.randf_range(0.85, 1.0)
			var a := clampf(hole + ring * 0.7, 0.0, 1.0) * grain
			var shade := lerpf(0.12, 0.62, clampf((d - 0.2) / 0.7, 0.0, 1.0))
			if hole > 0.4:
				shade = 0.05
			img.set_pixel(x, y, Color(shade, shade * 0.95, shade * 0.9, a))
	return ImageTexture.create_from_image(img)


func _make_muzzle_texture() -> ImageTexture:
	var size := 64
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := (size - 1) * 0.5
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for y in size:
		for x in size:
			var p := Vector2(x - c, y - c)
			var d := p.length() / c
			var ang := p.angle()
			# star-shaped flash: strong centre, four to six irregular lobes
			var lobes := 0.55 + 0.45 * absf(cos(ang * 3.0 + 0.4))
			var a := clampf(1.0 - d / lobes, 0.0, 1.0)
			a = pow(a, 2.2) * rng.randf_range(0.85, 1.0)
			img.set_pixel(x, y, Color(1.0, 0.95, 0.8, a))
	return ImageTexture.create_from_image(img)
