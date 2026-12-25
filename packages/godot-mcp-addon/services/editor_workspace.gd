@tool
extends "workspace.gd"

## The scene that is open in the editor.


func is_editor() -> bool:
	return true


func root() -> Node:
	return EditorInterface.get_edited_scene_root()


func scene_path() -> String:
	return "" if root() == null else root().scene_file_path


func open_scenes() -> PackedStringArray:
	# A new scene that was never saved has no path.
	return Array(EditorInterface.get_open_scenes()).filter(func(path: String) -> bool: return not path.is_empty())


func open(path: String) -> Dictionary:
	if path != scene_path():
		EditorInterface.open_scene_from_path(path)
	if path != scene_path():
		return Errors.fail("scene.open_failed", "The editor could not open the scene. Look at its output.", {"path": path})
	return {"ok": true}


func save(path: String = "") -> Dictionary:
	var error := OK
	if path.is_empty() or path == scene_path():
		error = EditorInterface.save_scene()
	else:
		EditorInterface.save_scene_as(path)
	if error != OK or (not path.is_empty() and scene_path() != path):
		return Errors.fail("scene.save_failed", "The editor could not save the scene. Look at its output.", {"path": path})
	return {"ok": true}


func has_unsaved_changes() -> bool:
	return scene_path() in EditorInterface.get_unsaved_scenes()


func close() -> Dictionary:
	if EditorInterface.close_scene() != OK:
		return Errors.fail("editor.no_active_scene", "No scene is open.")
	return {"ok": true}


func reload() -> void:
	EditorInterface.reload_scene_from_path(scene_path())


func edit(title: String) -> SceneEdit:
	return SceneEdit.new(title, root(), EditorInterface.get_editor_undo_redo())


func files_changed(paths: PackedStringArray) -> void:
	super(paths)
	EditorInterface.get_resource_filesystem().scan_sources()
	EditorInterface.get_script_editor().reload_open_files()


func write_text(path: String, text: String) -> Dictionary:
	if path in EditorInterface.get_script_editor().get_unsaved_files():
		return Errors.fail("file.unsaved_changes", "%s has unsaved changes in the script editor. Ask the user to save it." % path)
	return super(path, text)


func import_files(paths: PackedStringArray = []) -> Dictionary:
	var files := EditorInterface.get_resource_filesystem()
	await _until_idle(files)
	files.scan()
	await _until_idle(files)
	if not paths.is_empty():
		# The editor takes over the result of a scan some frames after it says that it is done.
		var tree: SceneTree = Engine.get_main_loop()
		var started := Time.get_ticks_msec()
		while not Array(paths).all(_is_listed.bind(files)) and Time.get_ticks_msec() - started < 10_000:
			await tree.process_frame
		await _until_idle(files)
		files.reimport_files(paths)
	return {"ok": true}


static func _is_listed(path: String, files: EditorFileSystem) -> bool:
	var folder := files.get_filesystem_path(path.get_base_dir())
	return folder != null and folder.find_file_index(path.get_file()) >= 0


func _until_idle(files: EditorFileSystem) -> void:
	var tree: SceneTree = Engine.get_main_loop()
	while files.is_scanning() or files.is_importing():
		await tree.process_frame
