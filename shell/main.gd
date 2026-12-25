extends Control
## S0 shell entry point (integrated test build).
## - If user://game.pck exists (iOS: app Documents folder), mount it with
##   ProjectSettings.load_resource_pack() and switch to its entry scene.
##   External pack always takes priority.
## - Otherwise go straight to the bundled self-made test scene, so the
##   user can self-sign, install and immediately see a working screen
##   without manually placing a game.pck.
## Test override: pass user args after `--`, e.g.
##   godot --path shell -- --pck=/abs/path/test.pck --s0-selftest

const DEFAULT_PCK := "user://game.pck"
# Converted real-game pack (see CONVERT-REPORT.md): load_resource_pack
# does NOT apply the pack's project settings, so its autoloads must be
# registered manually, in the pack's own autoload order, before the
# main scene loads (GlobalSteam's _ready expects Steam to exist).
const GAME_MAIN_SCENE := "res://scenes/menu.tscn"
const GAME_AUTOLOADS: Array = [
	["Steam", "res://_shell/steam_stub.gd"],
	["TouchOverlay", "res://_shell/touch_overlay.gd"],
	["GlobalVariables", "res://scripts/GlobalVariables.gd"],
	["GlobalSteam", "res://scripts/Steam.gd"],
]
# Entry scenes tried in order for non-game packs. The S0 test pack
# uses res://s0_test/test_main.tscn so it can never shadow the shell's
# own res://main.tscn.
const ENTRY_CANDIDATES: Array[String] = [
	"res://s0_test/test_main.tscn",
	"res://game_main.tscn",
]

var _status: Label


# Godot's built-in default font has no CJK glyphs (tofu boxes), and
# SystemFont with PingFang SC etc. resolved to an empty path on the
# iOS 26.5 simulator (Codemagic build 6b2cf5e1, 2026-12-24:
# "FreeType: Error loading font: ''", all text invisible). So bundle a
# subset of Noto Sans CJK SC (SIL Open Font License 1.1,
# https://github.com/notofonts/noto-cjk) containing only the glyphs
# used by this UI, as base64 WOFF2 (~20 KB), write it to user:// and
# load it with FontFile.load_dynamic_font(). Regenerate the subset if
# UI strings gain new characters.
const _CJK_FONT_B64_PARTS := [
	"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",
]


func _cjk_font() -> Font:
	var path := "user://cjk_subset.woff2"
	var out := FileAccess.open(path, FileAccess.WRITE)
	if out:
		out.store_buffer(Marshalls.base64_to_raw("".join(_CJK_FONT_B64_PARTS)))
		out.close()
	var font := FontFile.new()
	var err := font.load_dynamic_font(path)
	print("S0_CJK_FONT_LOAD err=%s" % err)
	if err == OK:
		return font
	var sys := SystemFont.new()
	sys.font_names = PackedStringArray(["sans-serif"])
	sys.allow_system_fallback = true
	return sys


func _ready() -> void:
	_build_ui()
	var args := OS.get_cmdline_user_args()
	var pck_path := DEFAULT_PCK
	for arg in args:
		if arg.begins_with("--pck="):
			pck_path = arg.trim_prefix("--pck=")
	if FileAccess.file_exists(pck_path):
		_load_pack(pck_path)
	else:
		print("S0_NO_PCK_BUILTIN_TEST missing=%s" % pck_path)
		# Deferred: _ready runs while the tree is still adding children.
		get_tree().change_scene_to_file.call_deferred(
			"res://builtin_test/test_main.tscn")


func _load_pack(pck_path: String) -> void:
	_set_status("找到外置包，正在加载：%s" % pck_path)
	var ok := ProjectSettings.load_resource_pack(pck_path)
	print("S0_LOAD_RESOURCE_PACK path=%s ok=%s" % [pck_path, ok])
	if not ok:
		_set_status("加载失败：%s 不是有效的 PCK，或 Godot 版本不匹配。" % pck_path)
		if "--s0-selftest" in OS.get_cmdline_user_args():
			get_tree().quit(1)
		return
	if ResourceLoader.exists(GAME_MAIN_SCENE):
		print("S3_GAME_PACK_DETECTED main_scene=%s" % GAME_MAIN_SCENE)
		# Deferred: during _ready the root is busy setting up children
		# and add_child() on it fails.
		_enter_game.call_deferred()
		return
	for entry in ENTRY_CANDIDATES:
		if ResourceLoader.exists(entry):
			print("S0_ENTRY_SCENE %s" % entry)
			# Deferred: _ready runs while the tree is still adding children.
			get_tree().change_scene_to_file.call_deferred(entry)
			return
	_set_status("包已挂载，但没找到入口场景（试过：%s）。" % ", ".join(ENTRY_CANDIDATES))
	if "--s0-selftest" in OS.get_cmdline_user_args():
		get_tree().quit(1)


func _apply_project_config() -> void:
	# load_resource_pack() does not apply the pack's project settings:
	# custom InputMap actions, the audio bus layout and first-run
	# settings defaults must be applied by hand, before the pack's
	# autoloads run (GlobalVariables._ready reads bus volumes, and
	# OptionsManager indexes action events [0]/[1] at instantiation).
	# The converter ships them as res://_shell/project_config.json.
	var path := "res://_shell/project_config.json"
	if not FileAccess.file_exists(path):
		print("S3_PROJECT_CONFIG_MISSING path=%s" % path)
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		print("S3_PROJECT_CONFIG_BAD path=%s" % path)
		return
	var config: Dictionary = parsed
	var actions: Dictionary = config.get("input_actions", {})
	for action_name in actions:
		var spec: Dictionary = actions[action_name]
		if not InputMap.has_action(action_name):
			InputMap.add_action(action_name)
		InputMap.action_erase_events(action_name)
		InputMap.action_set_deadzone(action_name,
			float(spec.get("deadzone", 0.5)))
		for event_str in spec.get("events", []):
			var event: Variant = str_to_var(event_str)
			if event is InputEvent:
				InputMap.action_add_event(action_name, event)
	var bus_layout_path: String = config.get("audio_bus_layout", "")
	if bus_layout_path != "" and ResourceLoader.exists(bus_layout_path):
		var layout: Resource = load(bus_layout_path)
		if layout is AudioBusLayout:
			AudioServer.set_bus_layout(layout)
	var settings_state := "none"
	var settings: Dictionary = config.get("settings", {})
	var settings_path: String = settings.get("path", "")
	if settings_path != "":
		if FileAccess.file_exists(settings_path):
			settings_state = "existing"
		else:
			# First run: seed the game's settings file with defaults
			# so LoadSettings() never sees Nil values. Inputmap
			# entries mirror OptionsManager: [0]=keyboard,
			# [1]=controller, stored as var_to_str strings.
			var data: Dictionary = settings.get("defaults", {}).duplicate()
			var keyboard := {}
			var controller := {}
			for action_name in settings.get("inputmap_actions", []):
				var events := InputMap.action_get_events(action_name)
				if events.size() > 0:
					keyboard[action_name] = var_to_str(events[0])
				if events.size() > 1:
					controller[action_name] = var_to_str(events[1])
			data["setting_inputmap_keyboard"] = keyboard
			data["setting_inputmap_controller"] = controller
			var file := FileAccess.open(settings_path, FileAccess.WRITE)
			if file:
				file.store_var(data)
				file.close()
				settings_state = "seeded"
	print("S3_PROJECT_CONFIG_APPLIED actions=%d buses=%d settings=%s" % [
		actions.size(), AudioServer.bus_count, settings_state])


func _enter_game() -> void:
	_apply_project_config()
	if not _register_game_autoloads():
		_set_status("游戏包 autoload 注册失败，详见日志。")
		if "--s0-selftest" in OS.get_cmdline_user_args():
			get_tree().quit(1)
		return
	print("S3_ENTRY_SCENE %s" % GAME_MAIN_SCENE)
	get_tree().change_scene_to_file(GAME_MAIN_SCENE)


func _register_game_autoloads() -> bool:
	# The four names are declared as placeholder autoloads in the
	# shell's project.godot: GDScript resolves autoload identifiers
	# from that startup list only (runtime ProjectSettings entries and
	# Engine.register_singleton() do NOT make pack scripts compile --
	# verified with a fake pack, 2026-12-25). So swap each placeholder
	# node's script for the pack's real one, in pack autoload order,
	# and call _ready manually (set_script does not re-fire it).
	var root := get_tree().root
	for pair in GAME_AUTOLOADS:
		var autoload_name: String = pair[0]
		var path: String = pair[1]
		var node := root.get_node_or_null(NodePath(autoload_name))
		if node == null:
			push_error("S3_AUTOLOAD_NO_PLACEHOLDER name=%s" % autoload_name)
			print("S3_AUTOLOAD_NO_PLACEHOLDER name=%s" % autoload_name)
			return false
		if not ResourceLoader.exists(path):
			push_error("S3_AUTOLOAD_MISSING name=%s path=%s" % [autoload_name, path])
			print("S3_AUTOLOAD_MISSING name=%s path=%s" % [autoload_name, path])
			return false
		var script: Resource = load(path)
		if not (script is GDScript):
			push_error("S3_AUTOLOAD_BAD name=%s path=%s" % [autoload_name, path])
			print("S3_AUTOLOAD_BAD name=%s path=%s" % [autoload_name, path])
			return false
		node.set_script(script)
		print("S3_AUTOLOAD_REGISTERED name=%s path=%s" % [autoload_name, path])
		if node.has_method("_ready"):
			node.call("_ready")
	return true


func _show_import_help(pck_path: String) -> void:
	_set_status(
		"还没找到游戏包（%s）。\n\n"
		% pck_path
		+ "把转换好的 game.pck 放进本 App 的 Documents 文件夹：\n"
		+ "1. iPhone「文件」App → 我的 iPhone → BuckshotShell，放入 game.pck\n"
		+ "2. 或电脑访达 / iTunes 文件共享 → BuckshotShell，拖入 game.pck\n"
		+ "3. 完全退出本 App 后重新打开\n\n"
		+ "S0 阶段只验证外置 PCK 加载；游戏文件必须来自你自己的 Steam 正版。"
	)
	print("S0_IMPORT_HELP_SHOWN missing=%s" % pck_path)


func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.07, 0.06)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	# 17 Pro Max landscape safe area: left/right 62, bottom 20, top 20.
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 62)
	margin.add_theme_constant_override("margin_right", 62)
	margin.add_theme_constant_override("margin_top", 20)
	margin.add_theme_constant_override("margin_bottom", 20)
	add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 16)
	margin.add_child(vbox)

	var font := _cjk_font()

	var title := Label.new()
	title.text = "BuckshotShell · S0 外置 PCK 小样"
	title.add_theme_font_override("font", font)
	title.add_theme_font_size_override("font_size", 36)
	vbox.add_child(title)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_override("font", font)
	_status.add_theme_font_size_override("font_size", 22)
	_status.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(_status)

	var retry := Button.new()
	retry.text = "重新检查 game.pck"
	retry.add_theme_font_override("font", font)
	retry.custom_minimum_size = Vector2(280, 56)
	retry.pressed.connect(func() -> void: get_tree().reload_current_scene())
	vbox.add_child(retry)


func _set_status(text: String) -> void:
	if _status:
		_status.text = text
