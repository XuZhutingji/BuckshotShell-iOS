extends Node
## S11 self-test probe (no game content): run headless with the
## user's converted pack path as user arg. Asserts menu centering,
## fullscreen mask, color params, blood/shooting-text transparency
## sync. Mode "death" exercises unload-first scene change
## probe->death->main (death _ready redirects); checked via logs.

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var pack := args[0] if args.size() > 0 else ""
	var mode := args[1] if args.size() > 1 else "assert"
	get_window().size = Vector2i(1170, 540)
	print("S11_PROBE pack_ok=", ProjectSettings.load_resource_pack(pack, true),
			" mode=", mode)
	await get_tree().process_frame
	if mode == "death":
		TouchOverlay.change_scene_deferred("res://scenes/death.tscn")
		return
	var fails := 0
	# --- menu centering + mask ---
	var menu: Node = load("res://scenes/menu.tscn").instantiate()
	add_child(menu)
	await get_tree().create_timer(0.6).timeout
	var btn := menu.find_child("button_start", true, false) as Control
	var center_x := btn.get_global_rect().get_center().x if btn else -1.0
	var vp_w := get_viewport().get_visible_rect().size.x
	print("S11_ASSERT menu_center_x=%.1f vp_w=%.1f" % [center_x, vp_w])
	if absf(center_x - vp_w * 0.5) > 6.0:
		fails += 1
		print("S11_FAIL menu not centered")
	var mask := TouchOverlay.get("_mask") as ColorRect
	var vb := TouchOverlay.get("_viewblocker") as ColorRect
	if vb:
		vb.visible = true
		vb.color = Color(0, 0, 0, 1)
	await get_tree().process_frame
	await get_tree().process_frame
	print("S11_ASSERT mask_rect=", mask.get_global_rect(),
			" mask_color=", mask.color)
	if mask.get_global_rect().size.x < vp_w - 1.0 or mask.color.a < 0.99:
		fails += 1
		print("S11_FAIL mask does not cover")
	menu.queue_free()
	await get_tree().process_frame
	# --- main: color, blood, shooting text ---
	var main: Node = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(0.6).timeout
	# v12: env must stay at authored original values (main
	# 1.49/0.80/0.26); shell no longer compensates color.
	var we := main.find_child("WorldEnvironment", true, false) \
			as WorldEnvironment
	if we and we.environment:
		var env := we.environment
		print("S11_ASSERT env bright=%.2f contrast=%.2f sat=%.2f" % [
				env.adjustment_brightness, env.adjustment_contrast,
				env.adjustment_saturation])
		if absf(env.adjustment_brightness - 1.49) > 0.01 \
				or absf(env.adjustment_saturation - 0.26) > 0.01:
			fails += 1
			print("S11_FAIL env not original")
	var blood := main.find_child("blood splatter plane", true, false) \
			as GeometryInstance3D
	var text_you := main.find_child("text you", true, false) \
			as GeometryInstance3D
	for node in [blood, text_you]:
		if node == null:
			fails += 1
			print("S11_FAIL missing node")
			continue
		node.transparency = 1.0
		await get_tree().process_frame
		await get_tree().process_frame
		var hidden_ok: bool = not node.visible
		node.transparency = 0.0
		await get_tree().process_frame
		await get_tree().process_frame
		print("S11_ASSERT ", node.name, " hidden_at_1=", hidden_ok,
				" visible_at_0=", node.visible)
		if not hidden_ok or not node.visible:
			fails += 1
			print("S11_FAIL transparency sync ", node.name)
	print("S11_PROBE_DONE fails=", fails)
	get_tree().quit(1 if fails > 0 else 0)
