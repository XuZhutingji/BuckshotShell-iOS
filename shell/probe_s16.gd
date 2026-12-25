extends Node
## S16 probe: menu buttons unresponsive on device v15.
## Simulate touch tap on Start button, dump topmost controls.

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var pack := args[0] if args.size() > 0 else ""
	get_window().size = Vector2i(1170, 540)
	print("S16_PROBE pack_ok=", ProjectSettings.load_resource_pack(pack, true),
			" vp=", get_viewport().get_visible_rect().size)
	if FileAccess.file_exists("user://import_fix.pck"):
		print("S16_OVERLAY ok=", ProjectSettings.load_resource_pack(
				"user://import_fix.pck", true))
	await get_tree().process_frame
	_setup_autoloads()
	var inst: Node = load("res://scenes/menu.tscn").instantiate()
	add_child(inst)
	await get_tree().create_timer(1.0).timeout
	TouchOverlay.set("_cached_scene", null)
	await get_tree().create_timer(0.8).timeout
	_dump_controls(inst, "intro")
	var mm: Node = null
	for n in inst.find_children("*", "Node", true, false):
		var scr: Script = n.get_script()
		if scr and scr.resource_path.ends_with("MenuManager.gd"):
			mm = n
	print("S16_MENUMGR ", mm, " viewing_intro=",
			mm.get("viewing_intro") if mm else "?",
			" mouseblocker=", mm.get("mouseblocker") if mm else "?")
	if mm:
		mm.call("FinishIntro")
	await get_tree().create_timer(0.5).timeout
	_dump_controls(inst, "after-intro")
	# Find Start button (first ButtonClass parent)
	var start_btn: Control = null
	if mm:
		var buttons: Array = mm.get("buttons")
		if not buttons.is_empty():
			start_btn = buttons[0].get_parent() as Control
			print("S16_START_BTN ", start_btn.get_path(),
					" rect=", start_btn.get_global_rect(),
					" vis=", start_btn.is_visible_in_tree(),
					" filter=", start_btn.mouse_filter,
					" disabled=", start_btn.get("disabled"))
	if start_btn:
		var center := start_btn.get_global_rect().get_center()
		var pressed := [false]
		start_btn.pressed.connect(func() -> void: pressed[0] = true)
		# hover first
		var motion := InputEventMouseMotion.new()
		motion.position = center
		motion.global_position = center
		Input.parse_input_event(motion)
		await get_tree().process_frame
		await get_tree().process_frame
		print("S16_HOVERED ", get_viewport().gui_get_hovered_control())
		if get_viewport().gui_get_hovered_control():
			print("S16_HOVERED_PATH ",
					get_viewport().gui_get_hovered_control().get_path())
		# touch tap like device (emulate mouse from touch is on)
		var touch := InputEventScreenTouch.new()
		touch.index = 0
		touch.position = center
		touch.pressed = true
		Input.parse_input_event(touch)
		await get_tree().create_timer(0.2).timeout
		var touch2 := InputEventScreenTouch.new()
		touch2.index = 0
		touch2.position = center
		touch2.pressed = false
		Input.parse_input_event(touch2)
		await get_tree().create_timer(0.5).timeout
		print("S16_TOUCH_PRESSED_SIGNAL ", pressed[0])
		# plain mouse click
		var mb := InputEventMouseButton.new()
		mb.button_index = MOUSE_BUTTON_LEFT
		mb.position = center
		mb.global_position = center
		mb.pressed = true
		Input.parse_input_event(mb)
		await get_tree().create_timer(0.2).timeout
		var mb2 := InputEventMouseButton.new()
		mb2.button_index = MOUSE_BUTTON_LEFT
		mb2.position = center
		mb2.global_position = center
		mb2.pressed = false
		Input.parse_input_event(mb2)
		await get_tree().create_timer(0.5).timeout
		print("S16_MOUSE_PRESSED_SIGNAL ", pressed[0])
	print("S16_DONE")
	get_tree().quit(0)


func _dump_controls(inst: Node, tag: String) -> void:
	for n in inst.find_children("*", "Control", true, false):
		var c := n as Control
		var r := c.get_global_rect()
		if c.is_visible_in_tree() and r.size.x >= 900 and r.size.y >= 400:
			print("S16_BIG ", tag, " ", c.get_path(), " class=",
					c.get_class(), " rect=", r, " filter=",
					c.mouse_filter, " top_level=", c.top_level,
					" z=", c.z_index, " layer=",
					(c.get_canvas_layer_node().layer
					if c.get_canvas_layer_node() else -99))
	# TouchOverlay mask
	var mask: Control = TouchOverlay.get("_mask")
	if mask:
		print("S16_MASK rect=", mask.get_global_rect(),
				" filter=", mask.mouse_filter, " color=", mask.color)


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
	var trs: Array = cfg.get("translations", [])
	for tp in trs:
		if ResourceLoader.exists(tp):
			TranslationServer.add_translation(load(tp))
	for pair in [["Steam", "res://_shell/steam_stub.gd"],
			["GlobalVariables", "res://scripts/GlobalVariables.gd"],
			["GlobalSteam", "res://scripts/Steam.gd"]]:
		var node := get_tree().root.get_node_or_null(NodePath(pair[0]))
		if node and ResourceLoader.exists(pair[1]):
			node.set_script(load(pair[1]))
			if node.has_method("_ready"):
				node.call("_ready")
	TranslationServer.set_locale("ZHS")
