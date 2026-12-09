extends Node
## World / shell: main menu, hosting and joining, and the pause flow.
##
## Cursor rules (the thing that makes a shooter feel finished):
##   - menus always show the real pointer, the mouse is never trapped behind a menu;
##   - entering play captures the pointer, so the crosshair is the only reticle;
##   - Escape opens the pause menu and frees the pointer, Escape again closes it;
##   - F2 releases/re-captures the pointer at any time for debugging on a second screen.

const Player = preload("res://player.tscn")
const PORT := 9999

@onready var main_menu: PanelContainer = $Menu/MainMenu
@onready var options_menu: PanelContainer = $Menu/Options
@onready var pause_menu: PanelContainer = $Menu/PauseMenu
@onready var address_entry: LineEdit = %AddressEntry
@onready var menu_music: AudioStreamPlayer = %MenuMusic
@onready var blur: ColorRect = $Menu/Blur

var enet_peer: ENetMultiplayerPeer = ENetMultiplayerPeer.new()
var paused := false
var options := false
var controller := false
var in_game := false


func _ready() -> void:
	# The shell must keep running while the tree is paused, otherwise no button works and the
	# Escape key can never reach the pause handler again.
	$Menu.process_mode = Node.PROCESS_MODE_ALWAYS
	# ...but the shell is the ONLY thing that keeps running. This node must be ALWAYS so
	# _unhandled_input still sees Escape while paused; every child that belongs to the match
	# (the map, and each soldier added by add_player) is explicitly PAUSABLE. Putting ALWAYS
	# on the world root as well left the whole match simulating behind the pause menu: the
	# soldier kept walking and kept shooting while the game claimed to be paused.
	process_mode = Node.PROCESS_MODE_ALWAYS
	$map.process_mode = Node.PROCESS_MODE_PAUSABLE
	# Both roles need these: a joining client has to spawn the host's soldier as well as its
	# own, otherwise it gets an empty world and nothing to control.
	if not multiplayer.peer_connected.is_connected(add_player):
		multiplayer.peer_connected.connect(add_player)
	if not multiplayer.peer_disconnected.is_connected(remove_player):
		multiplayer.peer_disconnected.connect(remove_player)
	if not multiplayer.connected_to_server.is_connected(_on_connected_to_server):
		multiplayer.connected_to_server.connect(_on_connected_to_server)
	if not multiplayer.connection_failed.is_connected(_on_connection_failed):
		multiplayer.connection_failed.connect(_on_connection_failed)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	blur.hide()
	pause_menu.hide()
	options_menu.hide()
	main_menu.show()
	get_tree().paused = false


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventJoypadMotion:
		controller = true
	elif event is InputEventMouseMotion:
		controller = false

	if event.is_action_pressed("pause"):
		if not in_game:
			return
		if options:
			_close_options()
		elif paused:
			_resume()
		else:
			_pause()
		get_viewport().set_input_as_handled()


func _pause() -> void:
	paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	blur.show()
	pause_menu.show()
	options_menu.hide()
	get_tree().paused = true
	$Menu/PauseMenu/MarginContainer/VBoxContainer/Resume.grab_focus()


func _resume() -> void:
	paused = false
	options = false
	blur.hide()
	pause_menu.hide()
	options_menu.hide()
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _on_resume_pressed() -> void:
	if not in_game:
		return
	_resume()


func _on_options_pressed() -> void:
	options = true
	pause_menu.hide()
	options_menu.show()
	blur.show()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	get_tree().paused = true
	%Fullscreen.grab_focus()


func _close_options() -> void:
	options = false
	options_menu.hide()
	if paused:
		pause_menu.show()
		blur.show()
	else:
		blur.hide()


func _on_back_pressed() -> void:
	if not in_game:
		options_menu.hide()
		blur.hide()
		options = false
		main_menu.show()
		return
	_close_options()
	if paused:
		blur.show()
	$Menu/PauseMenu/MarginContainer/VBoxContainer/Resume.grab_focus()


func _on_options_button_toggled(toggled_on: bool) -> void:
	if toggled_on:
		options_menu.show()
		blur.show()
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	else:
		options_menu.hide()
		blur.hide()


func _on_host_button_pressed() -> void:
	in_game = true
	main_menu.hide()
	$Menu/DollyCamera.hide()
	$Menu/Blur.hide()
	menu_music.stop()
	$FpsCounter.show()

	var err := enet_peer.create_server(PORT)
	if err != OK:
		push_error("Could not host on port %d: %s" % [PORT, error_string(err)])
		return
	multiplayer.multiplayer_peer = enet_peer
	if not multiplayer.peer_connected.is_connected(add_player):
		multiplayer.peer_connected.connect(add_player)
	if not multiplayer.peer_disconnected.is_connected(remove_player):
		multiplayer.peer_disconnected.connect(remove_player)
	options_menu.hide()
	add_player(multiplayer.get_unique_id())
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	upnp_setup()


func _on_join_button_pressed() -> void:
	var address := address_entry.text.strip_edges()
	if address.is_empty():
		address = "127.0.0.1"
	in_game = true
	main_menu.hide()
	$Menu/Blur.hide()
	menu_music.stop()
	options_menu.hide()
	var err := enet_peer.create_client(address, PORT)
	if err != OK:
		push_error("Could not join %s: %s" % [address, error_string(err)])
		return
	multiplayer.multiplayer_peer = enet_peer
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _on_connected_to_server() -> void:
	add_player(multiplayer.get_unique_id())
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	print("Connected to the host.")


func _on_connection_failed() -> void:
	push_error("Could not reach the host. Check the address and the port (9999).")
	in_game = false
	main_menu.show()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _on_music_toggle_toggled(toggled_on: bool) -> void:
	if toggled_on:
		menu_music.play()
	else:
		menu_music.stop()


func add_player(peer_id: int) -> void:
	if get_node_or_null(str(peer_id)) != null:
		return
	var player: Node = Player.instantiate()
	player.name = str(peer_id)
	add_child(player)
	# Soldiers freeze with the match when the pause menu is up (see _ready).
	player.process_mode = Node.PROCESS_MODE_PAUSABLE


func remove_player(peer_id: int) -> void:
	var player: Node = get_node_or_null(str(peer_id))
	if player != null:
		player.queue_free()


func upnp_setup() -> void:
	# UPNP is best-effort: a LAN or a machine without a router must still host.
	var upnp := UPNP.new()
	# discover() blocks the main thread, so keep the window short: a host must not freeze the
	# moment the player presses Host.
	upnp.discover(300, 2)
	# Ask for the device list first. Calling get_gateway() when discovery found nothing makes
	# miniupnp log "Couldn't find any UPNPDevices" as an engine ERROR, which used to scrawl
	# red text over every single session that hosted on a plain LAN.
	if upnp.get_device_count() == 0:
		print("Hosting locally (no UPNP gateway found). LAN players can join with this machine's IP.")
		return
	var gateway := upnp.get_gateway()
	if gateway == null or not gateway.is_valid_gateway():
		print("Hosting locally (no usable UPNP gateway).")
		return
	var mapping := upnp.add_port_mapping(PORT)
	if mapping != UPNP.UPNP_RESULT_SUCCESS:
		print("Hosting locally (UPNP port mapping refused, code %d)." % mapping)
		return
	var ip := upnp.query_external_address()
	if ip.is_empty():
		print("Hosting locally (UPNP mapped the port but reported no external address).")
	else:
		print("Join address: %s:%d" % [ip, PORT])
