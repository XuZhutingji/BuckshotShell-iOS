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
## - Color (v17): NO env/color calibration at all. Authored
##   env values stay exactly as the original game ships them
##   (main 1.49/0.80/0.26, menu authored); animations untouched.
##   v15 mapping crushed post-shot frames to near-black on
##   device and was fully removed per user: port = original.
## - Shooting text (v15): text you/dealer are Label3D authored
##   visible=false; "show text" only animates transparency
##   1->0, and only the using_gl branch sets visible=true, so
##   on Mobile they never appeared. Special sync now drives
##   visible directly from transparency every frame.
## - Touch hover (v15): first tap on item/shotgun only selects
##   (hover lift + item description, centered), second tap on
##   the same target interacts -- desktop hover equivalent.
##   Two-finger hold = original hold-Esc-to-exit.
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
## - Grain/heat (v18): original renders 960x540 viewport-stretch;
##   shell rendered ~1890px wide uncapped 120Hz, so the authored
##   7-level posterization quantized per physical pixel = fine
##   speckle + heat. Now adaptive 3D scale targeting ~1250px
##   render width (0.38-0.62, frame-time driven), MSAA 2x,
##   90fps cap (60 is the floor, not the ceiling; 120 uncapped
##   was the heat), hidden post BackBufferCopies disabled
##   (3-4 wasted fullscreen copies/frame), omni shadows dual-
##   paraboloid + 2048 atlas. Env authored values untouched.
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
var _worst_delta := 0.0  # worst frame in heartbeat window (v14)
var _normal_fixed := {}  # texture path -> repaired ImageTexture
var _normal_z_lut: Array = []
var _subtitle_nodes: Array = []  # main dialogue children (v14)
var _subtitle_dx := 0.0
var _env: Environment = null  # authored baseline, v17 slight dim
var _env_profile := ""  # "main" | "menu"
var _collect_scene_name := ""
var _env_last := Vector3(-999, -999, -999)  # last seen b/c/s
var _env_menu_logged := false
var _touch_msec := -10000  # last ScreenTouch press (v15)
var _select_branch_id := 0
var _select_msec := 0
var _exit_held := false
var _menu_manager: Node = null  # v16 menu guard
var _mouse_blocker: Control = null
var _menu_guard_logged := false
var _scale_3d := 0.46  # adaptive 3D render scale (v18)
var _scale_max := 0.62
var _adapt_cooldown := 1.0
var _frame_ema := 1.0 / 60.0
var _post_bbc: Array = []  # BackBufferCopy nodes, per scene
var _rects_logged := "" 


func _ready() -> void:
	layer = 128
	# Mirror the viewblocker AFTER AnimationPlayers updated it this
	# frame; default priority raced the fade and lagged a frame.
	process_priority = 100
	_t0_msec = Time.get_ticks_msec()
	# v18 perf/grain: 60fps is the floor, not a ceiling (user),
	# but uncapped 120Hz at ~1890px render width made the phone
	# hot and the authored 7-level posterization speckled per
	# physical pixel. Original renders 960x540 viewport-stretch.
	# Cap 90 (still well above the 60 floor, 25% less work than
	# 120) + adaptive 3D scale targeting ~1250px render width.
	Engine.max_fps = 90
	var win_w := float(maxi(DisplayServer.window_get_size().x, 1170))
	_scale_3d = clampf(1250.0 / win_w, 0.38, 0.55)
	var vp_rid := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_scaling_3d_mode(vp_rid,
			RenderingServer.VIEWPORT_SCALING_3D_MODE_BILINEAR)
	RenderingServer.viewport_set_scaling_3d_scale(vp_rid, _scale_3d)
	RenderingServer.viewport_set_msaa_3d(vp_rid,
			RenderingServer.VIEWPORT_MSAA_2X)
	RenderingServer.viewport_set_positional_shadow_atlas_size(vp_rid, 2048, false)
	print("S18_PERF max_fps=90 scaling_3d=%.2f msaa=2 shadow_atlas=2048"
			% _scale_3d)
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


func adapt_scale(cur: float, fps: float) -> float:
	# Pure step function (S18 probe): drop fast below the 60
	# floor, climb slowly with headroom, hold in between.
	if fps < 58.0:
		return maxf(0.38, cur - 0.05)
	if fps > 85.0:
		return minf(_scale_max, cur + 0.03)
	return cur


func _apply_scale(v: float) -> void:
	if absf(v - _scale_3d) < 0.001:
		return
	_scale_3d = v
	RenderingServer.viewport_set_scaling_3d_scale(
			get_viewport().get_viewport_rid(), _scale_3d)
	print("S18_SCALE %.2f" % _scale_3d)


func _notification(what: int) -> void:
	# v14 save guarantee: the game only SaveGame()s on death and
	# SaveSettings()s leaving options screens, so killing the app
	# mid-round lost progress since the last death. Flush both on
	# background/focus-out (iOS may kill us right after).
	if what == NOTIFICATION_APPLICATION_PAUSED \
			or what == NOTIFICATION_APPLICATION_FOCUS_OUT \
			or what == NOTIFICATION_WM_CLOSE_REQUEST:
		_autosave("pause")


func _autosave(reason: String) -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return
	var saved: Array = []
	# SaveFileManager only in main (roundManager valid there);
	# in menu its roundManager is not the live one.
	if scene.name == "main":
		for n in scene.find_children("*", "Node", true, false):
			if n.get_script() and str(n.get_script().resource_path) \
					== "res://scripts/SaveFileManager.gd" \
					and n.get("roundManager") != null:
				n.call("SaveGame")
				saved.append("main")
				break
	for n in scene.find_children("*", "Node", true, false):
		if n.get_script() and str(n.get_script().resource_path) \
				== "res://scripts/OptionsManager.gd" \
				and n.has_method("SaveSettings"):
			n.call("SaveSettings")
			saved.append("options")
			break
	var sizes := ""
	for p in ["user://buckshotroulette_main_12.shell",
			"user://buckshotroulette_options_12.shell",
			"user://buckshotroulette_playerstats.shell",
			"user://buckshotroulette_pills.shell"]:
		sizes += " %s=%d" % [p.get_file(),
				FileAccess.get_file_as_bytes(p).size()
				if FileAccess.file_exists(p) else -1]
	_append_log("自动存档(%s) saved=%s%s" % [reason, str(saved), sizes])
	print("S14_AUTOSAVE ", reason, " ", saved, sizes)


func _scene_name() -> String:
	var sc := get_tree().current_scene
	return sc.name if sc else ""


func _input(event: InputEvent) -> void:
	# v16: menu scene must never be intercepted. v15 device report:
	# main menu buttons all dead. Suspects were the new touch-hover
	# motion injection, two-finger exit action, and the intro
	# mouse blocker. In menu: no hover injection, no two-finger
	# actions; a tap during the splash just skips the intro
	# (original: hold Esc), after intro taps go straight to buttons.
	if _scene_name() == "menu":
		if event is InputEventScreenTouch and event.pressed \
				and is_instance_valid(_menu_manager) \
				and bool(_menu_manager.get("viewing_intro")):
			_menu_manager.call("SkipIntro")
			print("S16_MENU_SKIP_INTRO")
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			_touches[event.index] = event.position
			_touch_msec = Time.get_ticks_msec()
			_hover_at(event.position)
			if _touches.size() == 2:
				var ev := InputEventAction.new()
				ev.action = "ui_cancel"
				ev.pressed = true
				Input.parse_input_event(ev)
				# Original pause equivalent: hold Esc 2s -> exit to
				# menu (UserExit). Two-finger hold drives it; the
				# HOLD TO EXIT label shows while held.
				if not _exit_held:
					_exit_held = true
					var ex := InputEventAction.new()
					ex.action = "exit game"
					ex.pressed = true
					Input.parse_input_event(ex)
		else:
			_touches.erase(event.index)
			if _touches.size() < 2 and _exit_held:
				_exit_held = false
				var ex2 := InputEventAction.new()
				ex2.action = "exit game"
				ex2.pressed = false
				Input.parse_input_event(ex2)
	elif event is InputEventScreenDrag:
		_touches[event.index] = event.position
		_hover_at(event.position)


func _hover_at(pos: Vector2) -> void:
	# Feed hover position so MouseRaycast/PickupIndicator show the
	# lift + item description under the finger (desktop hover).
	var mm := InputEventMouseMotion.new()
	mm.position = pos
	mm.global_position = pos
	Input.parse_input_event(mm)


func should_defer_touch_tap(branch: Variant) -> bool:
	# Called from patched InteractionManager._input. First touch
	# tap on an item/shotgun selects it (description shows);
	# tapping the same target again interacts. Desktop mouse
	# (no recent ScreenTouch) is never deferred.
	if _scene_name() == "menu":
		return false
	if branch == null or not is_instance_valid(branch):
		return false
	if Time.get_ticks_msec() - _touch_msec > 600:
		return false
	var alias := str(branch.get("interactionAlias"))
	if alias not in ["item", "shotgun"]:
		return false
	var now := Time.get_ticks_msec()
	if branch.get_instance_id() == _select_branch_id \
			and now - _select_msec < 6000:
		_select_branch_id = 0
		print("S15_TOUCH_CONFIRM alias=", alias)
		return false
	_select_branch_id = branch.get_instance_id()
	_select_msec = now
	print("S15_TOUCH_SELECT alias=", alias)
	return true


func _mem_str() -> String:
	return "static=%.0fMB tex=%.0fMB obj=%d" % [
			Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0,
			Performance.get_monitor(
					Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0,
			int(Performance.get_monitor(Performance.OBJECT_COUNT))]


func _process(delta: float) -> void:
	if delta > 0.0 and delta < 0.25:
		_frame_ema = lerpf(_frame_ema, delta, 0.05)
	_adapt_cooldown -= delta
	if _adapt_cooldown <= 0.0 and not _changing_scene:
		_adapt_cooldown = 0.5
		var fps := 1.0 / maxf(_frame_ema, 0.0001)
		# Menu/static scenes: cap render scale, no need for more.
		var cap := 0.45 if _scene_name() in ["menu", ""] else _scale_max
		_apply_scale(minf(adapt_scale(_scale_3d, fps), cap))
	_sync_post_copies()
	if delta > _worst_delta:
		_worst_delta = delta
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
		_append_log("心跳 场景=%s %s fps=%d min_fps=%d scale=%.2f" % [
				sc.name if sc else "?", _mem_str(),
				Engine.get_frames_per_second(),
				int(1.0 / maxf(_worst_delta, 0.0001)), _scale_3d])
		_worst_delta = 0.0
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
		_post_bbc.clear()
		_viewblocker = null
		_menu_manager = null
		_mouse_blocker = null
		_menu_guard_logged = false
		_collect_scene_name = scene.name
		_collect(scene)
		_center_dialogue_ui(scene)
		_enhance_materials(scene)
		_tune_lights(scene)
		_repair_normal_textures(scene)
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
	# Search special nodes at scan cadence (0.25s), not per frame:
	# menu has none, and per-frame find_child walked the whole
	# tree 120x/s (v18 heat). They may appear after cache build.
	if _special_gi.is_empty() and is_instance_valid(_cached_scene):
		for nm in ["blood splatter plane", "text you", "text dealer"]:
			var found := _cached_scene.find_child(nm, true, false)
			if found is GeometryInstance3D:
				_special_gi.append(found)
	_menu_guard()
	_assert_subtitle_center()
	_sync_transparency(_gi_cache)


func _collect(node: Node) -> void:
	if node is BackBufferCopy:
		_post_bbc.append(node)
	if node.name == "menu manager" and node.has_method("SkipIntro"):
		_menu_manager = node
	if node.name == "mouse blocker" and node is Control:
		_mouse_blocker = node as Control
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
		cr.mouse_filter = Control.MOUSE_FILTER_IGNORE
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
		var line := "S12_RECTS n=%d fails=%d vp=%s" % [
				_rect_cache.size(), fails, str(vp)]
		if line != _rects_logged:
			_rects_logged = line
			print(line)


func _menu_guard() -> void:
	# v16: after intro, the authored mouse blocker must be hidden
	# and menu buttons must accept input, whatever state the
	# intro/controller filter logic left them in on device.
	if _scene_name() != "menu" or not is_instance_valid(_menu_manager):
		return
	if bool(_menu_manager.get("viewing_intro")):
		return
	if is_instance_valid(_mouse_blocker) and _mouse_blocker.visible:
		_mouse_blocker.visible = false
		print("S16_MENU_GUARD blocker hidden")
	var buttons: Array = _menu_manager.get("buttons")
	for b in buttons:
		if is_instance_valid(b) and b.has_method("SetFilter"):
			b.call("SetFilter", "stop")
	if not _menu_guard_logged:
		_menu_guard_logged = true
		_append_log("菜单守卫：blocker=%s buttons=%d" % [
				str(_mouse_blocker.visible)
				if is_instance_valid(_mouse_blocker) else "?",
				buttons.size()])
		print("S16_MENU_GUARD buttons=", buttons.size())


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
	_sync_transparency(_special_gi, true)


func _sync_transparency(list: Array, direct := false) -> void:
	for gi in list:
		if not is_instance_valid(gi):
			continue
		if direct:
			# text you/dealer + blood: authored visible=false and
			# animations only drive transparency (v15 root cause).
			var want: bool = gi.transparency < 0.99
			if gi.visible != want:
				gi.visible = want
				print("S15_SPECIAL_VIS ", gi.name, " visible=", want,
						" transp=", gi.transparency)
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
	# v14 subtitle: "main dialogue" itself is position-driven by
	# the text shaker every frame (~0 + shake), so shifting it was
	# overwritten and subtitles stayed left (center_x=480 at 1170
	# viewport, S14 probe). Shift its Control CHILDREN (dialogue
	# text + backdrop) instead and re-assert every scan.
	var vp := get_viewport().get_visible_rect().size
	var dx := (vp.x - 960.0) * 0.5
	_subtitle_dx = dx
	_subtitle_nodes.clear()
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
				if child.name == "main dialogue":
					for sub in child.get_children():
						if sub is Control:
							_subtitle_nodes.append(sub)
							if not sub.has_meta("s14_base_x"):
								sub.set_meta("s14_base_x",
										(sub as Control).position.x)
							(sub as Control).position.x = \
									float(sub.get_meta("s14_base_x")) + dx
							shifted += 1
				elif child is Control and child.name != "viewblocker parent" \
						and not child.has_meta("s12_centered"):
					child.set_meta("s12_centered", true)
					(child as Control).position.x += dx
					shifted += 1
	print("S11_UI_CENTER dx=%.1f vp=%s shifted=%d subtitle=%d"
			% [dx, str(vp), shifted, _subtitle_nodes.size()])


func _assert_subtitle_center() -> void:
	for sub in _subtitle_nodes:
		if is_instance_valid(sub) and sub.has_meta("s14_base_x"):
			var want := float(sub.get_meta("s14_base_x")) + _subtitle_dx
			if absf((sub as Control).position.x - want) > 0.5:
				(sub as Control).position.x = want


func _sync_post_copies() -> void:
	# v18 heat: hidden post passes (color precision / dithering /
	# test, + vignette overlay on Mobile) kept copy_mode=VIEWPORT,
	# i.e. 3-4 wasted fullscreen backbuffer copies every frame at
	# panel resolution. Only copy when the quad actually shows.
	for bbc in _post_bbc:
		if not is_instance_valid(bbc):
			continue
		var quad: Node = bbc.get_child(0) \
				if bbc.get_child_count() > 0 else null
		var vis: bool = quad is CanvasItem \
				and (quad as CanvasItem).is_visible_in_tree()
		var want := BackBufferCopy.COPY_MODE_VIEWPORT if vis \
				else BackBufferCopy.COPY_MODE_DISABLED
		if bbc.copy_mode != want:
			bbc.copy_mode = want
			print("S18_POST_COPY ", bbc.get_parent().name,
					" mode=", want)


func _enhance_materials(scene: Node) -> void:
	# Anisotropic filtering on all materials (grazing-angle table
	# textures speckled without it) + shell color separation:
	# authored live (1,.28,.29) / blank (.29,.5,1) wash out under
	# env saturation 0.26 + 7-level posterization. Boost only
	# these two materials; global tone untouched.
	var seen := {}
	var aniso := 0
	for mi in scene.find_children("*", "MeshInstance3D", true, false):
		var mesh := (mi as MeshInstance3D).mesh
		if mesh == null:
			continue
		for si in mesh.get_surface_count():
			var mat := (mi as MeshInstance3D) \
					.get_surface_override_material(si)
			if mat == null:
				mat = mesh.surface_get_material(si)
			if not (mat is BaseMaterial3D):
				continue
			var bm := mat as BaseMaterial3D
			if seen.has(bm.get_instance_id()):
				continue
			seen[bm.get_instance_id()] = true
			if bm.texture_filter \
					!= BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC:
				bm.texture_filter = \
						BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
				aniso += 1
	for pair in [["res://materials/mat_shell live.tres",
					Color(1.0, 0.03, 0.05)],
			["res://materials/mat_shell blank.tres",
					Color(0.02, 0.25, 1.0)]]:
		if ResourceLoader.exists(pair[0]):
			var bm := load(pair[0]) as BaseMaterial3D
			if bm:
				bm.albedo_color = pair[1]
				bm.emission_enabled = true
				bm.emission = pair[1]
				bm.emission_energy_multiplier = 0.55
				print("S18_SHELL_BOOST ", pair[0], " ", pair[1])
	print("S18_ANISO materials=", seen.size(), " changed=", aniso)


func _tune_lights(scene: Node) -> void:
	# 18 shadow-casting omni lights (cube shadow maps) authored
	# for desktop Forward+. Dual-paraboloid is far cheaper on
	# Mobile; posterized look hides the difference.
	var tuned := 0
	for n in scene.find_children("*", "OmniLight3D", true, false):
		var omni := n as OmniLight3D
		if omni.shadow_enabled \
				and omni.omni_shadow_mode \
				!= OmniLight3D.SHADOW_DUAL_PARABOLOID:
			omni.omni_shadow_mode = OmniLight3D.SHADOW_DUAL_PARABOLOID
			tuned += 1
	if tuned > 0:
		print("S18_SHADOW_TUNE omni_dual_paraboloid=", tuned)


func _repair_normal_textures(scene: Node) -> void:
	# v14 gun texture: converter decoded DXT_RA_AS_RG as BC5 (both
	# halves as alpha blocks). RA_AS_RG is DXT5-layout: X in the
	# color block's R, Y in the alpha block. The pack's ASTC
	# normals therefore carry Y in R and garbage (mean ~22) in G,
	# B=0 -> black blotchy lighting, worst on the shotgun.
	# Converter fixed for future packs; for the already-copied
	# pack, repair at runtime: X is lost, approximate X=128 (most
	# authored normals are near-flat in X), Y=old R, Z rebuilt.
	# Detect broken normals by B~0 + G mean far from 128.
	var fixed := 0
	var t0 := Time.get_ticks_msec()
	for mi in scene.find_children("*", "MeshInstance3D", true, false):
		var mesh := (mi as MeshInstance3D).mesh
		if mesh == null:
			continue
		for si in mesh.get_surface_count():
			var mat := (mi as MeshInstance3D) \
					.get_surface_override_material(si)
			if mat == null:
				mat = mesh.surface_get_material(si)
			if not (mat is BaseMaterial3D):
				continue
			var bm := mat as BaseMaterial3D
			if not bm.normal_enabled or bm.normal_texture == null:
				continue
			var tp := bm.normal_texture.resource_path
			if _normal_fixed.has(tp):
				if bm.normal_texture != _normal_fixed[tp]:
					bm.normal_texture = _normal_fixed[tp]
				continue
			var img := bm.normal_texture.get_image()
			if img == null or img.get_width() == 0:
				continue
			if img.is_compressed():
				img.decompress()
			img.convert(Image.FORMAT_RGBA8)
			var data := img.get_data()
			if img.get_format() != Image.FORMAT_RGBA8 \
					or data.size() < img.get_width() * img.get_height() * 4:
				# ASTC decompress unavailable (headless dummy);
				# skip safely, do not retry every scene.
				_normal_fixed[tp] = bm.normal_texture
				continue
			var n := img.get_width() * img.get_height()
			var sum_b := 0
			var step := maxi(1, n / 4096)
			var cnt := 0
			for i in range(0, n, step):
				sum_b += data[i * 4 + 2]
				cnt += 1
			# Authored normal B mean is ~200; broken pack B=0.
			# (Garbage G mean can be ~103, near 128, so G is not
			# a usable detector.)
			if cnt == 0 or float(sum_b) / cnt > 8.0:
				_normal_fixed[tp] = bm.normal_texture
				continue
			# LUT: old R (=Y) -> rebuilt Z byte; G = old R as-is.
			if _normal_z_lut.is_empty():
				for v in 256:
					var y := float(v) / 255.0 * 2.0 - 1.0
					_normal_z_lut.append(int(
							(sqrt(maxf(0.0, 1.0 - y * y)) * 0.5 + 0.5)
							* 255.0))
			for i in n:
				var old_r: int = data[i * 4]
				data[i * 4] = 128
				data[i * 4 + 1] = old_r
				data[i * 4 + 2] = _normal_z_lut[old_r]
				data[i * 4 + 3] = 255
			var fixed_img := Image.create_from_data(img.get_width(),
					img.get_height(), false,
					Image.FORMAT_RGBA8, data.slice(0, n * 4))
			fixed_img.generate_mipmaps()
			var tex := ImageTexture.create_from_image(fixed_img)
			tex.resource_path = tp
			_normal_fixed[tp] = tex
			bm.normal_texture = tex
			fixed += 1
	if fixed > 0:
		print("S14_NORMAL_REPAIR fixed=%d ms=%d"
				% [fixed, Time.get_ticks_msec() - t0])
		_append_log("法线贴图修复 %d 张（%dms）"
				% [fixed, Time.get_ticks_msec() - t0])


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
	# No autosave here: Reset/new-game ClearSave()s then changes
	# scene; re-saving would resurrect the cleared progress.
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
