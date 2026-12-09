class_name Hud
extends CanvasLayer
## Combat HUD, built in code: dynamic crosshair, ammo block, health, stance indicator,
## reload state and damage feedback. Everything is anchored so it works at any aspect ratio.

var crosshair: Crosshair
var _ammo: Label
var _reserve: Label
var _weapon_name: Label
var _fire_mode: Label
var _health_bar: ProgressBar
var _health_label: Label
var _stance: Label
var _status: Label
var _damage_flash: ColorRect
var _hint: Label

var _damage_alpha := 0.0
var _controller: Node


func _ready() -> void:
	layer = 5
	_build()
	set_process(true)


func bind(controller: Node) -> void:
	_controller = controller


func _build() -> void:
	var root := Control.new()
	root.name = "Root"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_damage_flash = ColorRect.new()
	_damage_flash.color = Color(0.55, 0.02, 0.02, 0.0)
	_damage_flash.set_anchors_preset(Control.PRESET_FULL_RECT)
	_damage_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_damage_flash)

	crosshair = Crosshair.new()
	crosshair.name = "Crosshair"
	crosshair.set_anchors_preset(Control.PRESET_FULL_RECT)
	crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(crosshair)

	# --- ammo block (bottom right) ---------------------------------------------------
	var ammo_box := VBoxContainer.new()
	ammo_box.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	ammo_box.anchor_left = 1.0
	ammo_box.anchor_top = 1.0
	ammo_box.anchor_right = 1.0
	ammo_box.anchor_bottom = 1.0
	ammo_box.offset_left = -300.0
	ammo_box.offset_top = -140.0
	ammo_box.offset_right = -28.0
	ammo_box.offset_bottom = -24.0
	ammo_box.alignment = BoxContainer.ALIGNMENT_END
	ammo_box.add_theme_constant_override("separation", 0)
	ammo_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(ammo_box)

	_weapon_name = _label("AKM", 18, Color(0.86, 0.90, 0.92, 0.85))
	_weapon_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	ammo_box.add_child(_weapon_name)

	var ammo_row := HBoxContainer.new()
	ammo_row.alignment = BoxContainer.ALIGNMENT_END
	ammo_row.add_theme_constant_override("separation", 8)
	ammo_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ammo_box.add_child(ammo_row)

	_ammo = _label("30", 54, Color(1, 1, 1, 0.95))
	ammo_row.add_child(_ammo)
	_reserve = _label("/ 120", 24, Color(0.78, 0.82, 0.84, 0.85))
	_reserve.size_flags_vertical = Control.SIZE_SHRINK_END
	ammo_row.add_child(_reserve)

	_fire_mode = _label("AUTO", 14, Color(0.72, 0.80, 0.72, 0.8))
	_fire_mode.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	ammo_box.add_child(_fire_mode)

	# --- health (bottom left) ---------------------------------------------------------
	var hbox := VBoxContainer.new()
	hbox.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	hbox.anchor_top = 1.0
	hbox.anchor_bottom = 1.0
	hbox.offset_left = 28.0
	hbox.offset_top = -104.0
	hbox.offset_right = 300.0
	hbox.offset_bottom = -24.0
	hbox.add_theme_constant_override("separation", 4)
	hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(hbox)

	_health_label = _label("100", 26, Color(1, 1, 1, 0.9))
	hbox.add_child(_health_label)

	_health_bar = ProgressBar.new()
	_health_bar.max_value = 100.0
	_health_bar.value = 100.0
	_health_bar.show_percentage = false
	_health_bar.custom_minimum_size = Vector2(210, 8)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.06, 0.07, 0.08, 0.65)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.62, 0.86, 0.55, 0.9)
	_health_bar.add_theme_stylebox_override("background", bg)
	_health_bar.add_theme_stylebox_override("fill", fill)
	hbox.add_child(_health_bar)

	_stance = _label("DEBOUT", 13, Color(0.75, 0.80, 0.82, 0.7))
	hbox.add_child(_stance)

	# --- status (centre, under the reticle) -------------------------------------------
	_status = _label("", 20, Color(1.0, 0.72, 0.35, 0.95))
	_status.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_status.anchor_left = 0.5
	_status.anchor_right = 0.5
	_status.anchor_top = 0.5
	_status.anchor_bottom = 0.5
	_status.offset_left = -240.0
	_status.offset_right = 240.0
	_status.offset_top = 52.0
	_status.offset_bottom = 90.0
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(_status)

	_hint = _label("1 2 3 armes   •   clic droit viser   •   R recharger   •   Q épaule   •   V vue   •   Échap pause",
			13, Color(0.80, 0.86, 0.88, 0.55))
	_hint.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_hint.anchor_left = 0.5
	_hint.anchor_right = 0.5
	_hint.anchor_top = 1.0
	_hint.anchor_bottom = 1.0
	_hint.offset_left = -420.0
	_hint.offset_right = 420.0
	_hint.offset_top = -34.0
	_hint.offset_bottom = -10.0
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(_hint)


func _label(text: String, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.75))
	l.add_theme_constant_override("outline_size", 5)
	return l


func set_ammo(mag: int, reserve: int, mag_size: int) -> void:
	if _ammo == null:
		return
	_ammo.text = str(mag)
	_reserve.text = "/ %d" % reserve
	var low := mag <= maxi(1, int(mag_size * 0.25))
	_ammo.add_theme_color_override("font_color",
			Color(1.0, 0.55, 0.32, 0.98) if low else Color(1, 1, 1, 0.95))


func set_weapon(data: WeaponData) -> void:
	if data == null or _weapon_name == null:
		return
	_weapon_name.text = data.display_name.to_upper()
	match data.fire_mode:
		WeaponData.FireMode.AUTO:
			_fire_mode.text = "AUTO"
		WeaponData.FireMode.PUMP:
			_fire_mode.text = "POMPE"
		_:
			_fire_mode.text = "SEMI"


func set_health(health: float, max_health: float) -> void:
	if _health_bar == null:
		return
	var ratio := clampf(health / maxf(max_health, 1.0), 0.0, 1.0)
	_health_bar.value = ratio * 100.0
	var fill := _health_bar.get_theme_stylebox("fill") as StyleBoxFlat
	if fill != null:
		fill.bg_color = Color(0.62, 0.86, 0.55, 0.9).lerp(Color(0.9, 0.25, 0.2, 0.95), 1.0 - ratio)
	_health_label.text = str(int(maxf(health, 0.0)))


func set_stance(text: String) -> void:
	if _stance != null:
		_stance.text = text


func set_status(text: String) -> void:
	if _status != null:
		_status.text = text


func flash_damage(amount: float) -> void:
	_damage_alpha = clampf(_damage_alpha + amount, 0.0, 0.85)


func _process(delta: float) -> void:
	if _damage_alpha > 0.0:
		_damage_alpha = maxf(_damage_alpha - delta * 1.6, 0.0)
	if _damage_flash != null:
		_damage_flash.color.a = _damage_alpha * 0.55
	if _hint != null and _hint.modulate.a > 0.0:
		_hint.modulate.a = maxf(_hint.modulate.a - delta * 0.05, 0.0)
