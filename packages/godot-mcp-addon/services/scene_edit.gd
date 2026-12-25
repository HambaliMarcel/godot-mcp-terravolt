@tool
extends RefCounted

## One change to the open scene, made of several steps. In the editor it is a single undo step, in
## headless Godot it is applied directly. Nothing happens before `commit()`.

const Files := preload("files.gd")
const Nodes := preload("nodes.gd")
const Values := preload("values.gd")

var _title: String
var _root: Node
var _undo: EditorUndoRedoManager
var _steps: Array[Callable] = []
var _files: Array[Resource] = []


func _init(title: String, root: Node, undo: EditorUndoRedoManager) -> void:
	_title = title
	_root = root
	_undo = undo


## Call `method` on `object`, and `undo_method` to take it back.
func call_method(object: Object, method: StringName, args: Array, undo_method: StringName, undo_args: Array) -> void:
	_steps.append(
		func() -> void:
			if _undo == null:
				object.callv(method, args)
				return
			_undo.callv(&"add_do_method", [object, method] + args)
			_undo.callv(&"add_undo_method", [object, undo_method] + undo_args)
	)


func set_property(object: Object, property: StringName, value: Variant) -> void:
	var before: Variant = object.get(property)
	_steps.append(
		func() -> void:
			if _undo == null:
				object.set(property, value)
				return
			_undo.add_do_property(object, property, value)
			_undo.add_undo_property(object, property, before)
	)


## Set properties from JSON. It fails, and adds no step, when one of them doesn't fit. The names can go
## into a value or a resource, as in `position:x` and `mesh:size`.
func set_properties(object: Object, values: Dictionary) -> Dictionary:
	var converted := {}
	for name: String in values:
		var value := Values.for_property(object, name, values[name])
		if not value["ok"]:
			return value
		converted[name] = value["result"]
	var changes := {}
	for name: String in converted:
		var path := NodePath(name)
		var before: Variant = object.get_indexed(path)
		if name.contains(":"):
			call_method(object, &"set_indexed", [path, converted[name]], &"set_indexed", [path, before])
			var holder: Variant = object.get(name.get_slice(":", 0))
			if holder is Resource:
				touch(holder)
		else:
			set_property(object, name, converted[name])
		changes[name] = {"before": Values.to_json(before), "after": Values.to_json(converted[name])}
	return {"ok": true, "result": changes}


## Tell that a resource is changed. One with a file of its own is saved to that file.
func touch(resource: Resource) -> void:
	if not resource.resource_path.is_empty() and not resource.resource_path.contains("::"):
		_files.append(resource)


## Add a new node to the scene. It is saved with the scene, and so are the new nodes below it.
func add_node(parent: Node, node: Node, index: int = -1) -> void:
	var owned := own_nodes(node)
	call_method(self, &"_attach", [parent, node, index, owned], &"_detach", [node, owned])
	_keep_alive(node, true)


## Take a node and everything below it out of the scene. Nodes in `keep` are about to be moved elsewhere.
## Returns the connections with the rest of the scene that this cuts, in the form of `Nodes.connections`.
func remove_node(node: Node, keep: Array[Node] = []) -> Array[Dictionary]:
	var gone := Nodes.walk(node)
	for kept in keep:
		for item in Nodes.walk(kept):
			gone.erase(item)
	var cut := Nodes.connections(_root).filter(
		func(c: Dictionary) -> bool: return (c["from"] in gone) != (c["to"] in gone)
	)
	for c: Dictionary in cut:
		var target := Callable(c["to"], c["method"]).bindv(c["binds"])
		call_method(c["from"], &"disconnect", [c["signal"], target], &"connect", [c["signal"], target, c["flags"]])
	var owned := _owned_by(node, node.owner)
	call_method(self, &"_detach", [node, owned], &"_attach", [node.get_parent(), node, node.get_index(), owned])
	_keep_alive(node, false)
	if _undo == null:
		_steps.append(node.queue_free)
	return cut


## Make connections that `remove_node` cut again, with `node` in the place of `old`. Returns the ones
## that `node` has no signal or no method for, and the ones that led to a node below `old`.
func connect_again(cut: Array[Dictionary], old: Node, node: Node) -> PackedStringArray:
	var lost := PackedStringArray()
	for c in cut:
		var from: Node = node if c["from"] == old else c["from"]
		var to: Node = node if c["to"] == old else c["to"]
		if old.is_ancestor_of(from) or old.is_ancestor_of(to) or not from.has_signal(c["signal"]) or not to.has_method(c["method"]):
			lost.append(describe_connection(c, _root))
			continue
		var target := Callable(to, c["method"]).bindv(c["binds"])
		call_method(from, &"connect", [c["signal"], target, c["flags"]], &"disconnect", [c["signal"], target])
	return lost


static func describe_connection(c: Dictionary, root: Node) -> String:
	var from: String = root.name if c["from"] == root else str(root.get_path_to(c["from"]))
	var to: String = root.name if c["to"] == root else str(root.get_path_to(c["to"]))
	return "%s.%s -> %s.%s" % [from, c["signal"], to, c["method"]]


func move_node(node: Node, parent: Node, index: int = -1) -> void:
	var owned := _owned_by(node, node.owner)
	call_method(self, &"_move", [node, parent, index, owned], &"_move", [node, node.get_parent(), node.get_index(), owned])


func commit() -> void:
	if _undo != null:
		# The steps are undone in reverse order.
		_undo.create_action(_title, UndoRedo.MERGE_DISABLE, _root, true)
		_undo.force_fixed_history()
	for step in _steps:
		step.call()
	if _undo != null:
		_undo.commit_action()
	for resource in _files:
		if _undo != null:
			EditorInterface.set_object_edited(resource, true)
		else:
			Files.save_resource(resource, resource.resource_path)


func _attach(parent: Node, node: Node, index: int, owned: Array[Node]) -> void:
	parent.add_child(node, true)
	if index >= 0:
		parent.move_child(node, index)
	if parent == _root or _root.is_ancestor_of(parent):
		for item in owned:
			item.owner = _root


func _detach(node: Node, owned: Array[Node]) -> void:
	for item in owned:
		item.owner = null
	node.get_parent().remove_child(node)


func _move(node: Node, parent: Node, index: int, owned: Array[Node]) -> void:
	_detach(node, owned)
	_attach(parent, node, index, owned)


## The undo history frees a node that is out of the scene once the step can't be repeated or undone.
func _keep_alive(node: Node, added: bool) -> void:
	if _undo == null:
		return
	_steps.append(func() -> void: _undo.add_do_reference(node) if added else _undo.add_undo_reference(node))


func _owned_by(node: Node, owner: Node) -> Array[Node]:
	var out: Array[Node] = []
	if node.owner == owner:
		out.append(node)
	for child in node.get_children():
		out.append_array(_owned_by(child, owner))
	return out


## `node` and the nodes below it that are not part of an instanced scene.
static func own_nodes(node: Node) -> Array[Node]:
	var out: Array[Node] = [node]
	for child in node.get_children():
		if node.scene_file_path.is_empty() or child.owner != node:
			out.append_array(own_nodes(child))
	return out
