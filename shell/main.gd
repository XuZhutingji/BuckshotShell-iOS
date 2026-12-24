extends Control
## S0 shell entry point.
## - If user://game.pck exists (iOS: app Documents folder), mount it with
##   ProjectSettings.load_resource_pack() and switch to its entry scene.
## - Otherwise show Chinese import instructions inside the 956x440 safe area.
## Test override: pass user args after `--`, e.g.
##   godot --path shell -- --pck=/abs/path/test.pck --s0-selftest

const DEFAULT_PCK := "user://game.pck"
# Entry scenes tried in order after mounting the pack. The S0 test pack
# uses res://s0_test/test_main.tscn so it can never shadow the shell's
# own res://main.tscn. A converted real game will need its own entry
# handling in S3 (its project settings/autoloads are NOT applied by
# load_resource_pack automatically).
const ENTRY_CANDIDATES: Array[String] = [
	"res://s0_test/test_main.tscn",
	"res://game_main.tscn",
]

var _status: Label


# Godot's built-in default font has no CJK glyphs: on iOS the Chinese
# import help rendered as tofu boxes (Codemagic simulator build
# 6b2ceec1, 2026-12-24). Use the platform system font instead;
# SystemFont is implemented on iOS/macOS/Windows/Linux.
func _cjk_font() -> SystemFont:
	var font := SystemFont.new()
	font.font_names = PackedStringArray([
		"PingFang SC", "Hiragino Sans GB", "STHeiti",
		"Microsoft YaHei", "Noto Sans CJK SC",
	])
	font.allow_system_fallback = true
	return font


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
		_show_import_help(pck_path)
		if "--s0-selftest" in args:
			print("S0_NO_PCK_UI_READY")
			get_tree().quit(0)


func _load_pack(pck_path: String) -> void:
	_set_status("找到外置包，正在加载：%s" % pck_path)
	var ok := ProjectSettings.load_resource_pack(pck_path)
	print("S0_LOAD_RESOURCE_PACK path=%s ok=%s" % [pck_path, ok])
	if not ok:
		_set_status("加载失败：%s 不是有效的 PCK，或 Godot 版本不匹配。" % pck_path)
		if "--s0-selftest" in OS.get_cmdline_user_args():
			get_tree().quit(1)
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
