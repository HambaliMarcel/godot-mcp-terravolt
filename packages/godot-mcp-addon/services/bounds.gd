@tool
extends RefCounted

## The box around what a node and the nodes below it show. Works for a scene that is not in the tree.
## `into` is applied to global positions, so the identity gives the box in the world.

const Nodes := preload("nodes.gd")


## An AABB, or null when nothing there has a size.
static func of_3d(node: Node, into: Transform3D = Transform3D.IDENTITY) -> Variant:
	var box: Variant = null
	for item in Nodes.walk(node):
		var local := _local_3d(item)
		if local.size == Vector3.ZERO or _hidden(item, node):
			continue
		var there: Transform3D = into * Nodes.global_transform(item, false)
		var moved := there * local
		box = moved if box == null else box.merge(moved)
	return box


## A Rect2, or null when nothing there has a size.
static func of_2d(node: Node, into: Transform2D = Transform2D.IDENTITY) -> Variant:
	var box: Variant = null
	for item in Nodes.walk(node):
		var local := _local_2d(item)
		if local.size == Vector2.ZERO or _hidden(item, node):
			continue
		var there: Transform2D = into * Nodes.global_transform(item, true)
		var moved := there * local
		box = moved if box == null else box.merge(moved)
	return box


## Whether a node between `item` and `top` is invisible. `top` itself is asked for, so it counts.
static func _hidden(item: Node, top: Node) -> bool:
	while item != top:
		if item.get("visible") == false:
			return true
		item = item.get_parent()
	return false


static func _local_3d(node: Node) -> AABB:
	# The box of a particle system is the space it is drawn in, not what it shows.
	if node is GeometryInstance3D and not node is GPUParticles3D and not node is CPUParticles3D:
		return node.get_aabb()
	var box := AABB()
	if node is GridMap:
		var cells: Array = node.get_used_cells()
		for i in cells.size():
			var cell := AABB(node.map_to_local(cells[i]) - node.cell_size / 2.0, node.cell_size)
			box = cell if i == 0 else box.merge(cell)
	return box


static func _local_2d(node: Node) -> Rect2:
	if node is Sprite2D and node.texture != null:
		return node.get_rect()
	if node is AnimatedSprite2D and node.sprite_frames != null and node.sprite_frames.has_animation(node.animation):
		var texture: Texture2D = null
		if node.sprite_frames.get_frame_count(node.animation) > 0:
			texture = node.sprite_frames.get_frame_texture(node.animation, node.frame)
		if texture != null:
			var size := texture.get_size()
			return Rect2(node.offset - (size / 2.0 if node.centered else Vector2.ZERO), size)
	if node is Polygon2D and not node.polygon.is_empty():
		var rect := Rect2(node.polygon[0] + node.offset, Vector2.ZERO)
		for point: Vector2 in node.polygon:
			rect = rect.expand(point + node.offset)
		return rect
	if node is MeshInstance2D and node.mesh != null:
		var box: AABB = node.mesh.get_aabb()
		return Rect2(box.position.x, box.position.y, box.size.x, box.size.y)
	if node is TileMapLayer and node.tile_set != null:
		var used: Rect2i = node.get_used_rect()
		var cell := Vector2(node.tile_set.tile_size)
		return Rect2(Vector2(used.position) * cell, Vector2(used.size) * cell)
	return Rect2()
