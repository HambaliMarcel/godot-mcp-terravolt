@tool
extends RefCounted

## The scene the tools work on, and how the rest of Godot hears about changes. `editor_workspace.gd`
## works with the scene that is open in the editor, `headless_workspace.gd` with a scene file.

const Errors := preload("../errors.gd")
const Files := preload("files.gd")
const SceneEdit := preload("scene_edit.gd")


func is_editor() -> bool:
	return false


## The root of the open scene, or null when no scene is open.
func root() -> Node:
	return null


func scene_path() -> String:
	return ""


func open_scenes() -> PackedStringArray:
	return []


## Make the scene at `path` the open one.
func open(_path: String) -> Dictionary:
	return {}


## Save the open scene, under a new path when one is given.
func save(_path: String = "") -> Dictionary:
	return {}


func has_unsaved_changes() -> bool:
	return false


## Close the open scene. Unsaved changes are lost.
func close() -> Dictionary:
	return {}


## The file of the open scene was moved to `path`. Only headless Godot has to be told.
func scene_moved(_path: String) -> void:
	pass


## Read the open scene from its file again. Unsaved changes are lost.
func reload() -> void:
	pass


## Start a change to the open scene. See `scene_edit.gd`.
func edit(title: String) -> SceneEdit:
	return SceneEdit.new(title, root(), null)


## Called after a request that worked, and after one that failed.
func keep_changes() -> Dictionary:
	return {"ok": true}


func discard_changes() -> void:
	pass


## Tell Godot that files were written, moved or deleted.
func files_changed(paths: PackedStringArray) -> void:
	for path in paths:
		_refresh(path)


## Tell Godot that scripts can use other autoloads or classes than before.
func names_changed() -> void:
	pass


## Write a text file, such as a script, and have Godot read it again.
func write_text(path: String, text: String) -> Dictionary:
	var written := Files.write(path, text)
	if written["ok"]:
		files_changed([path])
	return written


## Import new and changed assets and wait for it. With `paths` those are imported again even when they
## did not change.
func import_files(_paths: PackedStringArray = []) -> Dictionary:
	return {"ok": true}


## Files that are already loaded keep their old content until they are read again.
static func _refresh(path: String) -> void:
	if not ResourceLoader.has_cached(path) or not Files.exists(path):
		return
	var resource := load(path)
	if resource is GDScript:
		var source := FileAccess.get_file_as_string(path)
		if resource.source_code != source:
			resource.source_code = source
			resource.reload(true)
	elif not Files.exists(path + ".import"):
		ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
