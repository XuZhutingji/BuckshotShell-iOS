extends Node
## S12 probe: enumerate fullscreen quads / env / screenshot at 1170x540.
## Usage: godot --path shell res://probe_s12.tscn -- <pack> <mode> [outdir]
## mode: enum | shot_menu | shot_main | shot_transition | assert

var _outdir := "/tmp/s12"

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var pack := args[0] if args.size() > 0 else ""
	var mode := args[1] if args.size() > 1 else "enum"
	if args.size() > 2:
		_outdir = args[2]
	get_window().size = Vector2i(1170, 540)
	print("S12_PROBE pack_ok=", ProjectSettings.load_resource_pack(pack, true),
			" mode=", mode, " vp=", get_viewport().get_visible_rect().size)
	await get_tree().process_frame
	_setup_autoloads()
	match mode:
		"authored":
			for sname in ["menu", "main"]:
				var inst2: Node = load("res://scenes/%s.tscn" % sname).instantiate()
				for pn in inst2.find_children("*", "Node", true, false):
					var scr2: Script = pn.get_script()
					if scr2 and scr2.resource_path.ends_with("PipelineManager.gd"):
						var ov2: Variant = pn.get("overlay")
						print("S12_AUTHORED ", sname, " overlay_visible=",
								ov2.visible if ov2 is CanvasItem else null)
				for nm in ["opengl post processing", "posterization test",
						"color precision", "dithering", "test"]:
					var node2 := inst2.find_child(nm, true, false)
					print("S12_AUTHORED ", sname, " ", nm, " visible=",
							node2.visible if node2 is CanvasItem else null)
				inst2.free()
			get_tree().quit(0)
		"enum":
			var scenes: Array = args[3].split(",") if args.size() > 3 else ["menu", "main"]
			for s in scenes:
				await _enum_scene(s)
			get_tree().quit(0)
		"shot_menu", "shot_main", "shot_transition", "shot_table", "shot_menu_late":
			await _shot(mode)
			get_tree().quit(0)
		"assert":
			await _assert_real()
		_:
			print("S12_UNKNOWN_MODE")
			get_tree().quit(2)


func _setup_autoloads() -> void:
	# Mirror main.gd: input/audio/settings minimal + autoload swap.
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
			print("S12_AUTOLOAD ", pair[0], " ok")
	TranslationServer.set_locale("zh_CN")


func _assert_real() -> void:
	var fails := 0
	for sname in ["menu", "main"]:
		var inst: Node = load("res://scenes/%s.tscn" % sname).instantiate()
		add_child(inst)
		# TouchOverlay caches per current_scene (probe); force collect.
		TouchOverlay.set("_cached_scene", null)
		await get_tree().create_timer(0.8).timeout
		var vp := get_viewport().get_visible_rect().size
		var rects: Array = TouchOverlay.get("_rect_cache")
		print("S12_ASSERT ", sname, " rects=", rects.size(), " vp=", vp)
		if rects.size() < 3:
			fails += 1
			print("S12_FAIL ", sname, " too few rects")
		for cr in rects:
			if not is_instance_valid(cr):
				continue
			var r: Rect2 = cr.get_global_rect()
			var ok := r.position.x <= 0.5 and r.position.y <= 0.5 \
					and r.end.x >= vp.x - 0.5 and r.end.y >= vp.y - 0.5
			print("S12_ASSERT_RECT ", sname, " ", cr.get_path(),
					" rect=", r, " ok=", ok)
			if not ok:
				fails += 1
		var we := inst.find_child("WorldEnvironment", true, false) \
				as WorldEnvironment
		if we and we.environment:
			var env := we.environment
			print("S12_ASSERT_ENV ", sname, " bright=%.2f contrast=%.2f sat=%.2f"
					% [env.adjustment_brightness, env.adjustment_contrast,
					env.adjustment_saturation])
			# v15 calibrated to original reference tone:
			# main 0.98/0.72/0.32, menu brightness 1.22.
			var exp_bright := 1.22 if sname == "menu" else 0.98
			var exp_sat := 0.36 if sname == "menu" else 0.32
			if absf(env.adjustment_brightness - exp_bright) > 0.03 \
					or absf(env.adjustment_saturation - exp_sat) > 0.01:
				fails += 1
				print("S12_FAIL env modified ", sname)
		inst.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame
	print("S12_ASSERT_DONE fails=", fails)
	get_tree().quit(1 if fails > 0 else 0)

func _enum_scene(sname: String) -> void:
	var path := "res://scenes/%s.tscn" % sname
	if not ResourceLoader.exists(path):
		print("S12_ENUM ", sname, " MISSING")
		return
	var inst: Node = load(path).instantiate()
	add_child(inst)
	await get_tree().create_timer(0.8).timeout
	print("S12_ENUM_BEGIN ", sname, " vp=", get_viewport().get_visible_rect().size)
	_walk(inst, sname)
	var vb3 := inst.find_child("viewblocker", true, false)
	if vb3 == null:
		vb3 = inst.find_child("viewblcoker", true, false)
	var n: Node = vb3
	while n:
		if n is Control:
			var c := n as Control
			print("S12_VBCHAIN ", sname, " ", c.name, " rect=", c.get_global_rect(),
					" clip=", c.clip_contents, " visible=", c.visible)
		else:
			print("S12_VBCHAIN ", sname, " ", n.name, " ", n.get_class())
		n = n.get_parent()
	for pn in inst.find_children("*", "Node", true, false):
		var scr: Script = pn.get_script()
		if scr and scr.resource_path.ends_with("PipelineManager.gd"):
			var ov: Variant = pn.get("overlay")
			print("S12_PIPELINE ", sname, " overlay=", ov,
					" path=", ov.get_path() if ov is Node else null,
					" visible=", ov.visible if ov is CanvasItem else null,
					" scene=", pn.get("scene"))
	print("S12_ENUM_END ", sname)
	inst.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame

func _walk(node: Node, sname: String) -> void:
	if node is Control:
		var c := node as Control
		var r := c.get_global_rect()
		if r.size.x > 400.0 and r.size.y > 200.0:
			var mat := ""
			if c.material:
				mat = str(c.material.get_class()) + " " + c.material.resource_path
				if c.material is ShaderMaterial:
					var sm := c.material as ShaderMaterial
					if sm.shader:
						mat += " shader=" + sm.shader.resource_path
			print("S12_CTRL ", sname, " ", c.get_path(), " class=", c.get_class(),
					" rect=", r, " anchors=", c.anchor_left, ",", c.anchor_top,
					",", c.anchor_right, ",", c.anchor_bottom,
					" visible=", c.visible, " mat=", mat)

	if node is ColorRect and "post processing" in str(node.get_path()):
		var chain := []
		var n: Node = node
		while n:
			if n is Node2D:
				chain.append("%s pos=%s scale=%s rot=%.3f" % [n.name, (n as Node2D).position, (n as Node2D).scale, (n as Node2D).rotation])
			elif n is Control:
				chain.append("%s rect=%s scale=%s" % [n.name, (n as Control).get_rect(), (n as Control).scale])
			else:
				chain.append(n.name)
			n = n.get_parent()
		print("S12_CHAIN ", sname, " vis_in_tree=", (node as CanvasItem).is_visible_in_tree(), " ", " <- ".join(chain))
		var sm := (node as ColorRect).material as ShaderMaterial
		if sm and sm.shader:
			print("S12_SHADER ", sname, " ", sm.shader.resource_path, " params:")
			for prm in sm.shader.get_shader_uniform_list():
				print("S12_PARAM ", prm.name, "=", sm.get_shader_parameter(prm.name))
			print("S12_SHADERCODE_BEGIN ", sm.shader.resource_path)
			print(sm.shader.code)
			print("S12_SHADERCODE_END")
	if node is CanvasLayer:
		print("S12_LAYER ", sname, " ", node.get_path(),
				" layer=", (node as CanvasLayer).layer,
				" visible=", (node as CanvasLayer).visible)
	if node is BackBufferCopy:
		print("S12_BBC ", sname, " ", node.get_path(),
				" mode=", (node as BackBufferCopy).copy_mode,
				" rect=", (node as BackBufferCopy).rect)
	if node is AnimationPlayer:
		var ap := node as AnimationPlayer
		for anim_name in ap.get_animation_list():
			var anim := ap.get_animation(anim_name)
			for ti in anim.get_track_count():
				var tp := str(anim.track_get_path(ti))
				if "viewblock" in tp or "viewblcok" in tp or "post" in tp \
						or "brightness" in tp or "environment" in tp \
						or "ColorRect" in tp:
					print("S12_ANIM ", sname, " ", ap.get_path(), " anim=",
							anim_name, " track=", tp, " keys=",
							anim.track_get_key_count(ti))
	if node is WorldEnvironment:
		var env := (node as WorldEnvironment).environment
		if env:
			print("S12_ENV ", sname, " ", node.get_path(),
					" bg=", env.background_mode,
					" tonemap_mode=", env.tonemap_mode, " exposure=", env.tonemap_exposure, " white=", env.tonemap_white,
					" adj=", env.adjustment_enabled,
					" bright=", env.adjustment_brightness,
					" contrast=", env.adjustment_contrast,
					" sat=", env.adjustment_saturation,
					" glow=", env.glow_enabled,
					" fog=", env.fog_enabled,
					" volfog=", env.volumetric_fog_enabled)
	if node is Camera3D:
		var cam := node as Camera3D
		print("S12_CAM ", sname, " ", cam.get_path(), " fov=", cam.fov,
				" current=", cam.current, " attrs=", cam.attributes)
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh is QuadMesh:
			var q := mi.mesh as QuadMesh
			var smat := mi.get_surface_override_material(0)
			var mdesc := ""
			if smat:
				mdesc = smat.get_class() + " " + smat.resource_path
				if smat is ShaderMaterial and (smat as ShaderMaterial).shader:
					mdesc += " shader=" + (smat as ShaderMaterial).shader.resource_path
			print("S12_QUAD ", sname, " ", mi.get_path(), " size=", q.size,
					" pos=", mi.global_position, " visible=", mi.visible,
					" transparency=", mi.transparency, " mat=", mdesc)
	for child in node.get_children():
		_walk(child, sname)

func _shot(mode: String) -> void:
	var sname := "main" if mode in ["shot_main", "shot_table"] else "menu"
	var inst: Node = load("res://scenes/%s.tscn" % sname).instantiate()
	add_child(inst)
	await get_tree().create_timer(12.0 if mode == "shot_menu_late" else 1.5).timeout
	if mode == "shot_table":
		for n in inst.find_children("*", "Node", true, false):
			var scr: Script = n.get_script()
			if scr and scr.resource_path.ends_with("CameraManager.gd"):
				for s in n.get("socketArray"):
					print("S12_SOCKET ", s.get("socketName"), " pos=", s.get("pos"),
							" rot=", s.get("rot"), " fov=", s.get("fov"))
				for ap in inst.find_children("*", "AnimationPlayer", true, false):
					(ap as AnimationPlayer).stop()
				var cam := n.get("cam") as Camera3D
				for s in n.get("socketArray"):
					if s.get("socketName") == "shell compartment":
						cam.global_position = s.get("pos")
						cam.global_rotation_degrees = s.get("rot")
						cam.fov = s.get("fov")
				var vb4 := inst.find_child("viewblcoker", true, false)
				if vb4:
					(vb4 as CanvasItem).visible = false
		await get_tree().create_timer(2.0).timeout
	if mode == "shot_transition":
		# Force viewblocker opaque like mid-transition.
		var vb := inst.find_child("viewblocker", true, false)
		if vb == null:
			vb = inst.find_child("viewblcoker", true, false)
		print("S12_TRANS vb=", vb)
		if vb is ColorRect:
			for ap in inst.find_children("*", "AnimationPlayer", true, false):
				(ap as AnimationPlayer).stop()
			(vb as ColorRect).visible = true
			(vb as ColorRect).color = Color(0, 0, 0, 1)
		await get_tree().process_frame
		await get_tree().process_frame
	var mask := TouchOverlay.get("_mask") as ColorRect
	if OS.get_cmdline_user_args().size() > 4 and OS.get_cmdline_user_args()[4] == "maskred":
		mask.color = Color(1, 0, 0, 1)
		mask.z_index = 4096
		TouchOverlay.set_process(false)
		print("S12_MASKRED set")
	var vb2 := TouchOverlay.get("_viewblocker") as ColorRect
	print("S12_MASKDBG mask=", mask, " rect=", mask.get_global_rect() if mask else null,
			" color=", mask.color if mask else null,
			" visible=", mask.visible if mask else null,
			" layer=", TouchOverlay.layer, " vb=", vb2,
			" vb_rect=", vb2.get_global_rect() if vb2 else null,
			" vb_color=", vb2.color if vb2 else null,
			" vb_visible=", vb2.visible if vb2 else null,
			" vb_modulate=", vb2.modulate if vb2 else null)
	if OS.has_feature("editor") or true:
		pass
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var out := _outdir.path_join("s12-%s.png" % mode)
	DirAccess.make_dir_recursive_absolute(_outdir)
	var err := img.save_png(out)
	print("S12_SHOT ", out, " err=", err, " size=", img.get_size())
	# Right-strip vs left-strip mean color: band detection.
	var w := img.get_width()
	var h := img.get_height()
	for label in ["left", "right"]:
		var x0 := 10 if label == "left" else w - 60
		var sum := Color(0, 0, 0)
		var n := 0
		for y in range(10, h - 10, 20):
			for x in range(x0, x0 + 50, 10):
				sum += img.get_pixel(x, y)
				n += 1
		print("S12_STRIP ", mode, " ", label, " mean=", sum / float(n))
