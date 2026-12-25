@tool
extends RefCounted

## Writes one JSON line per event to a log file, and keeps the last ones in memory for `log.tail`.

const LEVELS := ["debug", "info", "warn", "error"]
const FILE_PATH := "user://mcp_log.txt"

const _KEEP := 500
const _MAX_FILE_BYTES := 5 * 1024 * 1024

var level := "info"

var _recent: Array[Dictionary] = []
var _file: FileAccess


## Without `to_file` the lines are only kept in memory.
func _init(to_file: bool) -> void:
	if not to_file:
		return
	if FileAccess.file_exists(FILE_PATH) and FileAccess.get_size(FILE_PATH) > _MAX_FILE_BYTES:
		DirAccess.rename_absolute(FILE_PATH, FILE_PATH.replace(".txt", ".old.txt"))
	var mode := FileAccess.READ_WRITE if FileAccess.file_exists(FILE_PATH) else FileAccess.WRITE
	_file = FileAccess.open(FILE_PATH, mode)
	if _file == null:
		push_warning("Terravolt MCP can't write %s." % FILE_PATH)
		return
	_file.seek_end()


func debug(event: String, fields: Dictionary = {}) -> void:
	_write("debug", event, fields)


func info(event: String, fields: Dictionary = {}) -> void:
	_write("info", event, fields)


func warn(event: String, fields: Dictionary = {}) -> void:
	_write("warn", event, fields)


func error(event: String, fields: Dictionary = {}) -> void:
	_write("error", event, fields)


## The last `count` records of `min_level` or worse, oldest first.
func tail(count: int, min_level: String = "debug") -> Array[Dictionary]:
	var rank := LEVELS.find(min_level)
	var records := _recent.filter(func(r: Dictionary) -> bool: return LEVELS.find(r["level"]) >= rank)
	return records.slice(-count)


func _write(record_level: String, event: String, fields: Dictionary) -> void:
	if LEVELS.find(record_level) < LEVELS.find(level):
		return
	var record := {
		"ts": Time.get_datetime_string_from_system(true) + "Z",
		"level": record_level,
		"event": event,
	}
	record.merge(fields)
	_recent.append(record)
	if _recent.size() > _KEEP:
		_recent.pop_front()
	if _file != null:
		_file.store_line(JSON.stringify(record))
		_file.flush()
