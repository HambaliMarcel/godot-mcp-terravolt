@tool
extends Logger

## Collects what Godot prints, so that its errors can be part of an answer.

const _KEEP := 2000

## Godot also logs from other threads.
var _mutex := Mutex.new()
var _entries: Array[Dictionary] = []
var _count := 0


## A number that stands for now. `since(position())` holds what comes after it.
func position() -> int:
	return _count


## The entries after `position`: `{"position", "time", "level", "message", "file", "line"}`.
func since(from: int) -> Array[Dictionary]:
	_mutex.lock()
	var found := _entries.slice(maxi(0, _entries.size() - (_count - from)))
	_mutex.unlock()
	return found


## The last `count` entries of `min_level` (info, warning or error) or worse, oldest first.
func tail(count: int, min_level: String = "info", from: int = 0) -> Array[Dictionary]:
	var levels := ["info", "warning", "error"]
	var rank := levels.find(min_level)
	var found := since(from).filter(func(e: Dictionary) -> bool: return levels.find(e["level"]) >= rank)
	return found.slice(-count)


## The errors after `from`, one per line.
func errors_since(from: int) -> String:
	var lines := PackedStringArray()
	for entry in since(from):
		if entry["level"] == "error":
			var place := " (%s:%d)" % [entry["file"], entry["line"]] if entry.has("file") else ""
			lines.append(entry["message"] + place)
	return "\n".join(lines)


func _log_message(message: String, error: bool) -> void:
	_add({"level": "error" if error else "info", "message": message.strip_edges(false, true)})


func _log_error(
	_function: String,
	file: String,
	line: int,
	code: String,
	rationale: String,
	_editor_notify: bool,
	error_type: int,
	_script_backtraces: Array[ScriptBacktrace]
) -> void:
	_add(
		{
			"level": "warning" if error_type == ERROR_TYPE_WARNING else "error",
			"message": code if rationale.is_empty() else rationale,
			"file": file,
			"line": line,
		}
	)


func _add(entry: Dictionary) -> void:
	_mutex.lock()
	_count += 1
	entry["position"] = _count
	entry["time"] = Time.get_datetime_string_from_system(true) + "Z"
	_entries.append(entry)
	if _entries.size() > _KEEP:
		_entries.pop_front()
	_mutex.unlock()
