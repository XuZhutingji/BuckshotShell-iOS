extends Node
## S18 probe: grain/heat/shell-color audit + screenshots.
## Usage: godot --path shell res://probe_s18.tscn -- <pack> <mode> [outdir] [scale] [msaa]
## mode: enum | shot | assert

var _outdir := "/tmp/s18"

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var pack := args[0] if args.size() > 0 else ""
	var mode := args[1] if args.size() > 1 else "enum"
	if args.size() > 2:
		_outdir = args[2]
	# Simulate device-ish physical size (2x logical) so scaling_3d
	# behaves like on the 2868-wide phone panel.
	get_window().size = Vector2i(1560, 720)
	print("S18_PROBE pack_ok=", ProjectSettings.load_resource_pack(pack, true),
			" mode=", mode, " vp=", get_viewport().get_visible_rect().size,
			" win=", DisplayServer.window_get_size())
	await get_tree().process_frame
	_setup_autoloads()
	match mode:
		"enum":
			await _enum()
			get_tree().quit(0)
		"shot":
			var scale := float(args[3]) if args.size() > 3 else 0.66
			var msaa := int(args[4]) if args.size() > 4 else 0
			var tag := args[5] if args.size() > 5 else "shot"
			await _shot(scale, msaa, tag)
			get_tree().quit(0)
		"shells":
			await _shells()
			get_tree().quit(0)
		"assert":
			await _assert()
		_:
			print("S18_UNKNOWN_MODE")
			get_tree().quit(2)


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


func _load_main() -> Node:
	var inst: Node = load("res://scenes/main.tscn").instantiate()
	add_child(inst)
	TouchOverlay.set("_cached_scene", null)
	await get_tree().create_timer(1.2).timeout
	return inst


func _enum() -> void:
	var inst := await _load_main()
	# Post-processing chain: visibility + BackBufferCopy modes.
	for n in inst.find_children("*", "BackBufferCopy", true, false):
		var bbc := n as BackBufferCopy
		var quad: Node = bbc.get_child(0) if bbc.get_child_count() > 0 else null
		print("S18_POST ", bbc.get_path(), " copy_mode=", bbc.copy_mode,
				" parent_visible=", (bbc.get_parent() as CanvasItem).visible
				if bbc.get_parent() is CanvasItem else "?",
				" quad_visible=", (quad as CanvasItem).visible
				if quad is CanvasItem else "?",
				" quad_in_tree=", (quad as CanvasItem).is_visible_in_tree()
				if quad is CanvasItem else "?")
	# Lights + shadows audit.
	var lights := 0
	var shadow_lights := 0
	for n in inst.find_children("*", "Light3D", true, false):
		lights += 1
		if (n as Light3D).shadow_enabled:
			shadow_lights += 1
			print("S18_SHADOW_LIGHT ", n.get_path(), " type=", n.get_class(),
					" energy=", (n as Light3D).light_energy)
	print("S18_LIGHTS total=", lights, " shadow=", shadow_lights)
	# Shell materials (live/blank) authored values.
	for p in ["res://materials/mat_shell live.tres",
			"res://materials/mat_shell blank.tres",
			"res://materials/mat_shell emissive.tres"]:
		var m: Resource = load(p) if ResourceLoader.exists(p) else null
		if m is BaseMaterial3D:
			var bm := m as BaseMaterial3D
			print("S18_SHELLMAT ", p, " albedo=", bm.albedo_color,
					" albedo_tex=", bm.albedo_texture.resource_path
					if bm.albedo_texture else "none",
					" emission=", bm.emission_enabled, " ",
					bm.emission, " x", bm.emission_energy_multiplier,
					" filter=", bm.texture_filter,
					" shading=", bm.shading_mode)
		else:
			print("S18_SHELLMAT ", p, " MISSING/", m)
	# Material filter census.
	var filters := {}
	var mats := {}
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		var mesh := (mi as MeshInstance3D).mesh
		if mesh == null:
			continue
		for si in mesh.get_surface_count():
			var mat := (mi as MeshInstance3D).get_surface_override_material(si)
			if mat == null:
				mat = mesh.surface_get_material(si)
			if mat is BaseMaterial3D and not mats.has(mat.get_instance_id()):
				mats[mat.get_instance_id()] = true
				var f := (mat as BaseMaterial3D).texture_filter
				filters[f] = int(filters.get(f, 0)) + 1
	print("S18_MATERIALS unique=", mats.size(), " filters=", filters)
	print("S18_SETTINGS msaa_3d=",
			ProjectSettings.get_setting("rendering/anti_aliasing/quality/msaa_3d", -1),
			" aniso=", ProjectSettings.get_setting(
					"rendering/textures/default_filters/anisotropic_filtering_level", -1),
			" scaling_mode=", ProjectSettings.get_setting(
					"rendering/scaling_3d/mode", -1),
			" scaling_scale=", ProjectSettings.get_setting(
					"rendering/scaling_3d/scale", -1))
	print("S18_OVERLAY scale=", TouchOverlay.get("_scale_3d"),
			" max_fps=", Engine.max_fps)


func _shot(scale: float, msaa: int, tag: String) -> void:
	var inst := await _load_main()
	# Stop animations, jump camera to shell compartment (like s12 table).
	for ap in inst.find_children("*", "AnimationPlayer", true, false):
		(ap as AnimationPlayer).stop()
	for n in inst.find_children("*", "Node", true, false):
		var scr: Script = n.get_script()
		if scr and scr.resource_path.ends_with("CameraManager.gd"):
			var cam := n.get("cam") as Camera3D
			for s in n.get("socketArray"):
				if s.get("socketName") == "shell compartment":
					cam.global_position = s.get("pos")
					cam.global_rotation_degrees = s.get("rot")
					cam.fov = s.get("fov")
					print("S18_CAM shell compartment")
	# Mimic device Mobile: using_gl=false, vignette overlay hidden.
	var ov := inst.find_child("opengl post processing", true, false)
	if ov:
		(ov as CanvasItem).visible = false
	var vb := inst.find_child("viewblcoker", true, false)
	if vb:
		(vb as CanvasItem).visible = false
	TouchOverlay.set_process(false)  # freeze adaptive scale for shot
	var vp_rid := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_scaling_3d_scale(vp_rid, scale)
	RenderingServer.viewport_set_msaa_3d(vp_rid, msaa as RenderingServer.ViewportMSAA)
	print("S18_SHOTCFG scale=", scale, " msaa=", msaa)
	await get_tree().create_timer(1.5).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(_outdir)
	var out := _outdir.path_join("s18-%s.png" % tag)
	print("S18_SHOT ", out, " err=", img.save_png(out), " size=", img.get_size())


func _assert() -> void:
	var fails := 0
	var inst := await _load_main()
	await get_tree().create_timer(0.6).timeout
	# Adaptive scaling unit checks (pure function on TouchOverlay).
	if not TouchOverlay.has_method("adapt_scale"):
		print("S18_FAIL no adapt_scale")
		fails += 1
	else:
		var cases := [
			[0.50, 50.0, "down"], [0.50, 90.0, "up"],
			[0.38, 40.0, "floor"], [0.62, 120.0, "ceil"],
			[0.50, 70.0, "hold"]]
		for c in cases:
			var got: float = TouchOverlay.call("adapt_scale", c[0], c[1])
			var ok := false
			match c[2]:
				"down": ok = got < c[0]
				"up": ok = got > c[0]
				"floor": ok = got >= 0.38
				"ceil": ok = got <= 0.62
				"hold": ok = absf(got - c[0]) < 0.001
			print("S18_ASSERT_SCALE ", c, " got=", got, " ok=", ok)
			if not ok:
				fails += 1
	# Shell materials boosted + distinguishable.
	var live: BaseMaterial3D = load("res://materials/mat_shell live.tres")
	var blank: BaseMaterial3D = load("res://materials/mat_shell blank.tres")
	print("S18_ASSERT_SHELL live=", live.albedo_color, " em=", live.emission,
			" blank=", blank.albedo_color, " em=", blank.emission)
	if not (live.albedo_color.r > 0.8 and live.albedo_color.g < 0.25):
		fails += 1
		print("S18_FAIL live not red")
	if not (blank.albedo_color.b > 0.8 and blank.albedo_color.r < 0.35):
		fails += 1
		print("S18_FAIL blank not blue")
	# Hidden post passes must not copy the backbuffer.
	for n in inst.find_children("*", "BackBufferCopy", true, false):
		var bbc := n as BackBufferCopy
		var quad: Node = bbc.get_child(0) if bbc.get_child_count() > 0 else null
		var vis: bool = (quad as CanvasItem).is_visible_in_tree() \
				if quad is CanvasItem else false
		print("S18_ASSERT_POST ", bbc.get_parent().name, " vis=", vis,
				" copy_mode=", bbc.copy_mode)
		if not vis and bbc.copy_mode != BackBufferCopy.COPY_MODE_DISABLED:
			fails += 1
			print("S18_FAIL hidden post still copying ", bbc.get_path())
	# Env untouched.
	var we := inst.find_child("WorldEnvironment", true, false) as WorldEnvironment
	if we and we.environment:
		var env := we.environment
		print("S18_ASSERT_ENV bright=%.2f contrast=%.2f sat=%.2f"
				% [env.adjustment_brightness, env.adjustment_contrast,
				env.adjustment_saturation])
		if absf(env.adjustment_brightness - 1.49) > 0.03 \
				or absf(env.adjustment_saturation - 0.26) > 0.01:
			fails += 1
			print("S18_FAIL env modified")
	print("S18_ASSERT_DONE fails=", fails)
	get_tree().quit(1 if fails > 0 else 0)


func _shells() -> void:
	# Two capsules with live/blank materials under dim light,
	# authored vs boosted side by side (boost applied by overlay
	# only after scene collect; here apply same values manually
	# for right pair, authored values for left pair).
	var cam := Camera3D.new()
	cam.position = Vector3(0, 0.4, 3.2)
	add_child(cam)
	cam.current = true
	var light := OmniLight3D.new()
	light.position = Vector3(0, 2, 2)
	light.light_energy = 1.2
	add_child(light)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.08, 0.06, 0.05)
	env.adjustment_enabled = true
	env.adjustment_brightness = 1.49
	env.adjustment_contrast = 0.80
	env.adjustment_saturation = 0.26
	we.environment = env
	add_child(we)
	var pairs := [
		[Color(1, 0.28, 0.29), -1.2], [Color(0.29, 0.5, 1), -0.4],
		[Color(1, 0.03, 0.05), 0.4], [Color(0.02, 0.25, 1), 1.2]]
	for i in pairs.size():
		var mi := MeshInstance3D.new()
		var cap := CapsuleMesh.new()
		cap.radius = 0.22
		cap.height = 0.9
		mi.mesh = cap
		var bm := StandardMaterial3D.new()
		bm.albedo_color = pairs[i][0]
		if i >= 2:
			bm.emission_enabled = true
			bm.emission = pairs[i][0]
			bm.emission_energy_multiplier = 0.55
		mi.material_override = bm
		mi.position = Vector3(pairs[i][1], 0, 0)
		add_child(mi)
	await get_tree().create_timer(1.0).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(_outdir)
	var out := _outdir.path_join("s18-shells.png")
	print("S18_SHOT ", out, " err=", img.save_png(out))
