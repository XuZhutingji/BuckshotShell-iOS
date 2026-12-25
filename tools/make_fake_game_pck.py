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
	if "--s0-selftest" in OS.get_cmdline_user_args():
		get_tree().quit(0 if settings_ok and AudioServer.bus_count == 5 else 1)
'''

MENU_TSCN = '''[gd_scene load_steps=2 format=3 uid="uid://fakemenu00001"]

[ext_resource type="Script" path="res://scenes/menu.gd" id="1"]

[node name="Menu" type="Node"]
script = ExtResource("1")
'''

def autoload(name):
    return ('extends Node\nfunc _ready():\n'
            f'\tprint("FAKE_AUTOLOAD_READY {name}")\n').encode()

entries = [
    ("res://scenes/menu.tscn", MENU_TSCN.encode()),
    ("res://scenes/menu.gd", MENU_GD.encode()),
    ("res://_shell/steam_stub.gd", autoload("Steam")),
    ("res://_shell/touch_overlay.gd", autoload("TouchOverlay")),
    ("res://scripts/GlobalVariables.gd", autoload("GlobalVariables")),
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
