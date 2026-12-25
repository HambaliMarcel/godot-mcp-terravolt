extends Node
## Autoload: saves and loads the game in numbered slots, as JSON files in user://saves.
##   SaveGame.save_slot(1, {"level": 3, "coins": 25})
##   var data := SaveGame.load_slot(1)
## JSON has only one kind of number, so numbers load as float. Use int(data["coins"]).

signal saved(slot: int)

const SLOT_COUNT := 3
## Raise this when the data changes shape, and convert old saves in _upgrade().
const VERSION := 1
const FOLDER := "user://saves"

## Why the last load or save did not work.
var last_error := ""


func slot_path(slot: int) -> String:
	return "%s/slot_%d.json" % [FOLDER, slot]


func has_slot(slot: int) -> bool:
	return FileAccess.file_exists(slot_path(slot))


## The file is there, but it can't be read as a save.
func is_damaged(slot: int) -> bool:
	return has_slot(slot) and _read(slot).is_empty()


## A file that is damaged, or from a newer version of the game, is kept: the save fails with
## ERR_FILE_CORRUPT. With replace_damaged it is renamed to .damaged and the new save is written.
func save_slot(slot: int, data: Dictionary, replace_damaged: bool = false) -> Error:
	if slot < 1 or slot > SLOT_COUNT:
		last_error = "There are the slots 1 to %d." % SLOT_COUNT
		return ERR_PARAMETER_RANGE_ERROR
	var path := slot_path(slot)
	if is_damaged(slot):
		if not replace_damaged:
			return ERR_FILE_CORRUPT
		var kept := DirAccess.rename_absolute(path, path + ".damaged")
		if kept != OK:
			return kept
	DirAccess.make_dir_recursive_absolute(FOLDER)
	# Written to a second file first, so that a crash can't leave half a save.
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		last_error = "The save could not be written: %s" % error_string(FileAccess.get_open_error())
		return FileAccess.get_open_error()
	var written := file.store_string(JSON.stringify({"version": VERSION, "data": data}, "\t"))
	file.close()
	if not written:
		last_error = "The save could not be written."
		return ERR_FILE_CANT_WRITE
	var error := DirAccess.rename_absolute(path + ".tmp", path)
	if error == OK:
		saved.emit(slot)
	return error


## The saved data, or an empty Dictionary when there is none or it can't be read (see last_error).
func load_slot(slot: int) -> Dictionary:
	if not has_slot(slot):
		last_error = "Slot %d is empty." % slot
		return {}
	var save := _read(slot)
	if save.is_empty():
		push_warning(last_error)
		return {}
	return _upgrade(save["data"], int(save["version"]))


func delete_slot(slot: int) -> Error:
	return DirAccess.remove_absolute(slot_path(slot)) if has_slot(slot) else OK


func _read(slot: int) -> Dictionary:
	# A JSON object reports a broken file without printing an error.
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(slot_path(slot))) != OK:
		last_error = "Slot %d is damaged: %s" % [slot, json.get_error_message()]
		return {}
	var save: Variant = json.data
	if not save is Dictionary or not save.get("data") is Dictionary or not save.get("version") is float:
		last_error = "Slot %d is damaged: it is not a save of this game." % slot
		return {}
	if int(save["version"]) > VERSION:
		last_error = "Slot %d was saved by a newer version of the game." % slot
		return {}
	return save


## Change data of an older version into the current shape.
func _upgrade(data: Dictionary, _from_version: int) -> Dictionary:
	return data
