extends Label
## Small diagnostics switch used by the options panel: a frame rate readout and the connection's
## round trip time to the peers.

var fps_bool := false
var ping_bool := false


func _process(_delta: float) -> void:
	var lines: Array[String] = []
	if fps_bool:
		lines.append("FPS %d" % Engine.get_frames_per_second())
	if ping_bool:
		lines.append(_connection_text())
	text = "\n".join(lines)


## The option is labelled "View Ping", so report the real round trip time. It used to print the
## number of connected peers under that label, which told the host exactly nothing about its
## connection quality.
func _connection_text() -> String:
	var peer := multiplayer.multiplayer_peer
	if peer == null or peer is OfflineMultiplayerPeer:
		return "PING --   solo"
	var peers := multiplayer.get_peers()
	var summary := "PING --  %d peer(s)  ID %d" % [peers.size(), multiplayer.get_unique_id()]
	if peer is ENetMultiplayerPeer:
		var enet := peer as ENetMultiplayerPeer
		var worst := -1.0
		for id in peers:
			var p := enet.get_peer(id)
			if p != null:
				worst = maxf(worst, p.get_statistic(ENetPacketPeer.PEER_LAST_ROUND_TRIP_TIME))
		if worst >= 0.0:
			return "PING %d ms  %d peer(s)  ID %d" % [int(worst), peers.size(),
					multiplayer.get_unique_id()]
	return summary


func _on_fps_counter_toggled(toggled_on: bool) -> void:
	fps_bool = toggled_on
	visible = fps_bool or ping_bool


func _on_ping_toggled(toggled_on: bool) -> void:
	ping_bool = toggled_on
	visible = fps_bool or ping_bool
