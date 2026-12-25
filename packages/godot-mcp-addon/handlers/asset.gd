@tool
extends "handler.gd"

## The files that Godot imports: images, sounds, models, fonts and translations.

const References := preload("../services/references.gd")

const _KINDS := {
	"image": ["png", "jpg", "jpeg", "webp", "bmp", "tga", "svg", "exr", "hdr"],
	"audio": ["wav", "ogg", "mp3"],
	"model": ["gltf", "glb", "fbx", "blend", "dae", "obj"],
	"font": ["ttf", "otf", "woff", "woff2", "pfb", "pfm", "fnt"],
}
const _PREVIEW_MS := 10_000


class Receiver:
	extends RefCounted
	var done := false
	var picture: Texture2D

	func receive(_path: String, preview: Texture2D, _thumbnail: Texture2D, _data: Variant) -> void:
		picture = preview
		done = true


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("asset.list", _list)
	dispatcher.add("asset.import_status", _import_status)
	dispatcher.add_task("asset.reimport", _reimport)
	dispatcher.add("asset.get_import_settings", _get_import_settings)
	dispatcher.add_task("asset.set_import_settings", _set_import_settings)
	dispatcher.add_task("asset.add", _add)
	dispatcher.add_task("asset.preview", _preview)
	dispatcher.add("asset.metadata", _metadata)
	dispatcher.add("asset.find_unused", _find_unused)


## The kind of an asset, or "" for a file that Godot does not import.
static func _kind(path: String) -> String:
	var type := path.get_extension().to_lower()
	for kind: String in _KINDS:
		if type in _KINDS[kind]:
			return kind
	return "other" if type == "csv" or Files.exists(path + ".import") else ""


static func _assets(pattern: String, kinds: Array = []) -> PackedStringArray:
	var out := PackedStringArray()
	for path in Files.list():
		var kind := _kind(path)
		if not kind.is_empty() and (kinds.is_empty() or kind in kinds) and Files.matches(path, pattern):
			out.append(path)
	return out


func _list(p: Dictionary) -> Dictionary:
	var kinds: Array = [p["kind"]] if p.has("kind") else []
	var out := []
	for path in _assets(p.get("pattern", ""), kinds):
		out.append({"path": path, "kind": _kind(path), "size_bytes": FileAccess.get_size(path)})
	return ok({"assets": out})


## "imported", "changed" (since the import), "not_imported" or "failed".
static func _status(path: String) -> String:
	var config := ConfigFile.new()
	if not Files.exists(path + ".import") or config.load(path + ".import") != OK:
		return "not_imported"
	if config.get_value("remap", "importer", "") in ["keep", "skip"]:
		return "imported"
	if not config.get_value("remap", "valid", true):
		return "failed"
	# Godot writes the checksum of the file it imported next to the result.
	var stamp := "res://.godot/imported/%s-%s.md5" % [path.get_file(), path.md5_text()]
	if not Files.exists(stamp):
		return "not_imported"
	for result: String in config.get_value("deps", "dest_files", []):
		if not Files.exists(result):
			return "not_imported"
	var sum := 'source_md5="%s"' % FileAccess.get_md5(path)
	return "imported" if FileAccess.get_file_as_string(stamp).contains(sum) else "changed"


func _import_status(p: Dictionary) -> Dictionary:
	var paths := _assets(p.get("pattern", ""))
	var problems := []
	for path in paths:
		var status := _status(path)
		if status != "imported":
			problems.append({"path": path, "status": status})
	return ok({"checked": paths.size(), "problems": problems})


## The assets that `paths` or `pattern` names.
func _selected(p: Dictionary) -> Dictionary:
	var paths := PackedStringArray()
	if p.has("paths"):
		for raw: String in p["paths"]:
			var file := existing_file(raw, "asset.path_not_found")
			if not file["ok"]:
				return file
			if _kind(file["path"]).is_empty():
				return fail("file.wrong_type", "Godot does not import %s." % file["path"], {"path": file["path"]})
			paths.append(file["path"])
	elif p.has("pattern"):
		paths = _assets(p["pattern"])
	else:
		return fail("protocol.invalid_params", "Give paths or a pattern.")
	if paths.is_empty():
		return fail("asset.path_not_found", "No asset fits.")
	return {"ok": true, "paths": paths}


## Import the files again and say which of them Godot could not import.
func _import(paths: PackedStringArray) -> Dictionary:
	var done: Dictionary = await workspace.import_files(paths)
	if not done["ok"]:
		return done
	workspace.files_changed(paths)
	var imported := []
	var failed := []
	for path in paths:
		(imported if _status(path) == "imported" else failed).append(path)
	return {"ok": true, "imported": imported, "failed": failed}


func _reimport(p: Dictionary, _call: RefCounted) -> Dictionary:
	var selected := _selected(p)
	if not selected["ok"]:
		return selected
	var done: Dictionary = await _import(selected["paths"])
	if not done["ok"]:
		return done
	return ok({"imported": done["imported"], "failed": done["failed"]})


func _import_config(path: String) -> Dictionary:
	var config := ConfigFile.new()
	if not Files.exists(path + ".import") or config.load(path + ".import") != OK:
		return fail("asset.not_imported", "%s has no import settings. Run asset_reimport first." % path, {"path": path})
	var settings := {}
	if config.has_section("params"):
		for key in config.get_section_keys("params"):
			settings[key] = config.get_value("params", key)
	return {"ok": true, "config": config, "settings": settings}


func _get_import_settings(p: Dictionary) -> Dictionary:
	var file := existing_file(p["path"], "asset.path_not_found")
	if not file["ok"]:
		return file
	var found := _import_config(file["path"])
	if not found["ok"]:
		return found
	var config: ConfigFile = found["config"]
	return ok(
		{
			"path": file["path"],
			"importer": config.get_value("remap", "importer", ""),
			"type": config.get_value("remap", "type", ""),
			"valid": config.get_value("remap", "valid", true),
			"settings": Values.to_json(found["settings"]),
		}
	)


func _set_import_settings(p: Dictionary, _call: RefCounted) -> Dictionary:
	var selected := _selected(p)
	if not selected["ok"]:
		return selected
	var configs := {}
	var changes := {}
	# Every file is checked before the first one is written.
	for path: String in selected["paths"]:
		var found := _import_config(path)
		if not found["ok"]:
			return found
		var config: ConfigFile = found["config"]
		var settings: Dictionary = found["settings"]
		for name: String in p["settings"]:
			if not settings.has(name):
				var hint := "%s has no import setting %s. It has: %s." % [path, name, ", ".join(settings.keys())]
				return fail("asset.unknown_setting", hint, {"path": path, "setting": name})
			var value: Variant = p["settings"][name]
			var converted := {"ok": true, "result": Values.untyped(value)}
			if settings[name] != null:
				converted = Values.convert_to(value, {"name": name, "type": typeof(settings[name])})
			if not converted["ok"]:
				return converted
			if converted["result"] != settings[name]:
				changes.get_or_add(path, {})[name] = {
					"before": Values.to_json(settings[name]), "after": Values.to_json(converted["result"])
				}
				config.set_value("params", name, converted["result"])
				configs[path] = config
	if p.get("dry_run", false) or configs.is_empty():
		return ok({"changed": changes, "dry_run": p.get("dry_run", false)})
	for path: String in configs:
		var error: Error = configs[path].save(path + ".import")
		if error != OK:
			var hint := "Godot could not write the import settings: %s." % error_string(error)
			return fail("file.write_failed", hint, {"path": path})
	var done: Dictionary = await _import(PackedStringArray(configs.keys()))
	if not done["ok"]:
		return done
	if not done["failed"].is_empty():
		var hint := "The settings are saved, but Godot could not import: %s." % ", ".join(done["failed"])
		return fail("asset.import_failed", hint, {"paths": done["failed"]})
	return ok({"changed": changes, "dry_run": false})


func _add(p: Dictionary, _call: RefCounted) -> Dictionary:
	var file := new_file(p["path"], p.get("overwrite", false))
	if not file["ok"]:
		return file
	var path: String = file["path"]
	if _kind(path).is_empty():
		var types := []
		for kind: String in _KINDS:
			types.append_array(_KINDS[kind])
		return fail("file.wrong_type", "The file name has to end in one of: .%s, .csv." % ", .".join(types))
	var text: String = p["content_base64"].replace("\n", "").replace("\r", "")
	var pattern := RegEx.create_from_string("^[A-Za-z0-9+/]+={0,2}$")
	if text.length() % 4 != 0 or pattern.search(text) == null:
		return fail("value.invalid", "content_base64 is not valid base64.")
	var existed := Files.exists(path)
	var written := Files.write_bytes(path, Marshalls.base64_to_raw(text))
	if not written["ok"]:
		return written
	var done: Dictionary = await _import(PackedStringArray([path]))
	if not done["ok"]:
		return done
	if not done["failed"].is_empty():
		if not existed:
			Files.delete(path)
		var end := "The new file was removed again." if not existed else "The file holds the new content."
		return fail("asset.import_failed", "Godot could not import %s. %s" % [path, end], {"path": path})
	return ok(Files.info(path))


## The picture in an image file, read from the file itself, or null.
static func _image(path: String) -> Image:
	var type := path.get_extension().to_lower()
	var method: String = {
		"png": "load_png_from_buffer",
		"jpg": "load_jpg_from_buffer",
		"jpeg": "load_jpg_from_buffer",
		"webp": "load_webp_from_buffer",
		"bmp": "load_bmp_from_buffer",
		"tga": "load_tga_from_buffer",
		"svg": "load_svg_from_buffer",
	}.get(type, "")
	if method.is_empty():
		return null
	var image := Image.new()
	return image if image.call(method, FileAccess.get_file_as_bytes(path)) == OK else null


func _preview(p: Dictionary, call: RefCounted) -> Dictionary:
	var file := existing_file(p["path"], "asset.path_not_found")
	if not file["ok"]:
		return file
	var path: String = file["path"]
	var size := int(p.get("max_size", 512))
	var image := _image(path)
	if image != null:
		return ok(Values.picture(image, size))
	if _kind(path) == "image" and not path.get_extension().to_lower() in ["exr", "hdr"]:
		return fail("asset.load_failed", "%s is not a picture Godot can read." % path, {"path": path})
	if not workspace.is_editor():
		var hint := "Without the editor there is only a picture of png, jpg, webp, bmp, tga and svg files."
		return fail("asset.no_preview", hint)
	var receiver := Receiver.new()
	Engine.get_singleton(&"EditorInterface").get_resource_previewer().queue_resource_preview(
		path, receiver, &"receive", null
	)
	var tree: SceneTree = Engine.get_main_loop()
	var deadline := Time.get_ticks_msec() + _PREVIEW_MS
	while not receiver.done and not call.cancelled and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	image = null if receiver.picture == null else receiver.picture.get_image()
	if image == null or image.is_empty():
		return fail("asset.no_preview", "The editor has no picture of %s." % path, {"path": path})
	return ok(Values.picture(image, size))


func _metadata(p: Dictionary) -> Dictionary:
	var file := existing_file(p["path"], "asset.path_not_found")
	if not file["ok"]:
		return file
	var path: String = file["path"]
	var kind := _kind(path)
	if kind.is_empty():
		return fail("file.wrong_type", "Godot does not import %s." % path, {"path": path})
	var found := {}
	match kind:
		"image":
			found = _image_facts(path)
		"audio":
			found = _audio_facts(path)
		"model":
			found = _model_facts(path)
		"font":
			found = _font_facts(path)
		"other":
			var config := ConfigFile.new()
			if config.load(path + ".import") == OK:
				found = {"importer": config.get_value("remap", "importer", "")}
	if found.has("error"):
		return fail("asset.load_failed", found["error"], {"path": path})
	var out := {"path": path, "kind": kind, "size_bytes": FileAccess.get_size(path)}
	out.merge(found)
	return ok(out)


static func _image_facts(path: String) -> Dictionary:
	var image := _image(path)
	if image == null and ResourceLoader.exists(path):
		var texture := load(path) as Texture2D
		if texture != null:
			return {"width": texture.get_width(), "height": texture.get_height()}
	if image == null:
		return {"error": "Godot can't read this image."}
	return {
		"width": image.get_width(),
		"height": image.get_height(),
		"has_alpha": image.detect_alpha() != Image.ALPHA_NONE,
	}


static func _audio_facts(path: String) -> Dictionary:
	var type := path.get_extension().to_lower()
	var stream: AudioStream
	match type:
		"wav":
			stream = AudioStreamWAV.load_from_file(path)
		"ogg":
			stream = AudioStreamOggVorbis.load_from_file(path)
		"mp3":
			stream = AudioStreamMP3.load_from_file(path)
	if stream == null or stream.get_length() <= 0:
		return {"error": "Godot can't read this sound."}
	var out := {"length_sec": snappedf(stream.get_length(), 0.001)}
	if stream is AudioStreamWAV:
		out["mix_rate_hz"] = stream.mix_rate
		out["stereo"] = stream.stereo
	elif stream is AudioStreamOggVorbis:
		out["mix_rate_hz"] = int(stream.packet_sequence.sampling_rate)
	return out


static func _font_facts(path: String) -> Dictionary:
	var font: Font = load(path) if ResourceLoader.exists(path) else null
	if font == null:
		return {"error": "The font is not imported. Run asset_reimport first."}
	return {"family": font.get_font_name(), "style": font.get_font_style_name(), "weight": font.get_font_weight()}


static func _model_facts(path: String) -> Dictionary:
	var resource: Resource = load(path) if ResourceLoader.exists(path) else null
	if resource is Mesh:
		return {"meshes": [_mesh_facts(resource)], "bounds": Values.to_json(resource.get_aabb())}
	if not resource is PackedScene:
		return {"error": "The model is not imported. Run asset_reimport first."}
	var root: Node = resource.instantiate()
	var meshes := []
	var animations := []
	var bounds: Variant = null
	for node in Nodes.walk(root):
		if node is MeshInstance3D and node.mesh != null:
			var box: AABB = Nodes.global_transform(node, false) * node.mesh.get_aabb()
			bounds = box if bounds == null else bounds.merge(box)
			var facts := _mesh_facts(node.mesh)
			facts["node"] = Nodes.path_of(root, node)
			meshes.append(facts)
		elif node is AnimationPlayer:
			for name: StringName in node.get_animation_list():
				animations.append({"name": str(name), "length_sec": snappedf(node.get_animation(name).length, 0.001)})
	var out := {
		"node_count": Nodes.walk(root).size(),
		"meshes": meshes,
		"animations": animations,
		"bounds": Values.to_json(bounds),
	}
	root.free()
	return out


static func _mesh_facts(mesh: Mesh) -> Dictionary:
	var vertices := 0
	for surface in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(surface)
		if not arrays.is_empty():
			vertices += arrays[Mesh.ARRAY_VERTEX].size()
	return {"surfaces": mesh.get_surface_count(), "vertices": vertices}


func _find_unused(p: Dictionary) -> Dictionary:
	var candidates := _assets(p.get("pattern", ""), p.get("kinds", []))
	var used := {}
	var classes := References.class_scripts()
	for file in References.files():
		for target in References.of(file, classes):
			used[target] = true
	var unused := []
	for path in candidates:
		var uid: Variant = Files.uid_of(path)
		if not used.has(path) and (uid == null or not used.has(uid)):
			unused.append({"path": path, "size_bytes": FileAccess.get_size(path)})
	return ok({"checked": candidates.size(), "unused": unused})
