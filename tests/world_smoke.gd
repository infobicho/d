extends Node
## Entry-point smoke test: loads world.tscn exactly as the game does, hosts a session,
## spawns the player the same way world.gd does (no MultiplayerSpawner: the shell adds each
## soldier itself) and checks the shell (menus, pause, cursor handling) and the soldier.

var passed := 0
var failed := 0
var failures: Array[String] = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	var scene := load("res://world.tscn") as PackedScene
	check(scene != null, "world.tscn loads")
	if scene == null:
		_report()
		return
	var world := scene.instantiate()
	add_child(world)
	await get_tree().process_frame
	await get_tree().process_frame

	check(world.get_node_or_null("Menu/MainMenu") != null, "main menu exists")
	check(world.get_node_or_null("Menu/Options") != null, "options panel exists")
	check(world.get_node_or_null("Menu/PauseMenu") != null, "pause menu exists")
	check(world.get_node_or_null("%AddressEntry") != null, "address entry exists")
	check(world.get_node_or_null("%MenuMusic") != null, "menu music exists")
	check(world.get_node_or_null("MultiplayerSpawner") != null, "multiplayer spawner exists")
	check(world.get_node_or_null("map") != null, "map is instanced")
	check(world.get_node_or_null("WorldEnvironment") != null, "environment exists")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "menus show the real cursor")

	# Host a session and let the spawner create our soldier.
	world._on_host_button_pressed()
	await get_tree().create_timer(0.6).timeout
	var player: Node = world.get_node_or_null("1")
	check(player != null, "host spawns the local player")
	if player != null:
		check(player is PlayerController, "spawned node is a PlayerController")
		check(player.get("cam_rig") != null, "player has a camera rig")
		check(player.get("weapon_system") != null, "player has a weapon system")
		check(player.get("hud") != null, "player has a HUD")
		check(player.weapon_system.data != null, "player starts with a weapon")
		check(player.cam_rig.third_person, "starts in third person")
		# A headless DisplayServer cannot capture a pointer; assert the game state instead.
		if DisplayServer.get_name() == "headless":
			check(player.mouse_captured, "gameplay wants the pointer captured")
		else:
			check(Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, "gameplay captures the mouse")

	# End-to-end input: aim, fire, swap shoulder, switch view.
	if player != null:
		var ws: WeaponSystem = player.weapon_system
		var before := ws.magazine()
		Input.action_press("aim")
		await get_tree().create_timer(0.3).timeout
		check(ws.ads_weight > 0.5, "holding aim reaches ADS", "%.2f" % ws.ads_weight)
		Input.action_press("shoot")
		await get_tree().create_timer(0.15).timeout
		Input.action_release("shoot")
		Input.action_release("aim")
		await get_tree().create_timer(0.2).timeout
		check(ws.magazine() < before, "trigger pulled through the input map fires",
				"%d -> %d" % [before, ws.magazine()])
		var side: float = player.cam_rig.shoulder_side
		player.cam_rig.swap_shoulder()
		check(player.cam_rig.shoulder_side == -side, "shoulder swap flips the camera side")
		player.cam_rig.toggle_mode()
		await get_tree().create_timer(0.2).timeout
		check(not player.cam_rig.third_person, "V switches to first person")
		check(player.weapon_system.view.visible, "first person shows the weapon view model")
		player.cam_rig.toggle_mode()
		await get_tree().create_timer(0.2).timeout
		check(player.cam_rig.third_person, "V switches back to third person")

	# Pause flow.
	world._pause()
	await get_tree().process_frame
	check(get_tree().paused, "pause pauses the tree")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "pause frees the cursor")
	check(world.pause_menu.visible, "pause menu is shown")
	world._resume()
	await get_tree().process_frame
	check(not get_tree().paused, "resume unpauses")
	if DisplayServer.get_name() == "headless":
		check(not world.paused, "resume restores play state")
	else:
		check(Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, "resume re-captures the mouse")

	_report()


func check(condition: bool, label: String, detail := "") -> void:
	if condition:
		passed += 1
	else:
		failed += 1
		failures.append(label)
		print("FAIL: ", label, " ", detail)


func _report() -> void:
	print("\n== World smoke: passed %d / failed %d ==" % [passed, failed])
	for f in failures:
		print("  - ", f)
	await get_tree().process_frame
	get_tree().quit(0 if failed == 0 else 1)
