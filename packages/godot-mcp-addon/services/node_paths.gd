@tool
extends RefCounted

## Keeps the paths in a scene right when a node is renamed or moved: properties that hold a node path,
## and the tracks of animations.

const SceneEdit := preload("scene_edit.gd")

var _root: Node
var _node: Node
var _old_names: PackedStringArray
var _new_names: PackedStringArray


## `node` is about to become a child of `parent` with the name `name`.
func _init(root: Node, node: Node, parent: Node, name: String) -> void:
	_root = root
	_node = node
	_old_names = _names(node)
	_new_names = _names(parent)
	_new_names.append(name)


## Add the steps to `change`. Returns how many paths are updated.
func update(change: SceneEdit) -> int:
	var count := 0
	for node in _nodes(_root):
		for info in node.get_property_list():
			if info["type"] != TYPE_NODE_PATH or not info["usage"] & PROPERTY_USAGE_STORAGE:
				continue
			var path: NodePath = node.get(info["name"])
			var updated := _updated(node, path)
			if updated != path:
				change.set_property(node, info["name"], updated)
				count += 1
		if node is AnimationMixer:
			count += _update_tracks(change, node)
	return count


func _update_tracks(change: SceneEdit, mixer: AnimationMixer) -> int:
	var count := 0
	var base := mixer.get_node_or_null(mixer.root_node)
	if base == null:
		return 0
	for name in mixer.get_animation_list():
		var animation := mixer.get_animation(name)
		for track in animation.get_track_count():
			var path := animation.track_get_path(track)
			var updated := _updated(base, path)
			if updated == path:
				continue
			change.call_method(animation, &"track_set_path", [track, updated], &"track_set_path", [track, path])
			change.touch(animation)
			count += 1
	return count


## `path` as seen from `from` once the node has moved.
func _updated(from: Node, path: NodePath) -> NodePath:
	if path.is_empty() or path.is_absolute():
		return path
	var target := from.get_node_or_null(NodePath(path.get_concatenated_names()))
	if target == null or not (_moves(from) or _moves(target)) or not _belongs(from) or not _belongs(target):
		return path
	var start := _future_names(from)
	var end := _future_names(target)
	var shared := 0
	while shared < start.size() and shared < end.size() and start[shared] == end[shared]:
		shared += 1
	var steps := PackedStringArray()
	for i in range(shared, start.size()):
		steps.append("..")
	steps.append_array(end.slice(shared))
	var updated := "." if steps.is_empty() else "/".join(steps)
	if path.get_subname_count() > 0:
		updated += ":" + path.get_concatenated_subnames()
	return NodePath(updated)


func _belongs(node: Node) -> bool:
	return node == _root or _root.is_ancestor_of(node)


func _moves(node: Node) -> bool:
	return node == _node or _node.is_ancestor_of(node)


func _future_names(node: Node) -> PackedStringArray:
	var names := _names(node)
	return _new_names + names.slice(_old_names.size()) if _moves(node) else names


func _names(node: Node) -> PackedStringArray:
	return [] if node == _root else str(_root.get_path_to(node)).split("/")


static func _nodes(node: Node) -> Array[Node]:
	return preload("nodes.gd").walk(node)
