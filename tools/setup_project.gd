extends SceneTree
## One-off project configuration tool.
##
## Godot serialises InputEvent objects in project.godot; generating them from a script is
## the only reliable way to produce that exact format without the editor GUI. Run with:
##   godot --headless --path . -s res://tools/setup_project.gd

func _init() -> void:
	_setup_input()
	_setup_settings()
	_setup_buses()
	ProjectSettings.save()
	print("project.godot configured")
	quit()


func _key(code: int) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = code
	return e


func _mouse(button: int) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	return e


func _pad(button: int) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.button_index = button
	return e


func _stick(axis: int, value: float) -> InputEventJoypadMotion:
	var e := InputEventJoypadMotion.new()
	e.axis = axis
	e.axis_value = value
	return e


func _define(action: String, events: Array, deadzone := 0.2) -> void:
	ProjectSettings.set_setting("input/" + action, {"deadzone": deadzone, "events": events})


func _setup_input() -> void:
	# Older action names from previous revisions of the project: remove so the map is clean.
	for old in ["magnum_move_forward", "magnum_move_back", "magnum_move_left", "magnum_move_right",
			"magnum_look_left", "magnum_look_right", "magnum_look_up", "magnum_look_down",
			"magnum_jump", "magnum_sprint", "magnum_sprint_toggle", "magnum_walk", "magnum_crouch",
			"magnum_crawl", "magnum_attack", "magnum_attack_heavy", "magnum_aim", "magnum_interact",
			"magnum_ragdoll", "magnum_zoom_in", "magnum_zoom_out", "magnum_camera_toggle"]:
		if ProjectSettings.has_setting("input/" + old):
			ProjectSettings.set_setting("input/" + old, null)

	# Movement: WASD + left stick.
	_define("up", [_key(KEY_W), _stick(JOY_AXIS_LEFT_Y, -1.0)])
	_define("down", [_key(KEY_S), _stick(JOY_AXIS_LEFT_Y, 1.0)])
	_define("left", [_key(KEY_A), _stick(JOY_AXIS_LEFT_X, -1.0)])
	_define("right", [_key(KEY_D), _stick(JOY_AXIS_LEFT_X, 1.0)])

	# Look: right stick (mouse motion is read directly, it is not an action).
	_define("look_up", [_stick(JOY_AXIS_RIGHT_Y, -1.0)], 0.25)
	_define("look_down", [_stick(JOY_AXIS_RIGHT_Y, 1.0)], 0.25)
	_define("look_left", [_stick(JOY_AXIS_RIGHT_X, -1.0)], 0.25)
	_define("look_right", [_stick(JOY_AXIS_RIGHT_X, 1.0)], 0.25)

	_define("jump", [_key(KEY_SPACE), _pad(JOY_BUTTON_A)])
	_define("crouch", [_key(KEY_CTRL), _pad(JOY_BUTTON_B)])
	_define("sprint", [_key(KEY_SHIFT), _pad(JOY_BUTTON_LEFT_STICK)])
	_define("shoot", [_mouse(MOUSE_BUTTON_LEFT), _pad(JOY_BUTTON_RIGHT_SHOULDER)])
	_define("aim", [_mouse(MOUSE_BUTTON_RIGHT), _pad(JOY_BUTTON_LEFT_SHOULDER)])
	_define("reload", [_key(KEY_R), _pad(JOY_BUTTON_X)])

	_define("weapon_1", [_key(KEY_1)])
	_define("weapon_2", [_key(KEY_2)])
	_define("weapon_3", [_key(KEY_3)])
	_define("weapon_next", [_mouse(MOUSE_BUTTON_WHEEL_DOWN), _pad(JOY_BUTTON_DPAD_RIGHT)])
	_define("weapon_prev", [_mouse(MOUSE_BUTTON_WHEEL_UP), _pad(JOY_BUTTON_DPAD_LEFT)])

	_define("shoulder_swap", [_key(KEY_Q), _pad(JOY_BUTTON_Y)])
	_define("view_toggle", [_key(KEY_V)])
	_define("capture", [_key(KEY_F2)])
	_define("respawn", [_key(KEY_F)])
	_define("pause", [_key(KEY_ESCAPE), _pad(JOY_BUTTON_START)])
	_define("ui_accept", [_key(KEY_ENTER), _key(KEY_SPACE), _pad(JOY_BUTTON_A)], 0.5)


func _setup_settings() -> void:
	ProjectSettings.set_setting("application/config/name", "OPERATOR — Tactical FPS")
	ProjectSettings.set_setting("application/config/description",
		"Tactical first/third person shooter: three weapons, ADS, procedural animation, surface-aware audio.")
	ProjectSettings.set_setting("application/run/main_scene", "res://world.tscn")

	ProjectSettings.set_setting("display/window/size/viewport_width", 1600)
	ProjectSettings.set_setting("display/window/size/viewport_height", 900)
	ProjectSettings.set_setting("display/window/size/mode", 0)
	ProjectSettings.set_setting("display/window/stretch/mode", "canvas_items")
	ProjectSettings.set_setting("display/window/stretch/aspect", "expand")
	ProjectSettings.set_setting("display/window/vsync/vsync_mode", 1)

	ProjectSettings.set_setting("physics/common/physics_ticks_per_second", 120)
	ProjectSettings.set_setting("physics/3d/default_gravity", 9.8)
	ProjectSettings.set_setting("layer_names/3d_physics/layer_1", "world")
	ProjectSettings.set_setting("layer_names/3d_physics/layer_2", "player")
	ProjectSettings.set_setting("layer_names/3d_physics/layer_3", "debris")

	ProjectSettings.set_setting("rendering/renderer/rendering_method", "gl_compatibility")
	ProjectSettings.set_setting("rendering/anti_aliasing/quality/screen_space_aa", 0)
	ProjectSettings.set_setting("rendering/anti_aliasing/quality/msaa_3d", 2)
	ProjectSettings.set_setting("rendering/environment/defaults/default_clear_color",
		Color(0.055, 0.062, 0.075))
	ProjectSettings.set_setting("rendering/lights_and_shadows/directional_shadow/soft_shadow_filter_quality", 2)
	ProjectSettings.set_setting("rendering/textures/default_filters/anisotropic_filtering_level", 2)


func _setup_buses() -> void:
	# Build the bus tree through AudioServer (AudioBusLayout is read-only from script),
	# then persist the generated layout next to project.godot.
	while AudioServer.bus_count > 1:
		AudioServer.remove_bus(AudioServer.bus_count - 1)
	AudioServer.set_bus_name(0, "Master")
	for bus_name in ["Weapons", "Footsteps", "Impacts", "UI", "Music"]:
		AudioServer.add_bus(-1)
		var idx: int = AudioServer.bus_count - 1
		AudioServer.set_bus_name(idx, bus_name)
		AudioServer.set_bus_send(idx, "Master")

	# Master chain: gentle compression + limiter so bursts of gunfire never clip.
	var comp := AudioEffectCompressor.new()
	comp.threshold = -14.0
	comp.ratio = 3.2
	comp.attack_us = 4000.0
	comp.release_ms = 180.0
	comp.gain = 2.0
	AudioServer.add_bus_effect(0, comp)
	var limiter := AudioEffectLimiter.new()
	limiter.ceiling_db = -0.8
	limiter.threshold_db = -3.0
	AudioServer.add_bus_effect(0, limiter)

	# Weapons get their own gentle compressor so full-auto fire stays punchy, not muddy.
	var wcomp := AudioEffectCompressor.new()
	wcomp.threshold = -18.0
	wcomp.ratio = 2.4
	wcomp.attack_us = 2000.0
	wcomp.release_ms = 140.0
	AudioServer.add_bus_effect(1, wcomp)

	var layout := AudioServer.generate_bus_layout()
	ResourceSaver.save(layout, "res://default_bus_layout.tres")
	AudioServer.set_bus_layout(layout)
