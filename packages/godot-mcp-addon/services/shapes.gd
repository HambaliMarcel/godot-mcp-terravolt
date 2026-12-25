@tool
extends RefCounted

## Collision shapes from `{"type": "box", "size": [1, 2]}`, or fitted to what a node shows with
## `{"fit": "Player/Sprite2D"}`.

const Bounds := preload("bounds.gd")
const Errors := preload("../errors.gd")
const Nodes := preload("nodes.gd")
const Values := preload("values.gd")

const _TYPES_2D := ["box", "circle", "capsule", "polygon", "convex", "world_boundary"]
const _TYPES_3D := ["box", "sphere", "capsule", "cylinder", "convex", "world_boundary"]


## A collision node for a body whose global transform is `body`, as `{"ok": true, "node": Node}`.
static func build(spec: Dictionary, flat: bool, root: Node, body: Variant) -> Dictionary:
	var type := str(spec.get("type", "box"))
	if type == "rectangle":
		type = "box"
	var types := _TYPES_2D if flat else _TYPES_3D
	if not type in types:
		return _fail("A %s shape is one of: %s." % ["2D" if flat else "3D", ", ".join(types)])
	var holder: Node = CollisionShape2D.new() if flat else CollisionShape3D.new()
	var sizes := spec.duplicate()
	if spec.has("fit"):
		var fitted := _fit(str(spec["fit"]), flat, type, root, body)
		if not fitted["ok"]:
			holder.free()
			return fitted
		sizes.merge(fitted["sizes"])
		holder.transform = fitted["transform"]
	if type == "polygon":
		holder.free()
		var points := _points(sizes, flat)
		if not points["ok"]:
			return points
		var polygon := CollisionPolygon2D.new()
		polygon.polygon = PackedVector2Array(points["result"])
		return {"ok": true, "node": polygon}
	var shape := _shape(type, sizes, flat)
	if not shape["ok"]:
		holder.free()
		return shape
	holder.shape = shape["result"]
	if sizes.has("position"):
		var position := Values.convert_to(sizes["position"], {"name": "position", "type": _vector(flat)})
		if not position["ok"]:
			holder.free()
			return position
		holder.position = position["result"]
	return {"ok": true, "node": holder}


static func _shape(type: String, sizes: Dictionary, flat: bool) -> Dictionary:
	var shape: Resource
	var values := {}
	match type:
		"box":
			shape = RectangleShape2D.new() if flat else BoxShape3D.new()
			values = {"size": sizes.get("size")}
		"circle", "sphere":
			shape = CircleShape2D.new() if flat else SphereShape3D.new()
			values = {"radius": sizes.get("radius")}
		"capsule", "cylinder":
			if type == "cylinder":
				shape = CylinderShape3D.new()
			else:
				shape = CapsuleShape2D.new() if flat else CapsuleShape3D.new()
			values = {"radius": sizes.get("radius"), "height": sizes.get("height")}
		"convex":
			var points := _points(sizes, flat)
			if not points["ok"]:
				return points
			shape = ConvexPolygonShape2D.new() if flat else ConvexPolygonShape3D.new()
			shape.points = PackedVector2Array(points["result"]) if flat else PackedVector3Array(points["result"])
		"world_boundary":
			shape = WorldBoundaryShape2D.new() if flat else WorldBoundaryShape3D.new()
	for name: String in values:
		var value: Variant = values[name]
		if value == null:
			return _fail("A %s shape needs %s." % [type, " and ".join(values.keys())])
	var changed := Values.set_properties(shape, values)
	return {"ok": true, "result": shape} if changed["ok"] else changed


static func _points(sizes: Dictionary, flat: bool) -> Dictionary:
	var raw: Variant = sizes.get("points")
	if not raw is Array or raw.size() < (3 if flat else 4):
		return _fail("This shape needs points, at least %d of them." % (3 if flat else 4))
	var out := []
	for entry: Variant in raw:
		var point := Values.convert_to(entry, {"name": "points", "type": _vector(flat)})
		if not point["ok"]:
			return point
		out.append(point["result"])
	return {"ok": true, "result": out}


## The sizes and the place of a shape around the node at `path`.
static func _fit(path: String, flat: bool, type: String, root: Node, body: Variant) -> Dictionary:
	var target := Nodes.find(root, path)
	if target == null:
		return Errors.fail("scene.node_path_not_found", "There is no node %s to fit." % path, {"path": path})
	if type in ["polygon", "convex", "world_boundary"]:
		return _fail("fit works with box, circle, sphere, capsule and cylinder.")
	if (flat and not target is Node2D) or (not flat and not target is Node3D):
		return Errors.fail("node.wrong_type", "%s is not a %s node." % [path, "2D" if flat else "3D"], {"path": path})
	var there: Variant = Nodes.global_transform(target, flat)
	var local: Variant = there.affine_inverse()
	var box: Variant = Bounds.of_2d(target, local) if flat else Bounds.of_3d(target, local)
	if box == null:
		return _fail("%s shows nothing with a size, such as a sprite with a texture or a mesh." % path)
	var relative: Variant = body.affine_inverse() * there
	var size: Variant
	var transform: Variant
	if flat:
		size = box.size * relative.get_scale().abs()
		transform = Transform2D(relative.get_rotation(), relative * box.get_center())
	else:
		size = box.size * relative.basis.get_scale().abs()
		transform = Transform3D(Basis(relative.basis.get_rotation_quaternion()), relative * box.get_center())
	var width: float = size.x if flat else maxf(size.x, size.z)
	var radius := width / 2.0
	if type in ["circle", "sphere"]:
		radius = maxf(width, size.y) / 2.0
		if not flat:
			radius = maxf(radius, size.z / 2.0)
	var sizes := {"size": size, "radius": radius, "height": maxf(size.y, radius * 2.0) if type == "capsule" else size.y}
	return {"ok": true, "sizes": sizes, "transform": transform}


static func _vector(flat: bool) -> int:
	return TYPE_VECTOR2 if flat else TYPE_VECTOR3


static func _fail(hint: String) -> Dictionary:
	return Errors.fail("value.invalid", hint)
