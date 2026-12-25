extends CanvasLayer
## Placeholder for the game pack's TouchOverlay autoload (the real touch
## layer ships inside the converted pack at res://_shell/touch_overlay.gd,
## also a CanvasLayer). Declared in project.godot so GDScript can resolve
## the identifier in pack scripts compiled after load_resource_pack();
## main.gd swaps in the pack's script before entering the game.
var is_shell_placeholder := true
