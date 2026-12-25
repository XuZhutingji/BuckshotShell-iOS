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
##   it when the animation brings transparency back down. Blood plane
##   + shooting text sync every frame; the rest every 0.25s (v12:
##   763-node per-frame scan in main was needless frame cost).
## - Original look (v12): NO invented color compensation. v8-v11
##   env brightness/saturation scaling + shell emission made the
##   table tan/overbright vs the original dark green-grey. The
##   authored env (main bright=1.49 contrast=0.80 sat=0.26, menu
##   1.49/0.95/0.36, ACES) and shell materials stay untouched, and
##   the revival brightness animation runs its authored curve
##   (no hard clamp -> no unnatural exposure step). Post chain
##   stays authored: posterization on, vignette overlay off
##   (it is the game's GL-only substitute, PipelineManager
##   enables it only when using_gl; Mobile keeps it off like
##   the original Forward+ build).
## - Fullscreen quads (v12): post-processing ColorRects are authored
##   under a scaled BackBufferCopy (pos 482,270 scale 4.87,2.75);
##   vignette/posterization global rect ends at x=1163.9, leaving a
##   6-unit unprocessed strip at 1170 expand width, and v10's
##   anchor patch never touched them (local size 239x236 < 900
##   threshold). Every post/viewblocker ColorRect now goes
##   top_level + full-rect with pad, re-asserted every scan, and
##   coverage is asserted against the viewport in the log.
## - Own fullscreen mask mirrors the game's viewblocker (color x
##   modulate, process_priority after AnimationPlayers).
## - Crash evidence: scene changes, memory heartbeat and frame
##   spikes append to user://加载日志.txt with flush per line.

var safe_left := 62.0
var safe_right := 62.0
var safe_bottom := 20.0
var _touches := {}
var _hidden_by_us := {}  # instance_id -> true
var _scan_cooldown := 0.0
var _cached_scene: Node = null
var _gi_cache: Array = []  # GeometryInstance3D, rebuilt per scene
var _rect_cache: Array = []  # fullscreen ColorRects, per scene
var _spike_cooldown := 0.0
var _spike_count := 0
var _mask: ColorRect = null  # own fullscreen transition mask
var _viewblocker: ColorRect = null
var _last_scene_name := ""
var _special_gi: Array = []  # blood plane + shooting text
var _heartbeat_cooldown := 5.0
var _changing_scene := false
var _pending_scene := ""
var _t0_msec := 0


func _ready() -> void:
	layer = 128
	# Mirror the viewblocker AFTER AnimationPlayers updated it this
	# frame; default priority raced the fade and lagged a frame.
	process_priority = 100
	_t0_msec = Time.get_ticks_msec()
	_mask = ColorRect.new()
	_mask.set_anchors_preset(Control.PRESET_FULL_RECT)
	_mask.offset_left = -8.0
	_mask.offset_top = -8.0
	_mask.offset_right = 8.0
	_mask.offset_bottom = 8.0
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


func _mem_str() -> String:
	return "static=%.0fMB tex=%.0fMB obj=%d" % [
			Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0,
			Performance.get_monitor(
					Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0,
			int(Performance.get_monitor(Performance.OBJECT_COUNT))]


func _process(delta: float) -> void:
	_spike_cooldown -= delta
	if delta > 0.05 and _spike_cooldown <= 0.0:
		_spike_cooldown = 2.0
		_spike_count += 1
		var scene := get_tree().current_scene
		var line := "帧卡顿 #%d %.0fms 场景=%s %s" % [_spike_count,
				delta * 1000.0, scene.name if scene else "?", _mem_str()]
		print("S8_FRAME_SPIKE ", line)
		_append_log(line)
	_heartbeat_cooldown -= delta
	if _heartbeat_cooldown <= 0.0:
		_heartbeat_cooldown = 5.0
		var sc := get_tree().current_scene
		_append_log("心跳 场景=%s %s fps=%d" % [
				sc.name if sc else "?", _mem_str(),
				Engine.get_frames_per_second()])
	if _mask and not _changing_scene:
		if is_instance_valid(_viewblocker) and _viewblocker.visible:
			var c: Color = _viewblocker.color * _viewblocker.modulate \
					* _viewblocker.self_modulate
			_mask.color = c
		else:
			_mask.color = Color(0, 0, 0, 0)
	_sync_special()
	_scan_cooldown -= delta
	if _scan_cooldown > 0.0:
		return
	_scan_cooldown = 0.25
	var scene := get_tree().current_scene
	if scene == null:
		return
	if scene != _cached_scene or not is_instance_valid(_cached_scene):
		_cached_scene = scene
		_gi_cache.clear()
		_rect_cache.clear()
		_hidden_by_us.clear()
		_special_gi.clear()
		_viewblocker = null
		_collect(scene)
		_center_dialogue_ui(scene)
		_log_env(scene)
		print("S8_SCENE_CACHE scene=", scene.name, " gi=", _gi_cache.size(),
				" rects=", _rect_cache.size())
		if scene.name != _last_scene_name:
			_last_scene_name = scene.name
			_append_log("场景切换 -> %s %s" % [scene.name, _mem_str()])
			print("S11_SCENE ", scene.name)
	# Re-assert fullscreen coverage every scan: animations/scripts
	# must not be able to shrink a quad back under the viewport.
	_assert_fullscreen_rects()
	_sync_transparency(_gi_cache)


func _collect(node: Node) -> void:
	if node is GeometryInstance3D:
		_gi_cache.append(node)
	if node is ColorRect:
		var cr := node as ColorRect
		var path := str(cr.get_path())
		if cr.name in ["viewblocker", "viewblcoker"] \
				or "post processing" in path:
			_rect_cache.append(cr)
			if cr.name in ["viewblocker", "viewblcoker"]:
				_viewblocker = cr
	# v13: the menu splash "ratchet" TextureRect (968x544 opaque
	# black + ring) is NOT a ColorRect, so v12 never stretched it:
	# viewblocker fades out over ~2s while ratchet stays ~5s, and
	# the expand strip right of 968 showed shells + CR logo on
	# device. Same for the death-screen TextureRect (962 wide).
	if node is TextureRect and node.name in ["ratchet", "TextureRect"]:
		var parent := node.get_parent()
		if node.name == "ratchet" or (parent and parent.name == "death screen"):
			_rect_cache.append(node)
	for child in node.get_children():
		_collect(child)


func _assert_fullscreen_rects() -> void:
	var vp := get_viewport().get_visible_rect().size
	var fails := 0
	for cr in _rect_cache:
		if not is_instance_valid(cr):
			continue
		if cr is TextureRect:
			(cr as TextureRect).expand_mode = \
					TextureRect.EXPAND_IGNORE_SIZE
			(cr as TextureRect).stretch_mode = \
					TextureRect.STRETCH_KEEP_ASPECT_COVERED
		if not cr.top_level:
			cr.top_level = true
		# ratchet/death TextureRects inherit a ~0.5 parent scale;
		# full-rect anchors alone left them at 598x280 (S13 probe).
		cr.scale = Vector2.ONE
		cr.rotation = 0.0
		cr.set_anchors_preset(Control.PRESET_FULL_RECT)
		cr.offset_left = -8.0
		cr.offset_top = -8.0
		cr.offset_right = 8.0
		cr.offset_bottom = 8.0
		var r: Rect2 = cr.get_global_rect()
		if r.position.x > 0.5 or r.position.y > 0.5 \
				or r.end.x < vp.x - 0.5 or r.end.y < vp.y - 0.5:
			fails += 1
			print("S12_RECT_FAIL ", cr.get_path(), " rect=", r, " vp=", vp)
	if not _rect_cache.is_empty():
		print("S12_RECTS n=%d fails=%d vp=%s" % [
				_rect_cache.size(), fails, str(vp)])


func _log_env(node: Node) -> void:
	# Log authored env values only; never modify them (v12).
	if node is WorldEnvironment:
		var env := (node as WorldEnvironment).environment
		if env:
			print("S12_ENV_ORIGINAL bright=%.2f contrast=%.2f sat=%.2f tonemap=%d adj=%s"
					% [env.adjustment_brightness, env.adjustment_contrast,
					env.adjustment_saturation, env.tonemap_mode,
					env.adjustment_enabled])
	for child in node.get_children():
		_log_env(child)


func _sync_special() -> void:
	# Blood splatter + shooting-decision text must react within a
	# frame (fade-out/show animations are short); they may also
	# appear after the per-scene cache was built, so track them
	# by name and refresh the refs when missing.
	if _special_gi.is_empty() and is_instance_valid(_cached_scene):
		for nm in ["blood splatter plane", "text you", "text dealer"]:
			var found := _cached_scene.find_child(nm, true, false)
			if found is GeometryInstance3D:
				_special_gi.append(found)
	_sync_transparency(_special_gi)


func _sync_transparency(list: Array) -> void:
	for gi in list:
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


func _center_dialogue_ui(scene: Node) -> void:
	# Expand widens content past the 960 design width; the game's
	# dialogue UI is left-anchored at 960, so menu/dialogue sat
	# left-of-center on device (v10). Shift its direct Control
	# children (except the viewblocker parent, covered by _mask)
	# right by half the extra width. Meta guard: never shift twice.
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
				if child is Control and child.name != "viewblocker parent" \
						and not child.has_meta("s12_centered"):
					child.set_meta("s12_centered", true)
					(child as Control).position.x += dx
					shifted += 1
	print("S11_UI_CENTER dx=%.1f vp=%s shifted=%d" % [dx, str(vp), shifted])


func _append_log(line: String) -> void:
	var path := "user://加载日志.txt"
	var f: FileAccess
	if FileAccess.file_exists(path):
		f = FileAccess.open(path, FileAccess.READ_WRITE)
		if f:
			f.seek_end()
	else:
		f = FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_line("[%6.2fs] %s" % [
				float(Time.get_ticks_msec() - _t0_msec) / 1000.0, line])
		f.flush()
		f.close()


func change_scene_deferred(path: String) -> void:
	# Unload-first + threaded load for every scene change (v12).
	# v13 reentrancy fix (device true-death crash, log 134.91s):
	# death.tscn TempDeathScreen._ready IMMEDIATELY requests main.
	# The old code set _changing_scene=false right after
	# change_scene_to_packed (which only QUEUES the change), so
	# the death _ready call ran unload_current_scene() synchronously
	# INSIDE death's own _ready propagation and crashed before the
	# "旧场景已卸载" log line. Now: requests queue while a change
	# is in flight, unload always waits >=2 frames after the
	# request (never inside _ready), and _changing_scene only
	# clears after the new scene is current + settled.
	if _changing_scene:
		_pending_scene = path
		_append_log("切场景排队 -> " + path)
		print("S13_CHANGE_SCENE_QUEUED ", path)
		return
	_changing_scene = true
	var target := path
	while target != "":
		await _change_scene_once(target)
		target = _pending_scene
		_pending_scene = ""
	_changing_scene = false


func _change_scene_once(path: String) -> void:
	_append_log("延迟切场景(先卸载) -> %s %s" % [path, _mem_str()])
	print("S11_CHANGE_SCENE ", path)
	if _mask:
		_mask.color = Color(0, 0, 0, 1)
	# Never unload in the caller's stack (may be _ready).
	await get_tree().process_frame
	await get_tree().process_frame
	_gi_cache.clear()
	_rect_cache.clear()
	_special_gi.clear()
	_viewblocker = null
	_cached_scene = null
	get_tree().unload_current_scene()
	await get_tree().process_frame
	await get_tree().process_frame
	_append_log("旧场景已卸载 %s" % _mem_str())
	var err := ResourceLoader.load_threaded_request(path)
	var scene: PackedScene = null
	if err == OK:
		while true:
			var progress: Array = []
			var status := ResourceLoader.load_threaded_get_status(
					path, progress)
			if status == ResourceLoader.THREAD_LOAD_LOADED:
				scene = ResourceLoader.load_threaded_get(path) \
						as PackedScene
				break
			if status != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				_append_log("线程加载失败 status=%d %s" % [status, path])
				break
			await get_tree().process_frame
	if scene == null:
		_append_log("改同步加载 " + path)
		scene = load(path) as PackedScene
	var change_err := ERR_CANT_CREATE
	if scene:
		change_err = get_tree().change_scene_to_packed(scene)
	_append_log("切场景结果 err=%d %s %s" % [change_err, path, _mem_str()])
	print("S11_CHANGE_SCENE_DONE err=", change_err, " ", path)
	# change_scene_to_packed is deferred: wait until the new scene
	# is actually current and its _ready has run (it may queue the
	# next change, e.g. death -> main) before clearing the flag.
	for i in 10:
		await get_tree().process_frame
		if get_tree().current_scene != null:
			break
	await get_tree().process_frame
	await get_tree().process_frame
	var sc := get_tree().current_scene
	_append_log("新场景就绪 %s %s" % [sc.name if sc else "?", _mem_str()])
