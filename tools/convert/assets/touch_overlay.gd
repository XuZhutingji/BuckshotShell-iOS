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
var _mask: ColorRect = null  # own fullscreen transition mask (v11)
var _viewblocker: ColorRect = null
var _envs: Array = []
var _last_scene_name := ""
var _special_gi: Array = []  # blood plane + shooting text


func _ready() -> void:
	layer = 128
	# v11: own fullscreen mask mirroring the game's viewblocker.
	# Stretching the game's fixed 982x556 rect (v10) still left a
	# right strip on device; a mask in this CanvasLayer always
	# covers the whole viewport whatever the game rect does.
	_mask = ColorRect.new()
	_mask.set_anchors_preset(Control.PRESET_FULL_RECT)
	_mask.color = Color(0, 0, 0, 0)
	_mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_mask)
	print("S11_MASK_READY")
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
	if _mask and is_instance_valid(_viewblocker):
		_mask.color = _viewblocker.color if _viewblocker.visible \
				else Color(0, 0, 0, 0)
	elif _mask:
		_mask.color = Color(0, 0, 0, 0)
	for env in _envs:
		if is_instance_valid(env) and env.adjustment_enabled:
			# Revival/adrenaline animations drive brightness to
			# 5.44/3.49 and settle at 1.49 (device: overexposed
			# after death). Clamp continuously, not once.
			env.adjustment_brightness = minf(env.adjustment_brightness, 1.0)
	_sync_transparency()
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
		_envs.clear()
		_special_gi.clear()
		_viewblocker = null
		_collect(scene)
		_patch_environment(scene)
		_patch_fullscreen_rects(scene)
		_center_dialogue_ui(scene)
		print("S8_SCENE_CACHE scene=", scene.name, " gi=", _gi_cache.size())
		if scene.name != _last_scene_name:
			_last_scene_name = scene.name
			_append_log("场景切换 -> " + scene.name)
			print("S11_SCENE ", scene.name)


func _collect(node: Node) -> void:
	if node is GeometryInstance3D:
		_gi_cache.append(node)
	for child in node.get_children():
		_collect(child)


func _patch_environment(node: Node) -> void:
	if node is WorldEnvironment:
		var env := (node as WorldEnvironment).environment
		if env:
			_envs.append(env)
		if env and env.adjustment_enabled:
			var before := "bright=%.2f contrast=%.2f sat=%.2f" % [
					env.adjustment_brightness, env.adjustment_contrast,
					env.adjustment_saturation]
			# v11 toward original: dark, low saturation (user
			# reference). v9/v10 sat x2.2 + bright 1.12 looked
			# yellow/overexposed on device.
			env.adjustment_brightness = minf(env.adjustment_brightness, 0.98)
			env.adjustment_contrast = clampf(env.adjustment_contrast, 0.95, 1.08)
			env.adjustment_saturation = clampf(
					env.adjustment_saturation * 1.7, 0.42, 0.62)
			print("S11_COLOR_PATCH ", before, " -> bright=%.2f contrast=%.2f sat=%.2f"
					% [env.adjustment_brightness, env.adjustment_contrast,
					env.adjustment_saturation])
	for child in node.get_children():
		_patch_environment(child)


func _sync_transparency() -> void:
	# Blood splatter + shooting-decision text must react within a
	# frame (fade-out/show animations are short); they may also
	# appear after the per-scene cache was built, so track them
	# by name and refresh the refs when missing.
	if _special_gi.is_empty() and _cached_scene:
		for nm in ["blood splatter plane", "text you", "text dealer"]:
			var found := _cached_scene.find_child(nm, true, false)
			if found is GeometryInstance3D:
				_special_gi.append(found)
	for gi in _special_gi + _gi_cache:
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
		if is_mask:
			_viewblocker = cr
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
		_boost_shell_material(n.get("mat_live"), Color(0.62, 0.10, 0.12))
		_boost_shell_material(n.get("mat_blank"), Color(0.20, 0.32, 0.52))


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
	sm.emission_energy_multiplier = 0.18
	print("S9_SHELL_COLOR albedo=", color)

func _center_dialogue_ui(scene: Node) -> void:
	# Expand widens content past the 960 design width; the game's
	# dialogue UI is left-anchored at 960, so menu/dialogue sat
	# left-of-center on device (v10). Shift its direct Control
	# children (except the viewblocker parent, covered by _mask)
	# right by half the extra width.
	var vp := get_viewport().get_visible_rect().size
	var dx := (vp.x - 960.0) * 0.5
	if dx <= 1.0:
		print("S11_UI_CENTER dx=0 vp=", vp)
		return
	var stack: Array = [scene]
	var shifted := 0
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n.name == "dialogue UI":
			for child in n.get_children():
				if child is Control and child.name != "viewblocker parent":
					(child as Control).position.x += dx
					shifted += 1
	print("S11_UI_CENTER dx=%.1f vp=%s shifted=%d" % [dx, str(vp), shifted])


func _append_log(line: String) -> void:
	var f := FileAccess.open("user://加载日志.txt", FileAccess.READ_WRITE)
	if f:
		f.seek_end()
		f.store_line(line)
		f.close()


func change_scene_deferred(path: String) -> void:
	# v11 death-crash guard: change_scene_to_file loads the new
	# scene before freeing the old; main->death->main (death
	# _ready redirects instantly) peaks at two main scenes and
	# jetsam-killed the app on device. Unload first, wait a
	# frame for resources to release, then load.
	_append_log("延迟切场景(先卸载) -> " + path)
	print("S11_CHANGE_SCENE ", path)
	get_tree().unload_current_scene()
	await get_tree().process_frame
	await get_tree().process_frame
	var err := get_tree().change_scene_to_file(path)
	_append_log("切场景结果 err=%d %s" % [err, path])
	print("S11_CHANGE_SCENE_DONE err=", err, " ", path)
