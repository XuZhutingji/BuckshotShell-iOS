#!/usr/bin/env python3
"""Build a self-made fake game pack for shell self-checks.

Mimics the converted real pack's integration surface without any
original content: scenes/menu.tscn entry, the four autoload scripts,
_shell/project_config.json (custom input actions, audio bus layout,
first-run settings defaults). The fake menu indexes action events
[0]/[1] and reads bus volumes like the real game does, so missing
project-config application shows up as SCRIPT ERRORs.
Usage: make_fake_game_pck.py <output.pck>
"""
import hashlib, json, os, struct, sys

def write_pck(out_path, entries):
    dir_size = 32 + 64 + 4
    for path, blob in entries:
        dir_size += 4 + len(path.encode()) + 16 + 16 + 4
    with open(out_path, 'wb') as f:
        f.write(struct.pack('<4sIIIIIQ', b'GDPC', 2, 4, 3, 0, 0, dir_size))
        f.write(b'\x00' * 64)
        f.write(struct.pack('<I', len(entries)))
        offset = 0
        for path, blob in entries:
            pb = path.encode()
            f.write(struct.pack('<I', len(pb))); f.write(pb)
            f.write(struct.pack('<QQ', offset, len(blob)))
            f.write(hashlib.md5(blob).digest())
            f.write(struct.pack('<I', 0))
            offset += len(blob)
        for path, blob in entries:
            f.write(blob)
        f.write(struct.pack('<I', 0x43504447))

KEY = ('Object(InputEventKey,"resource_local_to_scene":false,'
       '"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,'
       '"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,'
       '"pressed":false,"keycode":%d,"physical_keycode":0,"key_label":0,'
       '"unicode":0,"echo":false,"script":null)')
JOY = ('Object(InputEventJoypadButton,"resource_local_to_scene":false,'
       '"resource_name":"","device":-1,"button_index":%d,'
       '"pressure":0.0,"pressed":false,"script":null)')

ACTIONS = ["ui_accept", "ui_cancel", "ui_left", "ui_right", "ui_up",
           "ui_down", "reset", "exit game", "free look toggle"]

config = {
    "version": 1,
    "input_actions": {
        name: {"deadzone": 0.5,
               "events": [KEY % (65 + i), JOY % i]}
        for i, name in enumerate(ACTIONS)
    },
    "audio_bus_layout": "res://default_bus_layout.tres",
    "settings": {
        "path": "user://fake_options.shell",
        "inputmap_actions": ACTIONS,
        "defaults": {"setting_volume": 1, "setting_language": "EN",
                     "setting_greyscale_death": True},
    },
}

BUS_LAYOUT = """[gd_resource type="AudioBusLayout" format=3]

[resource]
bus/1/name = &"music"
bus/1/solo = false
bus/1/mute = false
bus/1/bypass_fx = false
bus/1/volume_db = 0.0
bus/1/send = &"Master"
bus/2/name = &"music_secondary"
bus/2/solo = false
bus/2/mute = false
bus/2/bypass_fx = false
bus/2/volume_db = 0.0
bus/2/send = &"Master"
bus/3/name = &"interactions"
bus/3/solo = false
bus/3/mute = false
bus/3/bypass_fx = false
bus/3/volume_db = 0.0
bus/3/send = &"Master"
bus/4/name = &"music_resolve"
bus/4/solo = false
bus/4/mute = false
bus/4/bypass_fx = false
bus/4/volume_db = 0.0
bus/4/send = &"Master"
"""

MENU_GD = '''extends Node
# Mimics OptionsManager member-init indexing + GlobalVariables bus reads.
var kb = {
	"reset": InputMap.action_get_events("reset")[0],
	"exit game": InputMap.action_get_events("exit game")[0],
	"free look toggle": InputMap.action_get_events("free look toggle")[0],
}
var pad = {
	"reset": InputMap.action_get_events("reset")[1],
	"ui_accept": InputMap.action_get_events("ui_accept")[1],
}
func _ready():
	var vol3 = AudioServer.get_bus_volume_db(3)
	var vol1 = AudioServer.get_bus_volume_db(1)
	AudioServer.set_bus_volume_db(3, vol3)
	AudioServer.set_bus_mute(1, false)
	var settings_ok = false
	if FileAccess.file_exists("user://fake_options.shell"):
		var f = FileAccess.open("user://fake_options.shell", FileAccess.READ)
		var data = f.get_var()
		settings_ok = data is Dictionary and data.get("setting_volume") == 1 \\
			and data.get("setting_inputmap_keyboard", {}).has("reset") \\
			and data.get("setting_inputmap_controller", {}).has("reset")
	print("FAKE_MENU_READY buses=%d settings_ok=%s kb=%s" % [
		AudioServer.bus_count, settings_ok, kb.keys().size()])
	# S12 probe: fullscreen quad coverage + original env untouched.
	await get_tree().create_timer(0.6).timeout
	var vp := get_viewport().get_visible_rect().size
	var fails := 0
	for path in ["Camera/post processing/opengl post processing/BackBufferCopy/ColorRect",
			"Camera/post processing/posterization test/BackBufferCopy/ColorRect",
			"Camera/dialogue UI/viewblocker parent/viewblcoker"]:
		var cr := get_node(path) as ColorRect
		var r := cr.get_global_rect()
		var ok := r.position.x <= 0.5 and r.position.y <= 0.5 \
				and r.end.x >= vp.x - 0.5 and r.end.y >= vp.y - 0.5
		print("S12_FAKE_RECT ", path, " rect=", r, " vp=", vp, " ok=", ok)
		if not ok:
			fails += 1
	var env := ($WorldEnvironment as WorldEnvironment).environment
	# v15 calibrated main profile 0.98/0.72/0.32
	var env_ok := absf(env.adjustment_brightness - 0.98) < 0.03 \
			and absf(env.adjustment_contrast - 0.72) < 0.01 \
			and absf(env.adjustment_saturation - 0.32) < 0.01
	print("S12_FAKE_ENV bright=%.2f contrast=%.2f sat=%.2f ok=%s" % [
			env.adjustment_brightness, env.adjustment_contrast,
			env.adjustment_saturation, env_ok])
	if not env_ok:
		fails += 1
	print("S12_FAKE_USING_GL ", GlobalVariables.using_gl)
	var assert_line := "S12_FAKE_ASSERT fails=%d" % fails
	print(assert_line)
	# Mirror to load log: simulator workflow polls this file
	# (oslog capture is unreliable/slow); append+flush per line.
	var lf := FileAccess.open("user://加载日志.txt", FileAccess.READ_WRITE)
	if lf:
		lf.seek_end()
		lf.store_line(assert_line)
		lf.flush()
	if "--s0-selftest" in OS.get_cmdline_user_args():
		get_tree().quit(0 if settings_ok and AudioServer.bus_count == 5 \
				and fails == 0 else 1)
'''

MENU_TSCN = '''[gd_scene load_steps=4 format=3 uid="uid://fakemenu00001"]

[ext_resource type="Script" path="res://scenes/menu.gd" id="1"]
[ext_resource type="Script" path="res://scripts/PipelineManager.gd" id="2"]

[sub_resource type="Environment" id="Environment_1"]
background_mode = 1
background_color = Color(0.05, 0.08, 0.05, 1)
tonemap_mode = 3
adjustment_enabled = true
adjustment_brightness = 1.49
adjustment_contrast = 0.8
adjustment_saturation = 0.26

[node name="Menu" type="Node"]
script = ExtResource("1")

[node name="bg" type="ColorRect" parent="."]
anchors_preset = 15
anchor_right = 1.0
anchor_bottom = 1.0
grow_horizontal = 2
grow_vertical = 2
color = Color(0.1, 0.2, 0.1, 1)

[node name="WorldEnvironment" type="WorldEnvironment" parent="."]
environment = SubResource("Environment_1")

[node name="PipelineManager" type="Node" parent="."]
script = ExtResource("2")

[node name="Camera" type="Node3D" parent="."]

[node name="post processing" type="Node" parent="Camera"]

[node name="opengl post processing" type="Control" parent="Camera/post processing"]
offset_right = 40.0
offset_bottom = 40.0

[node name="BackBufferCopy" type="Node2D" parent="Camera/post processing/opengl post processing"]
position = Vector2(482, 270)
scale = Vector2(4.87, 2.75)

[node name="ColorRect" type="ColorRect" parent="Camera/post processing/opengl post processing/BackBufferCopy"]
offset_left = -99.0
offset_top = -98.0
offset_right = 140.0
offset_bottom = 138.0
color = Color(1, 0, 1, 0.35)

[node name="posterization test" type="Control" parent="Camera/post processing"]
offset_right = 40.0
offset_bottom = 40.0

[node name="BackBufferCopy" type="Node2D" parent="Camera/post processing/posterization test"]
position = Vector2(482, 270)
scale = Vector2(4.87, 2.75)

[node name="ColorRect" type="ColorRect" parent="Camera/post processing/posterization test/BackBufferCopy"]
offset_left = -99.0
offset_top = -98.0
offset_right = 140.0
offset_bottom = 139.0
color = Color(0, 1, 1, 0.2)

[node name="dialogue UI" type="Node" parent="Camera"]

[node name="viewblocker parent" type="Control" parent="Camera/dialogue UI"]
anchors_preset = 15
anchor_right = 1.0
anchor_bottom = 1.0
grow_horizontal = 2
grow_vertical = 2

[node name="viewblcoker" type="ColorRect" parent="Camera/dialogue UI/viewblocker parent"]
offset_left = -10.0
offset_top = -3.0
offset_right = 972.0
offset_bottom = 553.0
color = Color(0, 0, 0, 0)
'''

def autoload(name):
    return ('extends Node\nfunc _ready():\n'
            f'\tprint("FAKE_AUTOLOAD_READY {name}")\n').encode()

entries = [
    ("res://scenes/menu.tscn", MENU_TSCN.encode()),
    ("res://scenes/menu.gd", MENU_GD.encode()),
    ("res://_shell/steam_stub.gd", autoload("Steam")),
    ("res://_shell/touch_overlay.gd", autoload("TouchOverlay")),
    ("res://scripts/GlobalVariables.gd",
     b"extends Node\nvar using_gl = false\nfunc _ready():\n\tprint(\"FAKE_AUTOLOAD_READY GlobalVariables\")\n"),
    ("res://scripts/PipelineManager.gd",
     b"extends Node\nfunc _ready():\n\tCheckStatus()\nfunc CheckStatus():\n\tGlobalVariables.using_gl = !is_instance_valid(RenderingServer.get_rendering_device())\n\tprint(\"running openGL: \", GlobalVariables.using_gl)\n"),
    ("res://scripts/Steam.gd", autoload("GlobalSteam")),
    ("res://default_bus_layout.tres", BUS_LAYOUT.encode()),
    ("res://_shell/project_config.json",
     json.dumps(config, indent=1).encode()),
]

if __name__ == '__main__':
    out = sys.argv[1]
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    write_pck(out, entries)
    print(f"fake game pack: {out} entries={len(entries)}")
