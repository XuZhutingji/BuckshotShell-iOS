extends Node
## S15 probe: original-element audit + color calibration shots.
## Usage: godot --path shell res://probe_s15.tscn -- <pack> [mode] [outdir]
## mode: dump | shot (table view, env variants) | assert

var _outdir := "/tmp/s15"

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var pack := args[0] if args.size() > 0 else ""
	var mode := args[1] if args.size() > 1 else "dump"
	if args.size() > 2:
		_outdir = args[2]
	get_window().size = Vector2i(1170, 540)
	print("S15_PROBE pack_ok=", ProjectSettings.load_resource_pack(pack, true),
			" mode=", mode, " vp=", get_viewport().get_visible_rect().size)
	if FileAccess.file_exists("user://import_fix.pck"):
		ProjectSettings.load_resource_pack("user://import_fix.pck", true)
	await get_tree().process_frame
	_setup_autoloads()
	match mode:
		"envanim":
			var inst: Node = load("res://scenes/main.tscn").instantiate()
			add_child(inst)
			await get_tree().create_timer(0.5).timeout
			for ap in inst.find_children("*", "AnimationPlayer", true, false):
				for an in (ap as AnimationPlayer).get_animation_list():
					var anim := (ap as AnimationPlayer).get_animation(an)
					for ti in anim.get_track_count():
						var tp := str(anim.track_get_path(ti))
						if "environment" in tp or "brightness" in tp \
								or "contrast" in tp or "saturation" in tp:
							var keys := []
							for ki in anim.track_get_key_count(ti):
								keys.append("%s=%s" % [anim.track_get_key_time(ti, ki),
										str(anim.track_get_key_value(ti, ki))])
							print("S15_ENVTRACK ", ap.name, " ", an, " ", tp, " ", keys)
			TranslationServer.set_locale("ZHS")
			for n in inst.find_children("*", "Node", true, false):
				var scr3: Script = n.get_script()
				if scr3 and scr3.resource_path.ends_with("PickupIndicator.gd"):
					print("S15_INDICATOR ", n.get_path(),
							" name=", n.get("itemName"),
							" tr=", tr(str(n.get("itemName"))),
							" desc=", str(n.get("itemDescription")).left(60),
							" desc_tr=", tr(str(n.get("itemDescription"))).left(60))
			print("S15_LOCALES ", TranslationServer.get_loaded_locales())
			for loc in TranslationServer.get_loaded_locales():
				TranslationServer.set_locale(loc)
				print("S15_TR ", loc, " YOU=", tr("YOU"),
						" DEALER=", tr("DEALER"), " Shotgun=", tr("Shotgun"),
						" START=", tr("START"))
		"grep":
			var dir := DirAccess.open("res://scripts")
			for fn in dir.get_files():
				if fn.ends_with(".gd"):
					var scr := load("res://scripts/" + fn) as Script
					if scr:
						for line in scr.source_code.split("\n"):
							if "SetUI" in line or "BeginLerp" in line \
									or "EndLerp" in line \
									or "description" in line.to_lower() \
									or "array_obj" in line:
								print("S15_GREP ", fn, ": ", line.strip_edges())
		"textanim":
			var inst: Node = load("res://scenes/main.tscn").instantiate()
			add_child(inst)
			await get_tree().create_timer(0.6).timeout
			for nm in ["text you", "text dealer"]:
				var f := inst.find_child(nm, true, false) as Label3D
				if f:
					print("S15_L3D ", nm, " text=", f.text,
							" visible=", f.visible,
							" transp=", f.transparency,
							" modulate=", f.modulate,
							" outline_mod=", f.outline_modulate,
							" billboard=", f.billboard,
							" no_depth=", f.no_depth_test,
							" shaded=", f.shaded,
							" alpha_cut=", f.alpha_cut,
							" font_size=", f.font_size,
							" pos=", f.global_position,
							" parent=", f.get_parent().name,
							" parent_vis=", (f.get_parent() as Node3D).visible if f.get_parent() is Node3D else "?")
			var ap := inst.find_child("animator_shooting text", true, false) as AnimationPlayer
			if ap:
				for an in ap.get_animation_list():
					var anim := ap.get_animation(an)
					print("S15_ANIM ", an, " len=", anim.length)
					for ti in anim.get_track_count():
						var keys := []
						for ki in anim.track_get_key_count(ti):
							keys.append("%s=%s" % [anim.track_get_key_time(ti, ki),
									str(anim.track_get_key_value(ti, ki))])
						print("S15_TRACK ", an, " ", anim.track_get_path(ti),
								" type=", anim.track_get_type(ti), " keys=", keys)
			# DescriptionManager uiArray + item description subtree
			for n in inst.find_children("*", "Node", true, false):
				var scr: Script = n.get_script()
				if scr and scr.resource_path.ends_with("DescriptionManager.gd"):
					print("S15_DESCMGR uiArray=", n.get("uiArray"))
					for lb in n.get("uiArray"):
						print("S15_DESC_LABEL ", lb.get_path(),
								" rect=", (lb as Label).get_global_rect(),
								" modulate=", (lb as Label).modulate,
								" text=", (lb as Label).text.left(30))
				if scr and scr.resource_path.ends_with("DecisionTextManager.gd"):
					print("S15_DECMGR array_obj=", n.get("array_obj"),
							" uiParent=", n.get("uiParent"),
							" using_gl=", GlobalVariables.get("using_gl"))
		"scripts":
			for sp in ["InteractionManager", "MouseRaycast", "UserExit"]:
				var scr := load("res://scripts/%s.gd" % sp) as Script
				print("S15_SCRIPT_BEGIN ", sp)
				if scr:
					print(scr.source_code)
				print("S15_SCRIPT_END ", sp)
		"shot":
			await _shot_variants()
		"assert":
			await _assert_all()
		_:
			await _dump()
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
	# translations like main.gd
	var trs: Array = cfg.get("translations", [])
	if trs.is_empty():
		var da := DirAccess.open("res://localization")
		if da:
			for fn in da.get_files():
				if fn.ends_with(".translation"):
					trs.append("res://localization/" + fn)
	for tp in trs:
		if ResourceLoader.exists(tp):
			TranslationServer.add_translation(load(tp))
	print("S15_TRANSLATIONS ", trs.size())
	for pair in [["Steam", "res://_shell/steam_stub.gd"],
			["GlobalVariables", "res://scripts/GlobalVariables.gd"],
			["GlobalSteam", "res://scripts/Steam.gd"]]:
		var node := get_tree().root.get_node_or_null(NodePath(pair[0]))
		if node and ResourceLoader.exists(pair[1]):
			node.set_script(load(pair[1]))
			if node.has_method("_ready"):
				node.call("_ready")
	TranslationServer.set_locale("ZHS")


func _dump() -> void:
	for sname in ["menu", "main"]:
		var inst: Node = load("res://scenes/%s.tscn" % sname).instantiate()
		add_child(inst)
		await get_tree().create_timer(0.6).timeout
		print("S15_DUMP_BEGIN ", sname)
		# env + lights
		for n in inst.find_children("*", "WorldEnvironment", true, false):
			var env := (n as WorldEnvironment).environment
			if env:
				print("S15_ENV ", sname, " bright=", env.adjustment_brightness,
						" contrast=", env.adjustment_contrast,
						" sat=", env.adjustment_saturation,
						" tonemap=", env.tonemap_mode,
						" exposure=", env.tonemap_exposure,
						" white=", env.tonemap_white,
						" ambient_src=", env.ambient_light_source,
						" ambient_color=", env.ambient_light_color,
						" ambient_energy=", env.ambient_light_energy,
						" glow=", env.glow_enabled,
						" fog=", env.fog_enabled)
		for n in inst.find_children("*", "Light3D", true, false):
			var l := n as Light3D
			print("S15_LIGHT ", sname, " ", l.get_path(), " type=", l.get_class(),
					" color=", l.light_color, " energy=", l.light_energy,
					" visible=", l.visible,
					" range=", l.get("omni_range") if l is OmniLight3D else -1)
		# named interest nodes
		for nm in ["text you", "text dealer", "blood splatter plane",
				"main dialogue", "dialogue UI", "pause", "options",
				"health", "shell", "description", "item description",
				"hover", "tooltip"]:
			var f := inst.find_child(nm, true, false)
			if f:
				print("S15_NODE ", sname, " ", nm, " path=", f.get_path(),
						" class=", f.get_class(),
						" visible=", (f as CanvasItem).visible if f is CanvasItem else (f as Node3D).visible if f is Node3D else "?",
						" transparency=", (f as GeometryInstance3D).transparency if f is GeometryInstance3D else -1)
		# labels with text
		for n in inst.find_children("*", "Label", true, false):
			var lb := n as Label
			if lb.text.strip_edges() != "":
				print("S15_LABEL ", sname, " ", lb.get_path(),
						" rect=", lb.get_global_rect(),
						" vis=", lb.is_visible_in_tree(),
						" text=", lb.text.left(40).replace("\n", "/"))
		for n in inst.find_children("*", "RichTextLabel", true, false):
			var lb := n as RichTextLabel
			if lb.text.strip_edges() != "":
				print("S15_RTLABEL ", sname, " ", lb.get_path(),
						" rect=", lb.get_global_rect(),
						" vis=", lb.is_visible_in_tree(),
						" text=", lb.text.left(40).replace("\n", "/"))
		# scripts present (gameplay systems)
		var scripts := {}
		for n in inst.find_children("*", "Node", true, false):
			var scr: Script = n.get_script()
			if scr and scr.resource_path.begins_with("res://scripts/"):
				scripts[scr.resource_path.get_file()] = true
		var slist := scripts.keys()
		slist.sort()
		print("S15_SCRIPTS ", sname, " ", slist)
		# animations
		for n in inst.find_children("*", "AnimationPlayer", true, false):
			var ap := n as AnimationPlayer
			print("S15_ANIMS ", sname, " ", ap.get_path(), " ",
					ap.get_animation_list())
		# audio players
		var naudio := 0
		for n in inst.find_children("*", "AudioStreamPlayer", true, false):
			naudio += 1
		var naudio3d := 0
		for n in inst.find_children("*", "AudioStreamPlayer3D", true, false):
			naudio3d += 1
		print("S15_AUDIO ", sname, " players=", naudio, " players3d=", naudio3d)
		# camera sockets
		for n in inst.find_children("*", "Node", true, false):
			var scr2: Script = n.get_script()
			if scr2 and scr2.resource_path.ends_with("CameraManager.gd"):
				for s in n.get("socketArray"):
					print("S15_SOCKET ", s.get("socketName"),
							" pos=", s.get("pos"), " rot=", s.get("rot"),
							" fov=", s.get("fov"))
		print("S15_DUMP_END ", sname)
		inst.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame


func _table_cam(inst: Node) -> Camera3D:
	for n in inst.find_children("*", "Node", true, false):
		var scr: Script = n.get_script()
		if scr and scr.resource_path.ends_with("CameraManager.gd"):
			for ap in inst.find_children("*", "AnimationPlayer", true, false):
				(ap as AnimationPlayer).stop()
			var cam := n.get("cam") as Camera3D
			for s in n.get("socketArray"):
				print("S15_SOCKET ", s.get("socketName"))
				if s.get("socketName") in ["home"]:
					cam.global_position = s.get("pos")
					cam.global_rotation_degrees = s.get("rot")
					cam.fov = s.get("fov")
					print("S15_CAM_SET ", s.get("socketName"))
					return cam
			return cam
	return null


func _shot_variants() -> void:
	var inst: Node = load("res://scenes/main.tscn").instantiate()
	add_child(inst)
	await get_tree().create_timer(1.5).timeout
	TouchOverlay.set("_cached_scene", null)
	await get_tree().create_timer(0.6).timeout
	var vb := inst.find_child("viewblcoker", true, false)
	if vb:
		(vb as CanvasItem).visible = false
	var cam := _table_cam(inst)
	print("S15_CAM ", cam)
	DirAccess.make_dir_recursive_absolute(_outdir)
	# variant list: [label, bright, contrast, sat, exposure]
	var variants := [
		["authored", 1.49, 0.80, 0.26, 1.0],
		["calibrated", 0.98, 0.72, 0.32, 1.0],
		["calB", 0.95, 0.75, 0.33, 1.0],
		["calC", 1.05, 0.70, 0.30, 1.0],
		["calD", 0.90, 0.80, 0.33, 1.0],
	]
	var we := inst.find_child("WorldEnvironment", true, false) as WorldEnvironment
	TouchOverlay.set_process(false)  # authored shot must stay authored
	for v in variants:
		if we and we.environment:
			we.environment.adjustment_brightness = v[1]
			we.environment.adjustment_contrast = v[2]
			we.environment.adjustment_saturation = v[3]
			we.environment.tonemap_exposure = v[4]
		await get_tree().create_timer(0.4).timeout
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var out := _outdir.path_join("s15-table-%s.png" % v[0])
		img.save_png(out)
		print("S15_SHOT ", out, " size=", img.get_size())
	TouchOverlay.set_process(true)
	# shooting text + item description forced visible shot
	if we and we.environment:
		we.environment.adjustment_brightness = 0.98
		we.environment.adjustment_contrast = 0.72
		we.environment.adjustment_saturation = 0.32
	for nm in ["text you", "text dealer"]:
		var f := inst.find_child(nm, true, false)
		print("S15_TEXTNODE ", nm, " ", f,
				" transp=", (f as GeometryInstance3D).transparency if f is GeometryInstance3D else -1,
				" visible=", (f as Node3D).visible if f is Node3D else "?")
		if f is GeometryInstance3D:
			# Only transparency, like "show text" animation;
			# TouchOverlay must drive visible (v15 fix).
			(f as GeometryInstance3D).transparency = 0.0
	# Item description centered shot (SHOTGUN keys, ZHS).
	for n in inst.find_children("*", "Node", true, false):
		var scr4: Script = n.get_script()
		if scr4 and scr4.resource_path.ends_with("DescriptionManager.gd"):
			var ui: Array = n.get("uiArray")
			ui[0].text = "SHOTGUN"
			ui[1].text = "SHOTGUN"
			ui[2].text = "SHOTGUN DESC"
			ui[3].text = "SHOTGUN DESC"
			for lb in ui:
				(lb as Label).modulate.a = 1.0
				print("S15_DESC_SHOT rect=", (lb as Label).get_global_rect(),
						" center_x=", (lb as Label).get_global_rect().get_center().x,
						" text=", (lb as Label).text)
	await get_tree().create_timer(0.5).timeout
	for nm2 in ["text you", "text dealer"]:
		var f2 := inst.find_child(nm2, true, false)
		print("S15_TEXT_AFTER_SYNC ", nm2, " visible=",
				(f2 as Node3D).visible if f2 is Node3D else "?",
				" text=", (f2 as Label3D).text if f2 is Label3D else "?")
	await RenderingServer.frame_post_draw
	var img2 := get_viewport().get_texture().get_image()
	img2.save_png(_outdir.path_join("s15-text-you-dealer.png"))
	print("S15_SHOT text-you-dealer")


func _assert_all() -> void:
	# Placeholder filled after fixes: checks env calibration values
	# applied by TouchOverlay + text nodes sync + description center.
	var inst: Node = load("res://scenes/main.tscn").instantiate()
	add_child(inst)
	await get_tree().create_timer(1.0).timeout
	TouchOverlay.set("_cached_scene", null)
	await get_tree().create_timer(0.8).timeout
	var fails := 0
	var we := inst.find_child("WorldEnvironment", true, false) as WorldEnvironment
	if we and we.environment:
		print("S15_ASSERT_ENV bright=%.2f contrast=%.2f sat=%.2f" % [
				we.environment.adjustment_brightness,
				we.environment.adjustment_contrast,
				we.environment.adjustment_saturation])
	for nm in ["text you", "text dealer"]:
		var f := inst.find_child(nm, true, false)
		var ok := f != null
		print("S15_ASSERT_TEXT ", nm, " exists=", ok)
		if not ok:
			fails += 1
	if we and we.environment:
		if absf(we.environment.adjustment_brightness - 0.98) > 0.03:
			fails += 1
			print("S15_FAIL env brightness not calibrated")
		if absf(we.environment.adjustment_saturation - 0.32) > 0.01:
			fails += 1
			print("S15_FAIL env saturation")
	# text visible sync: transparency 0 -> visible true via overlay
	for nm in ["text you", "text dealer"]:
		var f := inst.find_child(nm, true, false) as GeometryInstance3D
		if f:
			f.transparency = 0.0
	await get_tree().create_timer(0.3).timeout
	for nm in ["text you", "text dealer"]:
		var f := inst.find_child(nm, true, false) as Node3D
		print("S15_ASSERT_TEXT_VIS ", nm, " visible=", f.visible if f else "?")
		if f == null or not f.visible:
			fails += 1
	# description center
	for n in inst.find_children("*", "Node", true, false):
		var scr5: Script = n.get_script()
		if scr5 and scr5.resource_path.ends_with("DescriptionManager.gd"):
			for lb in n.get("uiArray"):
				var cx: float = (lb as Label).get_global_rect().get_center().x
				print("S15_ASSERT_DESC center_x=", cx)
				if absf(cx - 585.0) > 2.0:
					fails += 1
	# touch defer logic
	TouchOverlay.set("_touch_msec", Time.get_ticks_msec())
	var fake_branch := Node.new()
	fake_branch.set_meta("x", 1)
	# branch needs interactionAlias property: use a scriptless check
	# via real branch if present
	var real_branch: Node = null
	for n in inst.find_children("*", "Node", true, false):
		var scr6: Script = n.get_script()
		if scr6 and scr6.resource_path.ends_with("InteractionBranch.gd") \
				and str(n.get("interactionAlias")) == "shotgun":
			real_branch = n
			break
	if real_branch:
		var d1: bool = TouchOverlay.call("should_defer_touch_tap", real_branch)
		TouchOverlay.set("_touch_msec", Time.get_ticks_msec())
		var d2: bool = TouchOverlay.call("should_defer_touch_tap", real_branch)
		print("S15_ASSERT_DEFER first=", d1, " second=", d2)
		if not d1 or d2:
			fails += 1
	else:
		print("S15_ASSERT_DEFER no shotgun branch found")
		fails += 1
	print("S15_ASSERT_DONE fails=", fails)
