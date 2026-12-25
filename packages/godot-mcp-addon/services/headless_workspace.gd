extends "workspace.gd"

## A scene file that is held in memory while there is no editor. Each request that changes the scene
## also saves it, and a scene that changed on disk is read again first.

const Nodes := preload("nodes.gd")
const Source := preload("source.gd")

const _CLASS_LIST := "res://.godot/global_script_class_cache.cfg"

## Godot reads the names of autoloads and classes when it starts, and scripts that use a new one don't
## compile before that. The MCP server starts Godot again when this is set.
var restart_needed := false

var _path := ""
var _root: Node
var _dirty := false
var _fresh := false
var _read_at := {}
var _scripts := {}


## `scene` is the open scene at first. Without it that is the main scene of the project.
func _init(scene: String) -> void:
	var path := scene if not scene.is_empty() else str(ProjectSettings.get_setting("application/run/main_scene", ""))
	if path.begins_with("uid://"):
		path = ResourceUID.uid_to_path(path)
	if Files.exists(path):
		_path = path
	# A project that Godot never opened has no list of its classes, and none of its assets are imported.
	restart_needed = not Files.exists(_CLASS_LIST)


func root() -> Node:
	if not _fresh and not _path.is_empty():
		_fresh = true
		if _root == null or _changed_on_disk():
			_read()
	return _root


func scene_path() -> String:
	return _path


func open_scenes() -> PackedStringArray:
	return [] if _path.is_empty() else [_path]


func open(path: String) -> Dictionary:
	if path == _path and root() != null:
		return {"ok": true}
	var previous := _path
	_path = path
	_read()
	if _root == null:
		_path = previous
		_fresh = false
		return Errors.fail("scene.open_failed", "Godot could not load the scene.", {"path": path})
	return {"ok": true}


func save(path: String = "") -> Dictionary:
	if root() == null:
		return Errors.fail("editor.no_active_scene", "No scene is open. Open one with scene_open.")
	var lost := _not_loaded()
	if not lost.is_empty():
		var hint := "Godot could not load %s. Saving the scene now would take that out of it, so fix the file first."
		return Errors.fail("scene.file_not_loaded", hint % ", ".join(lost), {"files": lost})
	if not path.is_empty() and path != _path:
		_path = path
		_root.scene_file_path = path
	# Other scenes may use the loaded copy, so that one is updated.
	var scene: PackedScene = load(_path) if ResourceLoader.has_cached(_path) else PackedScene.new()
	var error := scene.pack(_root)
	if error != OK:
		return Errors.fail("scene.save_failed", "Godot could not pack the scene: %s." % error_string(error), {"path": _path})
	var saved := Files.save_resource(scene, _path)
	if saved["ok"]:
		_dirty = false
		_note_times()
	return saved


func close() -> Dictionary:
	if _path.is_empty():
		return Errors.fail("editor.no_active_scene", "No scene is open.")
	_path = ""
	_drop()
	return {"ok": true}


func scene_moved(path: String) -> void:
	_drop()
	_path = path
	_fresh = false


func reload() -> void:
	_read()


func edit(title: String) -> SceneEdit:
	_dirty = true
	return super(title)


func keep_changes() -> Dictionary:
	var saved := save() if _dirty else {"ok": true}
	if not saved["ok"]:
		_drop()
	_fresh = false
	return saved


func discard_changes() -> void:
	_fresh = false
	_drop()


func names_changed() -> void:
	restart_needed = true


func files_changed(paths: PackedStringArray) -> void:
	super(paths)
	for path in paths:
		if path.get_extension() != "gd":
			continue
		if not _scripts.has(path):
			_scripts[path] = _state_of(path)
		if _known_class(path) != Source.global_name(FileAccess.get_file_as_string(path)):
			names_changed()


## Whether a script changed since this Godot could have loaded it. Compiling it again is not enough: nodes
## with a script that extends it would get wrong values, and the next save would write those.
func scripts_changed() -> bool:
	for path in Files.list(["gd"], true):
		if not _scripts.has(path):
			_scripts[path] = _state_of(path)
	return _scripts.keys().any(func(path: String) -> bool: return _differs(path, _scripts[path]))


static func _known_class(path: String) -> String:
	for entry in ProjectSettings.get_global_class_list():
		if entry["path"] == path:
			return entry["class"]
	return ""


func import_files(paths: PackedStringArray = []) -> Dictionary:
	for path in paths:
		var stamp := "res://.godot/imported/%s-%s.md5" % [path.get_file(), path.md5_text()]
		if Files.exists(stamp):
			DirAccess.remove_absolute(stamp)
	var classes := FileAccess.get_file_as_string(_CLASS_LIST)
	var project := ProjectSettings.globalize_path("res://")
	var pid := OS.create_process(OS.get_executable_path(), ["--headless", "--path", project, "--import"])
	var tree: SceneTree = Engine.get_main_loop()
	while OS.is_process_running(pid):
		await tree.process_frame
	if pid <= 0 or OS.get_process_exit_code(pid) != 0:
		return Errors.fail("asset.import_failed", "Godot could not import the assets. Run it with --import to see why.")
	files_changed(paths)
	if FileAccess.get_file_as_string(_CLASS_LIST) != classes:
		names_changed()
	return {"ok": true}


func _read() -> void:
	_drop()
	for file in Files.all_dependencies(_path):
		_refresh(file)
	var scene := ResourceLoader.load(_path, "PackedScene", ResourceLoader.CACHE_MODE_REPLACE) as PackedScene
	if scene != null:
		_root = scene.instantiate(PackedScene.GEN_EDIT_STATE_MAIN)
	_fresh = true
	_note_times()


func _drop() -> void:
	if is_instance_valid(_root):
		_root.free()
	_root = null
	_dirty = false


func _changed_on_disk() -> bool:
	return _read_at.keys().any(func(file: String) -> bool: return _differs(file, _read_at[file]))


## The time of a file. It only has whole seconds, so right after a change the content counts too.
static func _state_of(file: String) -> Dictionary:
	var time := FileAccess.get_modified_time(file) if Files.exists(file) else 0
	var just_now := Time.get_unix_time_from_system() - time < 2.0
	return {"time": time, "md5": FileAccess.get_md5(file) if just_now else ""}


static func _differs(file: String, noted: Dictionary) -> bool:
	if noted["time"] != (FileAccess.get_modified_time(file) if Files.exists(file) else 0):
		return true
	return noted["md5"] != "" and noted["md5"] != FileAccess.get_md5(file)


## The files Godot can't load for the open scene, such as a script with an error. The nodes that use one
## were made without it, and without the values the scene sets for it.
func _not_loaded() -> PackedStringArray:
	var out := PackedStringArray()
	for path in Files.all_dependencies(_path):
		var resource: Resource = load(path) if ResourceLoader.exists(path) else null
		var script := resource as Script
		if resource == null or (script != null and not script.can_instantiate() and not script.is_abstract()):
			out.append(path)
	return out


## Remember the state of the scene file and of everything it loads.
func _note_times() -> void:
	_read_at.clear()
	for file in PackedStringArray([_path]) + Files.all_dependencies(_path):
		_read_at[file] = _state_of(file)
