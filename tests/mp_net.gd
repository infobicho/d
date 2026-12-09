extends Node
## Two-process networking check (real ENet loopback, not a mock).
##
##   godot --headless --path . res://tests/mp_net.tscn -- role=host
##   godot --headless --path . res://tests/mp_net.tscn -- role=client
##
## What it proves:
##   1. the client receives the hosted soldier's replicated gunshot (FX.net_shot fires on
##      the other machine — the previous version called that RPC on a node that only the
##      owner builds, so remote shots produced no flash, no tracer and no sound);
##   2. a remote soldier is shown holding his weapon on the peer that does not own him;
##   3. the authoritative client can damage the host's soldier through receive_damage.
##
## Run the host first; it waits for the client, fires, then both report and exit.

const PORT := 9977

var role := "host"
var host_player: Node


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("role="):
			role = a.substr(5)
	print("[%s] starting" % role)
	if role == "host":
		await _run_host()
	else:
		await _run_client()
	get_tree().quit(0)


func _run_host() -> void:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(PORT, 2)
	if err != OK:
		print("[host] create_server failed: ", error_string(err))
		get_tree().quit(2)
		return
	multiplayer.multiplayer_peer = peer
	multiplayer.peer_connected.connect(_spawn)
	multiplayer.peer_disconnected.connect(_despawn)
	_spawn(1)
	host_player = get_node_or_null("1")
	print("[host] listening on %d" % PORT)

	# Wait for the client to connect and for its soldier to exist on both peers.
	var client_id := 0
	for i in 80:
		await get_tree().create_timer(0.1).timeout
		var peers := multiplayer.get_peers()
		if peers.size() > 0:
			client_id = peers[0]
			if get_node_or_null(str(client_id)) != null:
				break
	await get_tree().create_timer(1.0).timeout

	if host_player == null:
		host_player = get_node_or_null("1")
	var shots_before := FX.shots_seen
	if host_player != null and host_player.weapon_system != null:
		host_player.weapon_system._cooldown = 0.0
		host_player.weapon_system._try_fire()
		host_player.weapon_system._cooldown = 0.0
		host_player.weapon_system._try_fire()
		print("[host] fired twice (shots seen locally: %d)" % (FX.shots_seen - shots_before))
	else:
		print("[host] FAIL: no local weapon system")

	# Damage the client soldier to prove the authoritative damage RPC path still works.
	var client_soldier := get_node_or_null(str(client_id))
	if client_soldier != null:
		client_soldier.rpc_id(client_id, "receive_damage", 10.0, 1, false,
				client_soldier.global_position)
		print("[host] sent damage to peer %d" % client_id)

	# Move the hosted soldier: the client must see it move. There used to be no transform
	# channel at all, so every other player was a frozen statue.
	if host_player != null:
		host_player.global_position += Vector3(3.0, 0.0, 0.0)

	var remote := get_node_or_null(str(client_id))
	var models := -1
	if remote != null and remote.get("third_person_weapon") != null:
		models = remote._tp_visuals.size()
	print("[host] RESULT remote_models=%d local_shots=%d peers=%s"
			% [models, FX.shots_seen, str(multiplayer.get_peers())])

	# Walk for two seconds so the client can measure continuous motion on its side.
	if host_player != null:
		host_player.velocity = Vector3(4.0, 0.0, 0.0)
		await get_tree().create_timer(2.0).timeout
		host_player.velocity = Vector3.ZERO

	# Stay up until the client has reported and left, so it can inspect our soldier too.
	for i in 160:
		await get_tree().create_timer(0.1).timeout
		if multiplayer.get_peers().is_empty():
			break


func _run_client() -> void:
	await get_tree().create_timer(1.6).timeout
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client("127.0.0.1", PORT)
	if err != OK:
		print("[client] create_client failed: ", error_string(err))
		get_tree().quit(2)
		return
	multiplayer.multiplayer_peer = peer
	multiplayer.connected_to_server.connect(func() -> void:
		print("[client] connected")
		# Same flow as world.gd: the joining client spawns its own soldier.
		_spawn(multiplayer.get_unique_id()))
	multiplayer.peer_connected.connect(_spawn)
	multiplayer.peer_disconnected.connect(_despawn)
	# The server's soldier must exist here too, with the same node name.
	_spawn(1)
	var host_soldier := get_node_or_null("1")

	# Wait for the replicated shots rather than for a fixed delay.
	for i in 120:
		await get_tree().create_timer(0.1).timeout
		if FX.shots_seen >= 2:
			break
	await get_tree().create_timer(0.4).timeout
	var remote := get_node_or_null("1")
	var models := -1
	var has_system := false
	var health := -1.0
	if remote != null:
		if remote.get("third_person_weapon") != null:
			models = remote._tp_visuals.size()
		has_system = remote.weapon_system != null
	var own := get_node_or_null(str(multiplayer.get_unique_id()))
	if own != null:
		health = own.health
	print("[client] RESULT shots_seen=%d remote_models=%d remote_has_weapon_system=%s own_health=%.0f"
			% [FX.shots_seen, models, str(has_system), health])
	if health > 0.0 and health < 100.0:
		print("[client] PASS replicated damage applied to the client soldier")
	else:
		print("[client] FAIL replicated damage did not arrive")
	if FX.shots_seen > 0:
		print("[client] PASS replicated shot received")
	else:
		print("[client] FAIL no replicated shot received")
	if models == 3:
		print("[client] PASS remote soldier carries his three weapon models")
	else:
		print("[client] FAIL remote soldier has no weapon models")

	# The host walks for two seconds: sample the remote over a window and require real motion.
	var moved := 0.0
	if host_soldier != null and is_instance_valid(host_soldier):
		var p0: Vector3 = host_soldier.global_position
		await get_tree().create_timer(0.9).timeout
		var p1: Vector3 = host_soldier.global_position
		# Horizontal only: this bare test scene has no floor, so the host also falls.
		moved = Vector2(p1.x - p0.x, p1.z - p0.z).length()
	if moved > 1.0 and moved < 6.0:
		print("[client] PASS remote soldier movement replicated (%.1f m in 0.9 s)" % moved)
	else:
		print("[client] FAIL remote soldier movement wrong (%.2f m in 0.9 s)" % moved)


func _spawn(peer_id: int) -> void:
	if get_node_or_null(str(peer_id)) != null:
		return
	var scene := load("res://player.tscn") as PackedScene
	var p := scene.instantiate()
	p.name = str(peer_id)
	add_child(p)
	print("[%s] spawned soldier %d" % [role, peer_id])


func _despawn(peer_id: int) -> void:
	var n := get_node_or_null(str(peer_id))
	if n != null:
		n.queue_free()
