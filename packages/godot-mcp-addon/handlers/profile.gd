@tool
extends "handler.gd"

## Measures the running game. The reading happens in `game/profile.gd`.


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add_task("profile.monitor", _monitor)


func _monitor(p: Dictionary, call: RefCounted) -> Dictionary:
	return await game.request("profile.monitor", p, call, int(p.get("duration_ms", 2000)) + 10_000)
