extends Node
## Placeholder for the game pack's Steam autoload (the real stub ships
## inside the converted pack at res://_shell/steam_stub.gd). Declared in
## project.godot so GDScript can resolve the identifier in pack scripts
## compiled after load_resource_pack(); main.gd swaps in the pack's
## script before entering the game. No Steam, no multiplayer here.
var is_shell_placeholder := true
