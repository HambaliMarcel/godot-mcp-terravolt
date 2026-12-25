@tool
extends "handler.gd"

## Shaders, their uniforms, and the materials that use them.

const CodeFiles := preload("../services/code_files.gd")

const _MATERIALS := ["tres", "res", "material"]

static var _uniform := RegEx.create_from_string(
	"\\buniform\\s+(?:(?:lowp|mediump|highp)\\s+)?(\\w+)\\s+(\\w+)\\s*(\\[[^\\]]*\\])?"
	+ "\\s*(?::[^=;]+)?(?:=\\s*([^;]+))?;"
)
static var _comment := RegEx.create_from_string("//[^\\n]*|/\\*[\\s\\S]*?\\*/")


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("shader.list", _list)
	dispatcher.add("shader.validate", _validate)
	dispatcher.add("shader.list_params", _list_params)
	dispatcher.add("shader.set_material_params", _set_material_params)


func _list(p: Dictionary) -> Dictionary:
	var pattern: String = p.get("pattern", "")
	var shaders := Array(CodeFiles.list(pattern, ["gdshader", "gdshaderinc"]))
	var visual := []
	var materials := []
	for path in CodeFiles.list(pattern, _MATERIALS):
		var type := _resource_type(path)
		if type in ["Shader", "VisualShader"]:
			visual.append(path)
		elif type == "ShaderMaterial":
			var material := load(path) as ShaderMaterial
			if material != null and material.shader != null:
				materials.append({"path": path, "shader": material.shader.resource_path})
	return ok({"shaders": shaders, "shader_resources": visual, "materials": materials})


## The class of a resource file. A text file says it in its first line, others have to be loaded.
static func _resource_type(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var first := file.get_line()
	if first.begins_with("[gd_resource"):
		return first.get_slice('type="', 1).get_slice('"', 0)
	var resource := load(path)
	return "" if resource == null else resource.get_class()


## The shader that `path` is or uses: `{"ok": true, "path", "code", "material"}`.
func _shader_of(raw: String) -> Dictionary:
	var file := existing_file(raw, "shader.path_not_found")
	if not file["ok"]:
		return file
	var path: String = file["path"]
	if path.get_extension() == "gdshader":
		return {"ok": true, "path": path, "code": CodeFiles.read(path), "material": null}
	var resource: Resource = load(path) if path.get_extension() in _MATERIALS else null
	if resource is Shader:
		return {"ok": true, "path": path, "code": resource.code, "material": null}
	if resource is ShaderMaterial:
		if resource.shader == null:
			return fail("shader.no_shader", "%s has no shader." % path, {"path": path})
		var shader_path: String = resource.shader.resource_path
		var code: String = resource.shader.code
		if shader_path.get_extension() == "gdshader":
			code = CodeFiles.read(shader_path)
		return {"ok": true, "path": shader_path.get_slice("::", 0), "code": code, "material": resource}
	return fail("file.wrong_type", "%s is not a shader or a ShaderMaterial." % path, {"path": path})


func _validate(p: Dictionary) -> Dictionary:
	var file := existing_file(p["path"], "shader.path_not_found")
	if not file["ok"]:
		return file
	var path: String = file["path"]
	var checked: Dictionary
	if path.get_extension() == "gdshaderinc":
		checked = CodeFiles.check(path, CodeFiles.read(path), output)
		if not checked["checked"]:
			return fail("shader.cannot_check", checked["reason"], {"path": path})
	else:
		var found := _shader_of(path)
		if not found["ok"]:
			return found
		checked = CodeFiles.compile_shader(found["path"], found["code"], output)
	return ok({"valid": checked["problems"].is_empty(), "problems": checked["problems"]})


## The uniforms of a shader, after it compiled: `{"ok": true, "uniforms": [property info]}`.
func _uniforms(found: Dictionary) -> Dictionary:
	var compiled := CodeFiles.compile_shader(found["path"], found["code"], output)
	if not compiled["problems"].is_empty():
		var hint := "%s does not compile. Fix it first." % found["path"]
		return fail("shader.compile_error", hint, {"problems": compiled["problems"]})
	return {"ok": true, "uniforms": compiled["shader"].get_shader_uniform_list()}


func _list_params(p: Dictionary) -> Dictionary:
	var found := _shader_of(p["path"])
	if not found["ok"]:
		return found
	var listed := _uniforms(found)
	if not listed["ok"]:
		return listed
	var written := _declarations(found["path"], found["code"])
	var material: ShaderMaterial = found["material"]
	var out := []
	for info: Dictionary in listed["uniforms"]:
		var name: String = info["name"]
		var source: Dictionary = written.get(name, {})
		var entry := {"name": name, "type": source.get("type", type_string(info["type"]))}
		entry["default"] = source.get("default")
		var parts: PackedStringArray = str(info["hint_string"]).split(",")
		if info["hint"] == PROPERTY_HINT_RANGE and parts.size() > 1:
			entry["range"] = {"min": float(parts[0]), "max": float(parts[1])}
			if parts.size() > 2:
				entry["range"]["step"] = snappedf(float(parts[2]), 0.000001)
		elif info["hint"] == PROPERTY_HINT_ENUM:
			entry["values"] = Array(parts)
		if material != null:
			var value: Variant = material.get_shader_parameter(name)
			entry["value"] = Values.to_json(value)
		out.append(entry)
	return ok({"shader": found["path"], "params": out})


## The type and the default of each uniform, as the source writes them. Headless Godot has no other way.
static func _declarations(path: String, code: String) -> Dictionary:
	var texts := [code]
	for other in CodeFiles.includes(path, code):
		texts.append(CodeFiles.read(other))
	var out := {}
	for text: String in texts:
		for found in _uniform.search_all(_comment.sub(text, " ", true)):
			var entry := {"type": found.get_string(1) + found.get_string(3)}
			if not found.get_string(4).is_empty():
				entry["default"] = found.get_string(4).strip_edges()
			out[found.get_string(2)] = entry
	return out


func _set_material_params(p: Dictionary) -> Dictionary:
	if p.has("material_path") == p.has("path"):
		return fail("value.invalid", "Name the material with material_path, or a node with path.")
	var found := _material_file(p["material_path"]) if p.has("material_path") else _node_material(p)
	if not found["ok"]:
		return found
	var material: ShaderMaterial = found["material"]
	if material.shader == null:
		return fail("shader.no_shader", "The material has no shader.")
	var code: String = material.shader.code
	var shader_path := material.shader.resource_path.get_slice("::", 0)
	var listed := _uniforms({"path": shader_path, "code": code})
	if not listed["ok"]:
		return listed
	var converted := _convert(p["params"], listed["uniforms"])
	if not converted["ok"]:
		return converted

	var values: Dictionary = converted["values"]
	var changed := {}
	for name: String in values:
		var before: Variant = material.get_shader_parameter(name)
		changed[name] = {"before": Values.to_json(before), "after": Values.to_json(values[name])}
	if p.has("material_path"):
		for name: String in values:
			material.set_shader_parameter(name, values[name])
		var saved := Files.save_resource(material, found["path"])
		if not saved["ok"]:
			return saved
		workspace.files_changed([found["path"]])
	else:
		var change := workspace.edit("Set shader parameters")
		for name: String in values:
			var before: Variant = material.get_shader_parameter(name)
			var setter := &"set_shader_parameter"
			change.call_method(material, setter, [name, values[name]], setter, [name, before])
		change.touch(material)
		change.commit()
	return ok({"changed": changed})


## The JSON values as the types of the uniforms. Null puts a uniform back to the default of the shader.
func _convert(params: Dictionary, uniforms: Array) -> Dictionary:
	var by_name := {}
	for info: Dictionary in uniforms:
		by_name[info["name"]] = info
	var values := {}
	for name: String in params:
		if not by_name.has(name):
			var hint := "The shader has no uniform %s. It has: %s." % [name, ", ".join(by_name.keys())]
			return fail("shader.uniform_unknown", hint, {"name": name})
		if params[name] == null:
			values[name] = null
			continue
		var value := Values.convert_to(params[name], by_name[name])
		if not value["ok"]:
			return value
		values[name] = value["result"]
	return {"ok": true, "values": values}


func _material_file(raw: String) -> Dictionary:
	var file := existing_file(raw, "shader.path_not_found")
	if not file["ok"]:
		return file
	var material := load(file["path"]) as ShaderMaterial if file["path"].get_extension() in _MATERIALS else null
	if material == null:
		return fail("file.wrong_type", "%s is not a ShaderMaterial." % file["path"], {"path": file["path"]})
	return {"ok": true, "path": file["path"], "material": material}


func _node_material(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var node: Node = found["node"]
	var names := [p["property"]] if p.has("property") else ["material", "material_override"]
	for name: String in names:
		var material: Variant = node.get(name)
		if material is ShaderMaterial:
			var owner_file: String = material.resource_path.get_slice("::", 0)
			if material.resource_path.contains("::") and owner_file != workspace.scene_path():
				var hint := "The material is stored in %s. Change it there." % owner_file
				return fail("shader.material_elsewhere", hint, {"scene_path": owner_file})
			return {"ok": true, "material": material}
	return fail("shader.no_material", "%s has no ShaderMaterial in %s." % [p["path"], " or ".join(names)])
