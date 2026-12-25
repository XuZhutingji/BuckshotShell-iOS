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
##   Node list is cached per scene (v8 full-tree recursion every 0.1s
##   could spike frame time in the main scene).
## - Color compensation: device v8 looked washed out (live/blank
##   shells barely red/blue, health symbols white blocks). The game
##   env uses adjustment brightness=1.49, saturation=0.26-0.36 tuned
##   for Forward+; on Mobile it renders far paler. Per scene, pull
##   brightness down and saturation/contrast up once.
## - Frame-spike log: delta > 50ms appended to user://加载日志.txt
##   (throttled) so stutter reports come with evidence.
## - Fullscreen expand (v10): the transition viewblocker (982x556)
##   and post-processing quads (964x545) are fixed-size for 16:9;
##   on 19.5:9 expand they left a right strip of the next scene /
##   unprocessed image. Stretch them to full rect per scene.
## - Shell colors (v10): live red / blank blue materials washed out
##   under Mobile lighting; saturate + slight emission on just those
##   two shared materials, global saturation stays as v9.

var safe_left := 62.0
var safe_right := 62.0
var safe_bottom := 20.0
var _touches := {}
var _hidden_by_us := {}  # instance_id -> true
var _scan_cooldown := 0.0
var _cached_scene: Node = null
var _gi_cache: Array = []  # GeometryInstance3D, rebuilt per scene
var _spike_cooldown := 0.0
var _spike_count := 0
var _shell_scan_cooldown := 0.0
var _shell_mats_patched := {}  # material instance_id -> true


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
	_spike_cooldown -= delta
	if delta > 0.05 and _spike_cooldown <= 0.0:
		_spike_cooldown = 2.0
		_spike_count += 1
		var scene := get_tree().current_scene
		var line := "帧卡顿 #%d %.0fms 场景=%s" % [_spike_count,
				delta * 1000.0, scene.name if scene else "?"]
		print("S8_FRAME_SPIKE ", line)
		var f := FileAccess.open("user://加载日志.txt",
				FileAccess.READ_WRITE)
		if f:
			f.seek_end()
			f.store_line(line)
			f.close()
	_shell_scan_cooldown -= delta
	if _shell_scan_cooldown <= 0.0:
		_shell_scan_cooldown = 1.0
		_patch_shell_colors()
	_scan_cooldown -= delta
	if _scan_cooldown > 0.0:
		return
	_scan_cooldown = 0.25
	var scene := get_tree().current_scene
	if scene == null:
		return
	if scene != _cached_scene:
		_cached_scene = scene
		_gi_cache.clear()
		_hidden_by_us.clear()
		_collect(scene)
		_patch_environment(scene)
		_patch_fullscreen_rects(scene)
		print("S8_SCENE_CACHE scene=", scene.name, " gi=", _gi_cache.size())
	_sync_transparency()


func _collect(node: Node) -> void:
	if node is GeometryInstance3D:
		_gi_cache.append(node)
	for child in node.get_children():
		_collect(child)


func _patch_environment(node: Node) -> void:
	if node is WorldEnvironment:
		var env := (node as WorldEnvironment).environment
		if env and env.adjustment_enabled:
			var before := "bright=%.2f contrast=%.2f sat=%.2f" % [
					env.adjustment_brightness, env.adjustment_contrast,
					env.adjustment_saturation]
			env.adjustment_brightness = minf(env.adjustment_brightness, 1.12)
			env.adjustment_contrast = maxf(env.adjustment_contrast, 1.02)
			env.adjustment_saturation = clampf(
					env.adjustment_saturation * 2.2, 0.55, 0.85)
			print("S8_COLOR_PATCH ", before, " -> bright=%.2f contrast=%.2f sat=%.2f"
					% [env.adjustment_brightness, env.adjustment_contrast,
					env.adjustment_saturation])
	for child in node.get_children():
		_patch_environment(child)


func _sync_transparency() -> void:
	for gi in _gi_cache:
		if not is_instance_valid(gi):
			continue
		var id: int = gi.get_instance_id()
		if gi.transparency >= 0.99:
			if gi.visible:
				gi.visible = false
				_hidden_by_us[id] = true
				print("SHELL_TRANSPARENCY_HIDE ", gi.get_path())
		elif _hidden_by_us.has(id):
			gi.visible = true
			_hidden_by_us.erase(id)
			print("SHELL_TRANSPARENCY_SHOW ", gi.get_path())


func _patch_fullscreen_rects(node: Node) -> void:
	if node is ColorRect:
		var cr := node as ColorRect
		var is_mask := cr.name in ["viewblocker", "viewblcoker"]
		var is_post := cr.size.x > 900.0 and cr.size.y > 500.0 \
				and "post processing" in str(cr.get_path())
		if is_mask or is_post:
			cr.set_anchors_preset(Control.PRESET_FULL_RECT)
			var pad := 400.0 if is_mask else 0.0
			cr.offset_left = -pad
			cr.offset_top = -pad * 0.25
			cr.offset_right = pad
			cr.offset_bottom = pad * 0.25
			print("S9_FULLRECT ", cr.get_path(), " mask=", is_mask)
	for child in node.get_children():
		_patch_fullscreen_rects(child)


func _patch_shell_colors() -> void:
	# Shells spawn during the scene, so rescan periodically; the two
	# materials are shared resources, patch each once.
	var scene := get_tree().current_scene
	if scene == null:
		return
	var stack: Array = [scene]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		var scr: Script = n.get_script()
		if scr == null or not scr.resource_path.ends_with("ShellBranch.gd"):
			continue
		_boost_shell_material(n.get("mat_live"), Color(1.0, 0.04, 0.07))
		_boost_shell_material(n.get("mat_blank"), Color(0.04, 0.32, 1.0))


func _boost_shell_material(m: Variant, color: Color) -> void:
	if not (m is StandardMaterial3D):
		return
	var sm := m as StandardMaterial3D
	var id := sm.get_instance_id()
	if _shell_mats_patched.has(id):
		return
	_shell_mats_patched[id] = true
	sm.albedo_color = color
	sm.emission_enabled = true
	sm.emission = color
	sm.emission_energy_multiplier = 0.45
	print("S9_SHELL_COLOR albedo=", color)
