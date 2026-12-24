extends Control
## Self-made S0 test scene living inside the external PCK.
## Proves: pack mounted, scene switched, UI interaction, user:// write.

var _count := 0
var _count_label: Label
var _log_label: Label


# Godot's built-in default font has no CJK glyphs (tofu boxes on iOS,
# Codemagic simulator build 6b2ceec1). Use the platform system font.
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
	_log("S0_TEST_SCENE_READY")
	if "--s0-selftest" in OS.get_cmdline_user_args():
		# Headless stand-in for real taps: drive the same handler the
		# button uses, then quit with a checkable marker. Real-device
		# touch remains unverified until run on the iPhone.
		for i in 3:
			_on_button_pressed()
		_log("S0_BUTTON_COUNT=%d" % _count)
		get_tree().quit(0 if _count == 3 else 1)


func _on_button_pressed() -> void:
	_count += 1
	_count_label.text = "已点击：%d 次" % _count
	_log("S0_BUTTON_PRESSED count=%d" % _count)


func _log(line: String) -> void:
	print(line)
	if _log_label:
		_log_label.text += line + "\n"
	var f := FileAccess.open("user://s0_test_log.txt", FileAccess.READ_WRITE)
	if f == null:
		f = FileAccess.open("user://s0_test_log.txt", FileAccess.WRITE)
	if f:
		f.seek_end()
		f.store_line(line)
		f.close()


func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.08, 0.1, 0.16)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 62)
	margin.add_theme_constant_override("margin_right", 62)
	margin.add_theme_constant_override("margin_top", 20)
	margin.add_theme_constant_override("margin_bottom", 20)
	add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 14)
	margin.add_child(vbox)

	var font := _cjk_font()

	var title := Label.new()
	title.text = "外置 PCK 加载成功！"
	title.add_theme_font_override("font", font)
	title.add_theme_font_size_override("font_size", 48)
	vbox.add_child(title)

	var sub := Label.new()
	sub.text = "这是自制测试场景，来自 Documents 里的 game.pck，不是原版游戏。"
	sub.add_theme_font_override("font", font)
	sub.add_theme_font_size_override("font_size", 22)
	vbox.add_child(sub)

	_count_label = Label.new()
	_count_label.text = "已点击：0 次"
	_count_label.add_theme_font_override("font", font)
	_count_label.add_theme_font_size_override("font_size", 28)
	vbox.add_child(_count_label)

	var button := Button.new()
	button.text = "点我计数"
	button.custom_minimum_size = Vector2(320, 64)
	button.add_theme_font_override("font", font)
	button.add_theme_font_size_override("font_size", 28)
	button.pressed.connect(_on_button_pressed)
	vbox.add_child(button)

	_log_label = Label.new()
	_log_label.add_theme_font_override("font", font)
	_log_label.add_theme_font_size_override("font_size", 18)
	_log_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(_log_label)
