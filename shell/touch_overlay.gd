extends CanvasLayer
## BuckshotShell touch/runtime-patch layer (autoload "TouchOverlay").
## The shell keeps THIS script instead of swapping in the pack's copy
## (main.gd skips TouchOverlay), so runtime fixes ship in the IPA and
## the user's already-copied game.pck never needs re-copying.
## - Mouse-from-touch emulation is on, taps arrive as mouse clicks.
## - Two-finger tap -> ui_cancel (back).
## - GeometryInstance3D.transparency sync: the blood-splatter plane in
##   front of the camera has transparency=1 (fully transparent) until
##   its "fade out" animation runs, but on device (Mobile renderer)
##   it rendered anyway as permanent pink splats (2026-12-25 v7).
##   Hide any GeometryInstance3D whose transparency is ~1 and restore
##   it when the animation brings transparency back down. Fully
##   transparent == invisible, so this cannot hide visible content.

var safe_left := 62.0
var safe_right := 62.0
var safe_bottom := 20.0
var _touches := {}
var _hidden_by_us := {}  # instance_id -> true
var _scan_cooldown := 0.0


func _ready() -> void:
	layer = 128
	var area := DisplayServer.get_display_safe_area()
	var win := DisplayServer.window_get_size()
	if win.x > 0 and area.size.x > 0:
		safe_left = float(area.position.x)
		safe_right = float(win.x - (area.position.x + area.size.x))
		safe_bottom = float(win.y - (area.position.y + area.size.y))
	print("SHELL_TOUCH_OVERLAY_READY safe=", safe_left, ",", safe_right,
			",", safe_bottom)


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.pressed:
			_touches[event.index] = event.position
			if _touches.size() == 2:
				var ev := InputEventAction.new()
				ev.action = "ui_cancel"
				ev.pressed = true
				Input.parse_input_event(ev)
		else:
			_touches.erase(event.index)


func _process(delta: float) -> void:
	_scan_cooldown -= delta
	if _scan_cooldown > 0.0:
		return
	_scan_cooldown = 0.1
	var scene := get_tree().current_scene
	if scene == null:
		return
	_sync_transparency(scene)


func _sync_transparency(node: Node) -> void:
	if node is GeometryInstance3D:
		var gi := node as GeometryInstance3D
		var id := gi.get_instance_id()
		if gi.transparency >= 0.99:
			if gi.visible:
				gi.visible = false
				_hidden_by_us[id] = true
				print("SHELL_TRANSPARENCY_HIDE ", gi.get_path())
		elif _hidden_by_us.has(id):
			gi.visible = true
			_hidden_by_us.erase(id)
			print("SHELL_TRANSPARENCY_SHOW ", gi.get_path())
	for child in node.get_children():
		_sync_transparency(child)
