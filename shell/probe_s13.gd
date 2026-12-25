extends Node
## S13 probe: menu-entry right strip + death reentrancy.
## Usage: godot --path shell res://probe_s13.tscn -- <pack> <mode> [outdir]
## mode: menu_timeline | death_loop

var _outdir := "/tmp/s13"

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var pack := args[0] if args.size() > 0 else ""
	var mode := args[1] if args.size() > 1 else "menu_timeline"
	if args.size() > 2:
		_outdir = args[2]
	DirAccess.make_dir_recursive_absolute(_outdir)
	get_window().size = Vector2i(1170, 540)
	print("S13_PROBE pack_ok=", ProjectSettings.load_resource_pack(pack, true),
			" mode=", mode, " vp=", get_viewport().get_visible_rect().size)
	if FileAccess.file_exists("user://import_fix.pck"):
		print("S13_OVERLAY ok=", ProjectSettings.load_resource_pack(
				"user://import_fix.pck", true))
	await get_tree().process_frame
	if get_tree().root.has_meta("s13_driver"):
		await _death_loop()
		get_tree().quit(0)
		return
	_setup_autoloads()
	if mode == "death_loop":
		# Driver must survive scene unloads: live under root, not
		# as current_scene (which change_scene_deferred unloads).
		get_tree().root.set_meta("s13_driver", true)
		var driver := Node.new()
		driver.name = "s13_driver"
		driver.set_script(load("res://probe_s13.gd"))
		get_tree().root.add_child.call_deferred(driver)
		return
	match mode:
		"menu_timeline":
			await _menu_timeline()
		"death_loop":
			await _death_loop()
		_:
			print("S13_UNKNOWN_MODE")
	get_tree().quit(0)


func _setup_autoloads() -> void:
	var cfg: Dictionary = {}
	if FileAccess.file_exists("res://_shell/project_config.json"):
		var parsed: Variant = JSON.parse_string(
				FileAccess.get_file_as_string("res://_shell/project_config.json"))
		if parsed is Dictionary:
			cfg = parsed
	var actions: Dictionary = cfg.get("input_actions", {})
	for action_name in actions:
		var spec: Dictionary = actions[action_name]
		if not InputMap.has_action(action_name):
			InputMap.add_action(action_name)
		InputMap.action_erase_events(action_name)
		for event_str in spec.get("events", []):
			var event: Variant = str_to_var(event_str)
			if event is InputEvent:
				InputMap.action_add_event(action_name, event)
	var bus_path: String = cfg.get("audio_bus_layout", "")
	if bus_path != "" and ResourceLoader.exists(bus_path):
		var layout: Resource = load(bus_path)
		if layout is AudioBusLayout:
			AudioServer.set_bus_layout(layout)
	for pair in [["Steam", "res://_shell/steam_stub.gd"],
			["GlobalVariables", "res://scripts/GlobalVariables.gd"],
			["GlobalSteam", "res://scripts/Steam.gd"]]:
		var node := get_tree().root.get_node_or_null(NodePath(pair[0]))
		if node and ResourceLoader.exists(pair[1]):
			node.set_script(load(pair[1]))
			if node.has_method("_ready"):
				node.call("_ready")
	TranslationServer.set_locale("zh_CN")


func _dump(inst: Node, tag: String) -> void:
	for nm in ["ratchet", "viewblocker", "viewblcoker", "death screen",
			"credits backdrop", "mouse blocker panel"]:
		var n := inst.find_child(nm, true, false)
		if n is Control:
			var c := n as Control
			var extra := ""
			if c is ColorRect:
				extra = " color=" + str((c as ColorRect).color)
			if c is TextureRect:
				var tr := c as TextureRect
				extra = " tex=" + (tr.texture.resource_path if tr.texture else "null") \
						+ " expand=" + str(tr.expand_mode) \
						+ " stretch=" + str(tr.stretch_mode)
			print("S13_DUMP ", tag, " ", nm, " rect=", c.get_global_rect(),
					" visible=", c.visible, " vis_tree=", c.is_visible_in_tree(),
					" modulate=", c.modulate, " self_mod=", c.self_modulate, extra)
	var mask := TouchOverlay.get("_mask") as ColorRect
	if mask:
		print("S13_DUMP ", tag, " MASK rect=", mask.get_global_rect(),
				" color=", mask.color, " visible=", mask.visible)
	for ap in inst.find_children("*", "AnimationPlayer", true, false):
		var a := ap as AnimationPlayer
		if a.is_playing():
			print("S13_ANIM ", tag, " ", a.get_path(), " playing=",
					a.current_animation, " pos=", a.current_animation_position)


func _shot(tag: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var out := _outdir.path_join("s13-%s.png" % tag)
	print("S13_SHOT ", out, " err=", img.save_png(out), " size=", img.get_size())
	var w := img.get_width()
	var h := img.get_height()
	for label in ["left", "mid", "right"]:
		var x0 := 10 if label == "left" else (w / 2 - 25 if label == "mid" else w - 60)
		var sum := Color(0, 0, 0)
		var n := 0
		for y in range(10, h - 10, 10):
			for x in range(x0, x0 + 50, 5):
				sum += img.get_pixel(x, y)
				n += 1
		print("S13_STRIP ", tag, " ", label, " mean=", sum / float(n))


func _menu_timeline() -> void:
	var inst: Node = load("res://scenes/menu.tscn").instantiate()
	add_child(inst)
	var times := [0.0, 0.1, 0.3, 0.6, 1.0, 1.5, 2.5, 4.0, 7.0, 12.0]
	var prev := 0.0
	for t in times:
		if t > prev:
			await get_tree().create_timer(t - prev).timeout
		prev = t
		var tag := "menu-t%.1f" % t
		_dump(inst, tag)
		await _shot(tag)
	for ap in inst.find_children("*", "AnimationPlayer", true, false):
		var a := ap as AnimationPlayer
		for anim_name in a.get_animation_list():
			var anim := a.get_animation(anim_name)
			for ti in anim.get_track_count():
				var tp := str(anim.track_get_path(ti))
				if "ratchet" in tp or "viewblock" in tp:
					var keys := []
					for ki in anim.track_get_key_count(ti):
						keys.append("%s=%s" % [anim.track_get_key_time(ti, ki), anim.track_get_key_value(ti, ki)])
					print("S13_TRACK ", a.name, " ", anim_name, " ", tp, " ", " | ".join(keys))
	var rat := inst.find_child("ratchet", true, false) as TextureRect
	if rat and rat.texture:
		var img := rat.texture.get_image()
		print("S13_RATCHET_TEX size=", img.get_size(), " fmt=", img.get_format())
		for fy in [0.1, 0.5, 0.9]:
			for fx in [0.1, 0.5, 0.9]:
				print("S13_RATCHET_PX ", fx, ",", fy, " = ",
						img.get_pixel(int(fx * img.get_width()), int(fy * img.get_height())))
	print("S13_MENU_TIMELINE_DONE")


func _death_loop() -> void:
	# Full true-death flow through the real overlay-patched scripts:
	# main -> death (TempDeathScreen._ready immediately requests main)
	# -> main, repeated. Uses change_scene_deferred like device.
	for round_i in 3:
		print("S13_DEATH_ROUND ", round_i)
		TouchOverlay.change_scene_deferred("res://scenes/death.tscn")
		# Wait until back in main (death auto-redirects) or timeout.
		var waited := 0.0
		while waited < 30.0:
			await get_tree().create_timer(0.5).timeout
			waited += 0.5
			var sc := get_tree().current_scene
			if sc and sc.name == "main" and waited > 2.0:
				break
		var sc2 := get_tree().current_scene
		print("S13_DEATH_ROUND_DONE ", round_i, " scene=",
				sc2.name if sc2 else "null", " waited=", waited)
		await get_tree().create_timer(1.0).timeout
	print("S13_DEATH_LOOP_DONE")
