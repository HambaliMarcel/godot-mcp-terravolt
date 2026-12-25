extends "command.gd"

## Reads the performance monitors of Godot while the game runs.

const _MONITORS := {
	"fps": Performance.TIME_FPS,
	"process_time_sec": Performance.TIME_PROCESS,
	"physics_time_sec": Performance.TIME_PHYSICS_PROCESS,
	"navigation_time_sec": Performance.TIME_NAVIGATION_PROCESS,
	"static_memory_bytes": Performance.MEMORY_STATIC,
	"video_memory_bytes": Performance.RENDER_VIDEO_MEM_USED,
	"texture_memory_bytes": Performance.RENDER_TEXTURE_MEM_USED,
	"buffer_memory_bytes": Performance.RENDER_BUFFER_MEM_USED,
	"objects": Performance.OBJECT_COUNT,
	"resources": Performance.OBJECT_RESOURCE_COUNT,
	"nodes": Performance.OBJECT_NODE_COUNT,
	"orphan_nodes": Performance.OBJECT_ORPHAN_NODE_COUNT,
	"draw_calls": Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME,
	"rendered_objects": Performance.RENDER_TOTAL_OBJECTS_IN_FRAME,
	"rendered_primitives": Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME,
	"physics_2d_active_objects": Performance.PHYSICS_2D_ACTIVE_OBJECTS,
	"physics_2d_collision_pairs": Performance.PHYSICS_2D_COLLISION_PAIRS,
	"physics_3d_active_objects": Performance.PHYSICS_3D_ACTIVE_OBJECTS,
	"physics_3d_collision_pairs": Performance.PHYSICS_3D_COLLISION_PAIRS,
	"audio_latency_sec": Performance.AUDIO_OUTPUT_LATENCY,
}
const _DEFAULT := [
	"fps", "process_time_sec", "physics_time_sec", "draw_calls", "static_memory_bytes", "video_memory_bytes",
	"nodes", "orphan_nodes",
]
## These stay at zero when nothing is drawn.
const _RENDERING := [
	"video_memory_bytes", "texture_memory_bytes", "buffer_memory_bytes", "draw_calls", "rendered_objects",
	"rendered_primitives",
]


func do_monitor(p: Dictionary) -> Dictionary:
	var names: Array = p.get("monitors", _DEFAULT)
	var custom := Performance.get_custom_monitor_names()
	var headless := DisplayServer.get_name() == "headless"
	var read: Array[String] = []
	var left_out: Array[String] = []
	for name: String in names:
		if not _MONITORS.has(name) and not StringName(name) in custom:
			var known := ", ".join(_MONITORS.keys() + Array(custom))
			return fail("profile.monitor_unknown", "There is no monitor %s. There are: %s." % [name, known])
		if headless and name in _RENDERING:
			left_out.append(name)
		else:
			read.append(name)
	if read.is_empty():
		return fail("profile.no_rendering", "A headless game draws nothing, so these monitors mean nothing there.")

	var samples := int(p.get("samples", 30))
	var pause := float(p.get("duration_ms", 2000)) / samples
	var values := {}
	var started := Time.get_ticks_msec()
	for i in samples:
		await wait(pause)
		for name in read:
			var value: Variant = (
				Performance.get_monitor(_MONITORS[name]) if _MONITORS.has(name)
				else Performance.get_custom_monitor(name)
			)
			if not typeof(value) in [TYPE_INT, TYPE_FLOAT]:
				return fail("profile.monitor_failed", "The monitor %s does not give a number." % name)
			values.get_or_add(name, []).append(float(value))
	var monitors := {}
	for name: String in values:
		var list: Array = values[name]
		var total: float = list.reduce(func(sum: float, v: float) -> float: return sum + v, 0.0)
		monitors[name] = {"min": list.min(), "avg": total / list.size(), "max": list.max()}
	var out := {"duration_ms": Time.get_ticks_msec() - started, "samples": samples, "monitors": monitors}
	if not left_out.is_empty():
		out["left_out"] = left_out
		out["note"] = "A headless game draws nothing: the rendering monitors are left out."
	return ok(out)
