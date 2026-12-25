@tool
extends "handler.gd"

## Starts and ends the game. The other tools run inside of it, in `game/runtime.gd`.

const _IN_GAME := [
	"list_nodes",
	"inspect_node",
	"evaluate",
	"set_property",
	"call_method",
	"emit_signal",
	"send_input",
	"simulate_sequence",
	"click_ui",
	"navigate",
	"record_inputs",
	"replay_inputs",
	"log_tail",
	"screenshot",
	"set_engine_param",
]
const _START_MS := 15_000


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add_task("runtime.play", _play)
	dispatcher.add_task("runtime.start_headless", _start_headless)
	dispatcher.add_task("runtime.stop", _stop)
	dispatcher.add("runtime.status", _status)
	for name: String in _IN_GAME:
		dispatcher.add_task("runtime." + name, _in_game.bind("runtime." + name))


func _play(p: Dictionary, call: RefCounted) -> Dictionary:
	var scene: String = p.get("scene", "")
	if not scene.is_empty() and scene != "current":
		var file := existing_file(scene, "scene.path_not_found")
		if not file["ok"]:
			return file
		scene = file["path"]
	elif scene.is_empty() and str(ProjectSettings.get_setting("application/run/main_scene", "")).is_empty():
		return fail("project.no_main_scene", "The project has no main scene. Name a scene, or set one with project_set_main_scene.")
	await game.stop(call)
	if scene.is_empty():
		EditorInterface.play_main_scene()
	elif scene == "current":
		EditorInterface.play_current_scene()
	else:
		EditorInterface.play_custom_scene(scene)
	if await game.wait_for_link(_START_MS, call):
		return ok(game.status())
	return fail(
		"runtime.spawn_failed",
		"The game did not report back. Look at the output of the editor, and check that the autoload TerravoltRuntimeBridge is there."
	)


func _start_headless(p: Dictionary, call: RefCounted) -> Dictionary:
	var scene: String = p.get("scene", ProjectSettings.get_setting("application/run/main_scene", ""))
	if scene.is_empty():
		return fail("project.no_main_scene", "The project has no main scene. Name a scene, or set one with project_set_main_scene.")
	var file := existing_file(scene, "scene.path_not_found")
	if not file["ok"]:
		return file
	return await game.start_headless(file["path"], p.get("args", []), int(p.get("timeout_ms", _START_MS)), call)


func _stop(_p: Dictionary, call: RefCounted) -> Dictionary:
	return ok({"stopped": await game.stop(call)})


func _status(_p: Dictionary) -> Dictionary:
	return ok(game.status())


func _in_game(p: Dictionary, call: RefCounted, method: String) -> Dictionary:
	return await game.request(method, p, call, _duration(method, p) + 10_000)


## How long the game is busy with a command that waits, in milliseconds.
static func _duration(method: String, p: Dictionary) -> int:
	var total := int(p.get("timeout_ms", 10_000 if method == "runtime.navigate" else 0)) + int(p.get("wait_after_ms", 0))
	total += p.get("events", []).size() * int(p.get("delay_between_ms", 0))
	for step: Dictionary in p.get("sequence", []):
		total += int(step.get("hold_ms", 100)) + int(p.get("pace_ms", 16))
	return total
