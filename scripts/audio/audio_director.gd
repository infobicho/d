class_name AudioDirector
extends Node
## Central audio routing: every sound in the game goes through here.
##
## Responsibilities:
##   - pooled 3D one-shots (no node churn during full-auto fire),
##   - surface identification from whatever a bullet or a boot touched,
##   - variant selection + pitch randomisation so repeated sounds never machine-gun,
##   - graceful fallback to the legacy sound set when a new asset is missing.
##
## Buses: Weapons, Footsteps, Impacts, UI, Music (see default_bus_layout.tres).
## Master carries a compressor + limiter so a 600 rpm burst cannot clip the mix.

const POOL_SIZE := 40
const LEGACY_SHOT := "res://audio/645317__darkshroom__m9_noisegate-1780.ogg"
const LEGACY_STEP := [
	"res://audio/sfx/step_1.wav", "res://audio/sfx/step_2.wav", "res://audio/sfx/step_3.wav",
]
const LEGACY_IMPACT := ["res://audio/sfx/impact_1.wav", "res://audio/sfx/impact_2.wav"]
const LEGACY_RELOAD := "res://audio/sfx/reload.wav"

var _pool: Array[AudioStreamPlayer3D] = []
var _pool_owner: Node = null
var _streams: Dictionary = {}
var _missing: Dictionary = {}
var _ui_players: Array[AudioStreamPlayer] = []
## Diagnostic counter: how many replicated gunshots this peer has received.
var shots_seen := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


## Releases every playback before the tree goes away, so a gunshot that is still ringing
## when the player quits does not leave a leaked stream behind.
func _exit_tree() -> void:
	for p in _pool:
		if is_instance_valid(p):
			p.stop()
			p.stream = null
	for p in _ui_players:
		if is_instance_valid(p):
			p.stop()
			p.stream = null
	_pool.clear()
	_ui_players.clear()
	_streams.clear()


# =========================================================================================
#  Surface system
# =========================================================================================

const SURFACES := ["concrete", "metal", "wood", "grass", "dirt", "water"]


## Best-effort material of the thing that was hit. Uses explicit metadata when an artist
## set it, otherwise classifies by node name (the map names its parts explicitly).
static func surface_from(obj: Object) -> StringName:
	var node := obj as Node
	var guard := 0
	while node != null and guard < 4:
		if node.has_meta(&"surface"):
			var s := StringName(node.get_meta(&"surface"))
			if SURFACES.has(String(s)):
				return s
		var n := String(node.name).to_lower()
		if n.contains("cargo") or n.contains("barrel") or n.contains("container") \
				or n.contains("metal") or n.contains("steel") or n.contains("shelf"):
			return &"metal"
		if n.contains("crate") or n.contains("wood") or n.contains("plank") or n.contains("pallet"):
			return &"wood"
		if n.contains("grass") or n.contains("bush"):
			return &"grass"
		if n.contains("dirt") or n.contains("sand") or n.contains("mud"):
			return &"dirt"
		if n.contains("water") or n.contains("puddle"):
			return &"water"
		if n.contains("plane") or n.contains("ground") or n.contains("floor") \
				or n.contains("wall") or n.contains("ramp"):
			return &"concrete"
		node = node.get_parent()
	return &"concrete"


## Footstep walk/run sound for a surface, played at `pos`.
func footstep(surface: StringName, pos: Vector3, strength := 1.0, crouched := false) -> void:
	var variants: Array[String] = []
	var bank := "run" if strength > 1.35 else "walk"
	for i in range(1, 5):
		var p := "res://audio/footsteps/%s_%s_%d.wav" % [surface, bank, i]
		if ResourceLoader.exists(p):
			variants.append(p)
	if variants.is_empty():
		for i in range(1, 5):
			var p := "res://audio/footsteps/%s_step_%d.wav" % [surface, i]
			if ResourceLoader.exists(p):
				variants.append(p)
	if variants.is_empty():
		variants.assign(LEGACY_STEP)
	var vol := lerpf(-16.0, -6.0, clampf((strength - 1.0) / 3.5, 0.0, 1.0)) - (9.0 if crouched else 0.0)
	play_3d(variants, pos, &"Footsteps", vol, 0.94, 1.07, 2.5, 26.0)


func landing(surface: StringName, pos: Vector3, force: float) -> void:
	var p := "res://audio/footsteps/%s_land.wav" % surface
	var variants: Array[String] = []
	if ResourceLoader.exists(p):
		variants.append(p)
	if variants.is_empty():
		variants.assign(LEGACY_STEP)
	play_3d(variants, pos, &"Footsteps", lerpf(-12.0, -2.0, clampf(force, 0.0, 1.0)), 0.9, 1.02, 2.5, 30.0)


func jump(surface: StringName, pos: Vector3) -> void:
	var p := "res://audio/footsteps/%s_jump.wav" % surface
	var variants: Array[String] = []
	if ResourceLoader.exists(p):
		variants.append(p)
	if variants.is_empty():
		variants.assign(LEGACY_STEP)
	play_3d(variants, pos, &"Footsteps", -14.0, 0.95, 1.05, 2.5, 20.0)


# =========================================================================================
#  Weapons
# =========================================================================================

func shot(data: WeaponData, pos: Vector3, distant := false) -> void:
	var variants: Array[String] = []
	if distant and not data.sound_shot_far.is_empty() and ResourceLoader.exists(data.sound_shot_far):
		variants.append(data.sound_shot_far)
	else:
		for p in data.sound_shot:
			if ResourceLoader.exists(p):
				variants.append(p)
	if variants.is_empty():
		if ResourceLoader.exists(LEGACY_SHOT):
			variants.append(LEGACY_SHOT)
		else:
			return
	var vol := -5.0 if distant else -1.5
	play_3d(variants, pos, &"Weapons", vol, 0.95, 1.05, 9.0, 320.0)


func mech(path: String, pos: Vector3, vol := -9.0, pitch_jitter := 0.06) -> void:
	var variants: Array[String] = []
	if ResourceLoader.exists(path):
		variants.append(path)
	elif ResourceLoader.exists(LEGACY_RELOAD):
		variants.assign([LEGACY_RELOAD])
	if variants.is_empty():
		return
	play_3d(variants, pos, &"Weapons", vol, 1.0 - pitch_jitter, 1.0 + pitch_jitter, 3.0, 30.0)


func impact(surface: StringName, pos: Vector3) -> void:
	var variants: Array[String] = []
	for i in range(1, 4):
		var p := "res://audio/impact/bullet_%s_%d.wav" % [surface, i]
		if ResourceLoader.exists(p):
			variants.append(p)
	var flesh := "res://audio/impact/bullet_flesh_1.wav"
	if surface == &"flesh" and ResourceLoader.exists(flesh):
		variants.assign([flesh])
	if variants.is_empty():
		variants.assign(LEGACY_IMPACT)
	play_3d(variants, pos, &"Impacts", -7.0, 0.92, 1.08, 3.0, 40.0)


func whizz(pos: Vector3) -> void:
	var variants: Array[String] = []
	for i in range(1, 4):
		var p := "res://audio/impact/whizz_%d.wav" % i
		if ResourceLoader.exists(p):
			variants.append(p)
	if variants.is_empty():
		return
	play_3d(variants, pos, &"Impacts", -13.0, 0.95, 1.05, 2.0, 18.0)


func ui(path: String, vol := -8.0) -> void:
	if not ResourceLoader.exists(path):
		return
	var p := _get_ui_player()
	p.stream = _stream(path)
	p.volume_db = vol
	p.play()


func hitmarker(headshot := false) -> void:
	var p := "res://audio/ui/headshot.wav" if headshot else "res://audio/ui/hitmarker.wav"
	ui(p, -6.0 if headshot else -8.0)


# =========================================================================================
#  Pooling
# =========================================================================================

func play_3d(variants: Array, pos: Vector3, bus: StringName, volume_db: float,
		pitch_min: float, pitch_max: float, unit_size: float, max_distance: float) -> AudioStreamPlayer3D:
	if variants.is_empty():
		return null
	var path := String(variants[randi() % variants.size()])
	var stream := _stream(path)
	if stream == null:
		return null
	var p := _next_player()
	p.stream = stream
	p.global_position = pos
	p.bus = bus
	p.volume_db = volume_db
	p.pitch_scale = randf_range(pitch_min, pitch_max)
	p.unit_size = unit_size
	p.max_distance = max_distance
	p.play()
	return p


func _next_player() -> AudioStreamPlayer3D:
	_ensure_pool()
	var oldest: AudioStreamPlayer3D = _pool[0]
	for p in _pool:
		if not p.playing:
			return p
		if p.get_playback_position() > oldest.get_playback_position():
			oldest = p
	return oldest


func _ensure_pool() -> void:
	var host := get_tree().current_scene
	if host == null:
		host = get_tree().root
	if _pool_owner == host and _pool.size() == POOL_SIZE:
		return
	for p in _pool:
		if is_instance_valid(p):
			p.queue_free()
	_pool.clear()
	_pool_owner = host
	for i in POOL_SIZE:
		var p := AudioStreamPlayer3D.new()
		p.name = "Sfx3D_%d" % i
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		host.add_child(p)
		_pool.append(p)


func _get_ui_player() -> AudioStreamPlayer:
	if _ui_players.size() < 4:
		for i in 4:
			var p := AudioStreamPlayer.new()
			p.name = "SfxUi_%d" % i
			p.bus = &"UI"
			add_child(p)
			_ui_players.append(p)
	for p in _ui_players:
		if not p.playing:
			return p
	return _ui_players[0]


func _stream(path: String) -> AudioStream:
	if _streams.has(path):
		return _streams[path]
	if not ResourceLoader.exists(path):
		if not _missing.has(path):
			_missing[path] = true
		return null
	var s: AudioStream = load(path)
	_streams[path] = s
	return s


func missing_count() -> int:
	return _missing.size()
