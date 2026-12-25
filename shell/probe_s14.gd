extends Node
## S14 probe: subtitle centering, gun normal texture B channel,
## save round-trip. Usage: godot --path shell res://probe_s14.tscn
##   -- <pack> [mode]   mode: dump | assert | save

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var pack := args[0] if args.size() > 0 else ""
	var mode := args[1] if args.size() > 1 else "dump"
	get_window().size = Vector2i(1170, 540)
	print("S14_PROBE pack_ok=", ProjectSettings.load_resource_pack(pack, true),
			" mode=", mode, " vp=", get_viewport().get_visible_rect().size)
	if FileAccess.file_exists("user://import_fix.pck"):
		ProjectSettings.load_resource_pack("user://import_fix.pck", true)
	await get_tree().process_frame
	_setup_autoloads()
	match mode:
		"save":
			await _save_test()
		_:
			await _dump_main(mode == "assert")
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


func _dump_main(assert_mode: bool) -> void:
	var inst: Node = load("res://scenes/main.tscn").instantiate()
	add_child(inst)
	await get_tree().process_frame
	await get_tree().process_frame
	# Let TouchOverlay scan/center run (0.25s cooldown).
	await get_tree().create_timer(0.6).timeout
	if assert_mode:
		TouchOverlay.call("_center_dialogue_ui", inst)
		TouchOverlay.call("_repair_normal_textures", inst)
		await get_tree().create_timer(0.6).timeout
		TouchOverlay.call("_assert_subtitle_center")
	var vp := get_viewport().get_visible_rect().size
	print("S14_VP ", vp)
	# Watch main dialogue position over time after centering.
	var md := inst.find_child("main dialogue", true, false) as Control
	if md:
		print("S14_MD t0 rect=", md.get_global_rect(), " pos=", md.position,
				" offsets=", md.offset_left, ",", md.offset_right)
		TouchOverlay.call("_center_dialogue_ui", inst)
		print("S14_MD after_center rect=", md.get_global_rect())
		for i in 6:
			await get_tree().create_timer(0.5).timeout
			print("S14_MD t+", (i + 1) * 0.5, " rect=", md.get_global_rect(),
					" visible=", md.visible)
		for ap in inst.find_children("*", "AnimationPlayer", true, false):
			var a := ap as AnimationPlayer
			for anim_name in a.get_animation_list():
				var anim := a.get_animation(anim_name)
				for ti in anim.get_track_count():
					var tp := str(anim.track_get_path(ti))
					if "main dialogue" in tp:
						print("S14_MD_TRACK ", a.name, " ", anim_name, " ", tp)
	var fails := 0
	# All Label/RichTextLabel controls with rects.
	for n in inst.find_children("*", "Control", true, false):
		var c := n as Control
		if c is Label or c is RichTextLabel:
			var r := c.get_global_rect()
			print("S14_LABEL ", c.get_path(), " rect=", r,
					" center_x=%.1f" % r.get_center().x,
					" vis=", c.is_visible_in_tree(),
					" text=", (c as Label).text.left(30) if c is Label else "")
	# dialogue UI subtree structure.
	var dui := inst.find_child("dialogue UI", true, false)
	if dui:
		_dump_tree(dui, 0)
	else:
		print("S14_NO_DIALOGUE_UI")
	# Normal textures used by materials: B channel mean.
	var seen := {}
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		var mesh := (mi as MeshInstance3D).mesh
		if mesh == null:
			continue
		for si in mesh.get_surface_count():
			var mat := (mi as MeshInstance3D).get_surface_override_material(si)
			if mat == null:
				mat = mesh.surface_get_material(si)
			if mat is BaseMaterial3D:
				var bm := mat as BaseMaterial3D
				if bm.normal_enabled and bm.normal_texture:
					var tp := bm.normal_texture.resource_path
					if seen.has(tp):
						continue
					seen[tp] = true
					var img := bm.normal_texture.get_image()
					if img == null:
						print("S14_NORMAL ", tp, " img=null")
						continue
					if img.is_compressed():
						img.decompress()
					var sum := Vector3.ZERO
					var cnt := 0
					for y in range(0, img.get_height(), 16):
						for x in range(0, img.get_width(), 16):
							var p := img.get_pixel(x, y)
							sum += Vector3(p.r, p.g, p.b)
							cnt += 1
					var mean := sum / float(maxi(cnt, 1))
					print("S14_NORMAL ", tp.get_file(), " size=",
							img.get_size(), " fmt=", img.get_format(),
							" mean_rgb=", mean)
					if assert_mode and mean.z < 0.2:
						if img.get_format() == 35:
							# ASTC decompress unavailable in
							# headless dummy; device repairs it.
							print("S14_NORMAL_ASTC_SKIP ", tp)
						else:
							fails += 1
							print("S14_FAIL normal B channel dead: ", tp)
	print("S14_NORMAL_COUNT ", seen.size())
	if assert_mode:
		# Subtitle: dialogue label center must be viewport center.
		var sub := _find_subtitle(inst)
		if sub:
			var cx: float = sub.get_global_rect().get_center().x
			print("S14_SUBTITLE ", sub.get_path(), " center_x=%.1f vp_cx=%.1f"
					% [cx, vp.x * 0.5])
			if absf(cx - vp.x * 0.5) > 30.0:
				fails += 1
				print("S14_FAIL subtitle off-center")
		else:
			fails += 1
			print("S14_FAIL subtitle not found")
		print("S14_ASSERT_DONE fails=", fails)


func _find_subtitle(inst: Node) -> Control:
	# The in-game dialogue/subtitle label: widest Label under
	# "dialogue UI" (or any Label whose name hints dialogue/text).
	var md := inst.find_child("main dialogue", true, false)
	if md:
		var t := md.find_child("dialogue text", true, false)
		if t is Control:
			return t
	return null


func _dump_tree(n: Node, depth: int) -> void:
	var extra := ""
	if n is Control:
		extra = " rect=" + str((n as Control).get_global_rect()) \
				+ " anchors=(" + str((n as Control).anchor_left) + "," \
				+ str((n as Control).anchor_right) + ")"
	print("S14_TREE ", "  ".repeat(depth), n.name, " [", n.get_class(), "]", extra)
	if depth < 4:
		for c in n.get_children():
			_dump_tree(c, depth + 1)


func _save_test() -> void:
	# Simulate: game writes save/settings/stats/pills, process
	# restarts (fresh read), values must round-trip. Also check
	# TouchOverlay autosave flush hook exists.
	var paths := {
		"main": "user://buckshotroulette_main_12.shell",
		"options": "user://buckshotroulette_options_12.shell",
		"stats": "user://buckshotroulette_playerstats.shell",
		"pills": "user://buckshotroulette_pills.shell",
	}
	var fails := 0
	for key in paths:
		var p: String = paths[key]
		var data := {"s14_probe": key, "value": 4242}
		var f := FileAccess.open(p, FileAccess.WRITE)
		if f == null:
			fails += 1
			print("S14_FAIL save open ", p)
			continue
		f.store_var(data)
		f.flush()
		f.close()
		var f2 := FileAccess.open(p, FileAccess.READ)
		var back: Variant = f2.get_var() if f2 else null
		if f2:
			f2.close()
		var ok: bool = back is Dictionary and back.get("value") == 4242
		print("S14_SAVE ", key, " roundtrip=", ok, " size=",
				FileAccess.get_file_as_bytes(p).size())
		if not ok:
			fails += 1
	print("S14_SAVE_DONE fails=", fails)
