extends Node
## Deterministic visual bench. The live game is timing sensitive (the editor runs it at a few
## frames per second, so a timed input is already released by the time the frame is captured),
## so this scene drives the real world.tscn itself, holds the requested state for good and
## lets the capture show exactly that state.
##
## The state comes from res://tests/visual_state.txt (one word, see _apply below), so a single
## scene can be pointed at any state without editing files:
##
##   echo fps_ads > tests/visual_state.txt
##   godot --path . res://tests/visual_bench.tscn
##
## States: tps_idle  fps_hip  fps_ads  fps_fire  shotgun_ads  pistol_ads  reload
##         crouch_walk  sprint  viewmodel_closeup

const STATE_FILE := "res://tests/visual_state.txt"
## Open ground with a long sight line, verified free of the map's shipping containers.
const BENCH_SPAWN := Vector3(-17.0, 0.15, 17.0)
const BENCH_YAW := 0.0
const SETTLE_SECONDS := 1.5

var state := "tps_idle"
var world: Node
var player: Node3D
var ws: WeaponSystem
var cam: CameraRig

var _t := 0.0
var _configured := false
var _burst := 0.0


func _ready() -> void:
	state = _read_state()
	print("[visual_bench] requested state = ", state)
	world = (load("res://world.tscn") as PackedScene).instantiate()
	add_child(world)
	world._on_host_button_pressed()


func _read_state() -> String:
	var f := FileAccess.open(STATE_FILE, FileAccess.READ)
	if f == null:
		return "tps_idle"
	var s := f.get_as_text().strip_edges()
	f.close()
	return s if not s.is_empty() else "tps_idle"


## Runs every frame: waits for the soldier to exist and land, configures the state once, then
## keeps it alive (holding the aim, bursting the trigger) for as long as the scene runs.
func _process(delta: float) -> void:
	_t += delta
	if not _configured:
		if player == null:
			player = world.get_node_or_null("1") as Node3D
		if player == null or _t < SETTLE_SECONDS:
			return
		ws = player.weapon_system
		cam = player.cam_rig
		if ws == null or cam == null:
			return
		player.global_position = BENCH_SPAWN
		player.velocity = Vector3.ZERO
		cam.yaw = BENCH_YAW
		cam.pitch = 0.0
		_apply(state)
		_configured = true
		print("[visual_bench] ready: state=%s weapon=%s slot=%d third_person=%s ads=%.2f"
				% [state, ws.data.id, ws.slot, cam.third_person, ws.ads_weight])
		return

	match state:
		"viewmodel_closeup":
			# The bench owns the FOV here; the rig keeps lerping it back to the weapon's.
			cam.fov = 24.0
			cam.fps_camera.fov = 24.0
			cam.base_fov = 24.0
		"fps_fire":
			# Fire in short bursts and pull the muzzle back down between them, so the
			# capture shows a flash on a level view instead of a view that has climbed away.
			_burst -= delta
			if _burst <= 0.0:
				_burst = 0.9
				cam.pitch = 0.0
				cam.yaw = BENCH_YAW
				Input.action_press("shoot")
				await get_tree().create_timer(0.22).timeout
				Input.action_release("shoot")
		"reload":
			_burst -= delta
			if _burst <= 0.0:
				_burst = 3.4
				ws.request_reload()


func _apply(state_name: String) -> void:
	match state_name:
		"tps_idle":
			_set_view(true)
			_equip(1)
		"tps_weapon":
			# Over the shoulder and tilted down, so the weapon the soldier actually holds in
			# his hands is visible instead of being hidden behind his own back.
			_set_view(true)
			_equip(1)
			cam.pitch = deg_to_rad(-24.0)
		"fps_hip":
			_set_view(false)
			_equip(1)
		"fps_ads":
			_set_view(false)
			_equip(1)
			Input.action_press("aim")
		"fps_fire":
			_set_view(false)
			_equip(1)
			Input.action_press("aim")
		"fps_ads_nohands":
			# Same as fps_ads with the model's glove mesh hidden: it tells apart "the receiver
			# is in the way" from "a placeholder hand is in the way".
			_set_view(false)
			_equip(1)
			Input.action_press("aim")
			if ws.view.hands != null:
				ws.view.hands.visible = false
		"shotgun_ads":
			_set_view(false)
			_equip(2)
			Input.action_press("aim")
		"pistol_ads":
			_set_view(false)
			_equip(0)
			Input.action_press("aim")
		"reload":
			_set_view(false)
			_equip(1)
		"crouch_walk":
			_set_view(true)
			_equip(1)
			Input.action_press("crouch")
			Input.action_press("up")
		"sprint":
			_set_view(true)
			_equip(1)
			Input.action_press("up")
			Input.action_press("sprint")
		"external_closeup":
			# The third person rig always looks at the soldier's back, so an outside camera is
			# the only way to check the pose: the weapon in his hands, the arm IK, the aim.
			_set_view(true)
			_equip(1)
			_build_external_camera()
		"viewmodel_closeup":
			# A narrow FOV magnifies the first person gun, which is how its framing is
			# judged precisely rather than squinting at a thumbnail.
			_set_view(false)
			_equip(1)
		_:
			push_warning("visual_bench: unknown state '%s'" % state_name)


func _set_view(third: bool) -> void:
	cam.third_person = third
	cam.apply_mode(third)
	player._apply_visual_slot(ws.slot)


func _equip(slot: int) -> void:
	ws._equip(slot, true)
	player._apply_visual_slot(slot)


## Adds an outside camera looking at the soldier from the front three-quarter, and hands the
## viewport over to it. The soldier faces -Z, so the camera sits on the -Z side.
func _build_external_camera() -> void:
	cam.fps_camera.current = false
	cam.tps_camera.current = false
	var eye := Camera3D.new()
	eye.name = "BenchCamera"
	eye.fov = 42.0
	add_child(eye)
	eye.global_position = player.global_position + Vector3(1.35, 1.55, -2.15)
	eye.look_at(player.global_position + Vector3(0.0, 1.25, 0.0), Vector3.UP)
	eye.current = true
