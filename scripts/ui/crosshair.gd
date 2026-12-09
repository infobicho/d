class_name Crosshair
extends Control
## Dynamic crosshair drawn procedurally: the gap between the four bars is the real weapon
## spread converted to pixels, so the reticle always tells the truth about accuracy.
## Also draws the hit marker, headshot marker and the reload arc.

var spread_deg := 1.0
var ads := 0.0
## Vertical field of view of the camera this reticle belongs to, in degrees. The gap has to
## follow it: with the old hardcoded 39 degrees the reticle kept claiming the hip-fire scale
## while the camera was zoomed in for ADS, so it under-reported where the shots actually went.
var fov := 78.0
var visible_reticle := true
var hit_time := 0.0
var hit_headshot := false
var reload_progress := -1.0
var tps_ads := false

const BAR_LEN := 9.0
const BAR_THICK := 2.0
const COLOR_IDLE := Color(0.92, 0.96, 0.95, 0.92)
const COLOR_ADS := Color(0.95, 0.98, 0.98, 0.75)
const COLOR_HIT := Color(1.0, 0.35, 0.25, 1.0)
const COLOR_HEAD := Color(1.0, 0.82, 0.25, 1.0)


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


func _process(delta: float) -> void:
	hit_time = maxf(hit_time - delta, 0.0)
	queue_redraw()


func show_hit(headshot: bool) -> void:
	hit_time = 0.28
	hit_headshot = headshot


func _draw() -> void:
	if not visible_reticle:
		return
	var center := size * 0.5
	# Pixels per unit of tan(angle): the frame half-height is tan(fov/2) at one unit of depth.
	var px_per_deg := (size.y * 0.5) / maxf(tan(deg_to_rad(clampf(fov, 10.0, 120.0) * 0.5)), 0.01)
	var gap := clampf(tan(deg_to_rad(spread_deg)) * px_per_deg, 3.0, 260.0)
	# Aiming down the iron sights: the sights themselves are the reticle.
	if ads > 0.85 and not tps_ads:
		return
	var col := COLOR_ADS if ads > 0.5 else COLOR_IDLE
	col.a *= lerpf(1.0, 0.55, ads)
	var inner := gap
	var outer := gap + BAR_LEN
	# Four bars with a gap that mirrors the cone of fire.
	draw_line(center + Vector2(0, -inner), center + Vector2(0, -outer), col, BAR_THICK)
	draw_line(center + Vector2(0, inner), center + Vector2(0, outer), col, BAR_THICK)
	draw_line(center + Vector2(-inner, 0), center + Vector2(-outer, 0), col, BAR_THICK)
	draw_line(center + Vector2(inner, 0), center + Vector2(outer, 0), col, BAR_THICK)
	# Centre dot only in third person ADS, where there are no iron sights on screen.
	if tps_ads and ads > 0.6:
		draw_circle(center, 1.6, Color(1, 1, 1, 0.9))
	if hit_time > 0.0:
		var a := clampf(hit_time / 0.28, 0.0, 1.0)
		var c := COLOR_HEAD if hit_headshot else COLOR_HIT
		c.a = a
		var r0 := 7.0
		var r1 := 13.0 + (1.0 - a) * 5.0
		for dir: Vector2 in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			draw_line(center + dir * r0, center + dir * r1, c, 2.4)
	if reload_progress >= 0.0:
		var r := 26.0
		draw_arc(center, r, -PI * 0.5, -PI * 0.5 + TAU * clampf(reload_progress, 0.0, 1.0),
			32, Color(0.95, 0.95, 0.95, 0.55), 2.0, true)
