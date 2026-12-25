@tool
extends "handler.gd"

## Particle systems. A new system is put together as `GPUParticles` with a `ParticleProcessMaterial`, and
## Godot converts that into `CPUParticles` when they are asked for.

const _PRESETS := "../presets/particle.json"
## Names of the process material that `CPUParticles` call differently.
const _CPU_NAMES := {
	"scale_min": "scale_amount_min", "scale_max": "scale_amount_max", "scale_curve": "scale_amount_curve"
}
const _DEFAULT := {"2d": {"size": 8, "material": {"gravity": [0, 98, 0]}}, "3d": {"size": 0.1, "material": {}}}


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("particle.add_system", _add_system)
	dispatcher.add("particle.set_material", _set_material)
	dispatcher.add("particle.list_presets", _list_presets)


func _presets() -> Dictionary:
	var folder: String = get_script().resource_path.get_base_dir()
	return JSON.parse_string(FileAccess.get_file_as_string(folder.path_join(_PRESETS).simplify_path()))


func _list_presets(_p: Dictionary) -> Dictionary:
	var presets := _presets()
	return ok(
		{
			"presets": presets.keys().map(
				func(name: String) -> Dictionary: return {"name": name, "description": presets[name]["description"]}
			)
		}
	)


func _add_system(p: Dictionary) -> Dictionary:
	var parent := node_of(p, "parent_path")
	if not parent["ok"]:
		return parent
	var above: Node = parent["node"]
	var dimension: String = p.get("dimension", "")
	if dimension.is_empty():
		if not above is Node2D and not above is Control and not above is Node3D:
			return fail("particle.dimension_unknown", "%s is neither 2D nor 3D. Set dimension." % above.name)
		dimension = "3d" if above is Node3D else "2d"
	var flat := dimension == "2d"
	var preset: Dictionary = _DEFAULT[dimension]
	if p.has("preset"):
		var presets := _presets()
		if not presets.has(p["preset"]):
			return fail("particle.preset_unknown", "There is no preset %s. See particle_list_presets." % p["preset"])
		preset = presets[p["preset"]][dimension]

	var material := ParticleProcessMaterial.new()
	material.particle_flag_disable_z = flat
	var made := _fill(material, preset["material"])
	if made["ok"]:
		made = _fill(material, p.get("material", {}))
	if not made["ok"]:
		return made
	var system := _build(flat, preset, material)
	if p.get("cpu", false):
		var converted: Node = CPUParticles2D.new() if flat else CPUParticles3D.new()
		converted.convert_from_particles(system)
		if flat:
			converted.material = system.material
		system.free()
		system = converted
	var default_name: String = p["preset"].capitalize() if p.has("preset") else system.get_class()
	system.name = Nodes.free_name(above, p.get("name", default_name))
	var changed := Values.set_properties(system, p.get("properties", {}))
	if not changed["ok"]:
		system.free()
		return changed
	var path := add_to_scene("Add %s" % system.name, above, system)
	return ok({"path": path, "type": system.get_class()})


## A `GPUParticles` node whose particles are soft round dots, `size` pixels or meters wide.
func _build(flat: bool, preset: Dictionary, material: ParticleProcessMaterial) -> Node:
	var dot := GradientTexture2D.new()
	dot.gradient = Gradient.new()
	dot.gradient.offsets = PackedFloat32Array([0.4, 1.0])
	dot.gradient.colors = PackedColorArray([Color.WHITE, Color(1, 1, 1, 0)])
	dot.fill = GradientTexture2D.FILL_RADIAL
	dot.fill_from = Vector2(0.5, 0.5)
	dot.fill_to = Vector2(1.0, 0.5)
	dot.width = int(preset["size"]) if flat else 64
	dot.height = dot.width
	var additive: bool = preset.get("additive", false)
	var system: Node
	if flat:
		system = GPUParticles2D.new()
		system.texture = dot
		if additive:
			var blend := CanvasItemMaterial.new()
			blend.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
			system.material = blend
	else:
		system = GPUParticles3D.new()
		var surface := StandardMaterial3D.new()
		surface.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		surface.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		surface.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if additive else BaseMaterial3D.BLEND_MODE_MIX
		surface.vertex_color_use_as_albedo = true
		surface.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		surface.billboard_keep_scale = true
		surface.albedo_texture = dot
		var quad := QuadMesh.new()
		quad.size = Vector2.ONE * float(preset["size"])
		quad.material = surface
		system.draw_pass_1 = quad
	system.process_material = material
	Values.set_properties(system, preset.get("node", {}))
	return system


func _fill(material: ParticleProcessMaterial, values: Dictionary) -> Dictionary:
	var converted := _convert(material, values)
	if not converted["ok"]:
		return converted
	return Values.set_properties(material, converted["result"])


## The values with lists of points turned into the gradient or curve that the property takes.
static func _convert(target: Object, values: Dictionary) -> Dictionary:
	var out := {}
	for name: String in values:
		var value: Variant = values[name]
		var info := Values.property_info(target, name)
		if info.is_empty() and not name.contains(":"):
			return fail("value.invalid", "%s has no property %s." % [target.get_class(), name], {"property": name})
		var wanted: String = info.get("hint_string", "")
		var is_object: bool = info.get("type") == TYPE_OBJECT
		if is_object and value is Array:
			var gradient := name.ends_with("ramp")
			var made := _gradient(value) if gradient else _curve(value)
			if not made["ok"]:
				return made
			value = made["result"]
			if wanted.contains("Texture"):
				var texture: Texture2D = GradientTexture1D.new() if gradient else CurveTexture.new()
				texture.set("gradient" if gradient else "curve", value)
				value = texture
		out[name] = value
	return {"ok": true, "result": out}


## A list of `[offset, color]` or `{"offset", "color"}`.
static func _gradient(points: Array) -> Dictionary:
	var offsets := PackedFloat32Array()
	var colors := PackedColorArray()
	for point: Variant in points:
		var pair := _pair(point, "offset", "color")
		if not pair["ok"]:
			return pair
		var color := Values.convert_to(pair["value"], {"name": "color", "type": TYPE_COLOR})
		if not color["ok"]:
			return color
		offsets.append(pair["at"])
		colors.append(color["result"])
	if offsets.is_empty():
		return fail("value.invalid", "A gradient needs at least one point.")
	var gradient := Gradient.new()
	gradient.offsets = offsets
	gradient.colors = colors
	return {"ok": true, "result": gradient}


## A list of `[offset, value]` or `{"offset", "value"}`.
static func _curve(points: Array) -> Dictionary:
	var pairs := []
	for point: Variant in points:
		var pair := _pair(point, "offset", "value")
		if not pair["ok"]:
			return pair
		if not pair["value"] is float and not pair["value"] is int:
			return fail("value.invalid", "The value of a curve point is a number.")
		pairs.append(Vector2(pair["at"], pair["value"]))
	if pairs.is_empty():
		return fail("value.invalid", "A curve needs at least one point.")
	var curve := Curve.new()
	for point: Vector2 in pairs:
		curve.min_value = minf(curve.min_value, point.y)
		curve.max_value = maxf(curve.max_value, point.y)
	for point: Vector2 in pairs:
		curve.add_point(point)
	return {"ok": true, "result": curve}


static func _pair(point: Variant, first: String, second: String) -> Dictionary:
	if point is Array and point.size() == 2:
		point = {first: point[0], second: point[1]}
	if point is Dictionary and (point.get(first) is float or point.get(first) is int) and point.has(second):
		return {"ok": true, "at": point[first], "value": point[second]}
	return fail("value.invalid", "A point is [%s, %s] or an object with those two." % [first, second])


func _set_material(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	var node: Node = found["node"]
	var gpu := node is GPUParticles2D or node is GPUParticles3D
	if not gpu and not node is CPUParticles2D and not node is CPUParticles3D:
		return fail("node.wrong_type", "%s is a %s, not a particle system." % [p["path"], node.get_class()])

	var target: Object = node
	var values: Dictionary = p["properties"]
	var created := false
	if gpu:
		target = node.process_material
		if target == null:
			created = true
			target = ParticleProcessMaterial.new()
			target.particle_flag_disable_z = node is GPUParticles2D
		elif not target is ParticleProcessMaterial:
			return fail("particle.material_is_shader", "The system uses a shader material. Use the shader tools.")
	else:
		var renamed := {}
		for name: String in values:
			renamed[_CPU_NAMES.get(name, name)] = values[name]
		if node is CPUParticles2D and renamed.has("emission_box_extents"):
			var extents: Variant = renamed["emission_box_extents"]
			renamed.erase("emission_box_extents")
			renamed["emission_rect_extents"] = extents.slice(0, 2) if extents is Array else extents
		values = renamed
	var converted := _convert(target, values)
	if not converted["ok"]:
		return converted

	var change := workspace.edit("Set particle material")
	var changed := change.set_properties(target, converted["result"])
	if not changed["ok"]:
		return changed
	if created:
		change.set_property(node, &"process_material", target)
	elif target is Resource:
		change.touch(target)
	change.commit()
	return ok({"path": Nodes.path_of(found["root"], node), "created": created, "changed": changed["result"].keys()})
