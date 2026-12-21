extends Node
## S0 placeholder only. S2 design: register an object named "Steam" via
## Engine.register_singleton() BEFORE loading the game pack, exposing the
## subset of GodotSteam API the game calls (achievements, lobby, P2P...)
## as no-ops / local implementations. Not implemented yet; do not claim
## Steam or multiplayer works.
var is_stub := true

func _ready() -> void:
	print("S0_STEAM_STUB_READY (placeholder, no Steam, no multiplayer)")
