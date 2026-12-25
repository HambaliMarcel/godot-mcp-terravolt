extends RefCounted

## Base of the commands that run inside the game. `runtime.navigate` is `do_navigate` in `runtime.gd`: it
## takes the parameters, may wait with `await`, and returns `ok(...)` or `fail(...)`.

const Errors := preload("../errors.gd")
const Nodes := preload("../services/nodes.gd")
const Values := preload("../services/values.gd")

var bridge: Node
var tree: SceneTree


func _init(p_bridge: Node) -> void:
	bridge = p_bridge
	tree = p_bridge.get_tree()


static func ok(result: Variant) -> Dictionary:
	return {"ok": true, "result": result}


static func fail(symbol: String, hint: String, context: Dictionary = {}) -> Dictionary:
	return Errors.fail(symbol, hint, context)


## A node of the running game. The path starts at `/root` or at the current scene.
func find(path: String) -> Node:
	var node := Nodes.find(tree.root, path)
	if node == null and tree.current_scene != null:
		node = Nodes.find(tree.current_scene, path)
	return node


## The node that the parameter `key` names, as `{"ok": true, "node": Node}`.
func node_of(p: Dictionary, key: String = "path") -> Dictionary:
	var node := find(str(p.get(key, "")))
	if node == null:
		return fail("scene.node_path_not_found", "The running game has no node %s." % p.get(key), {"path": p.get(key)})
	return {"ok": true, "node": node}


## Wait in real time, also while the game is paused or slowed down.
func wait(milliseconds: float) -> void:
	await tree.create_timer(milliseconds / 1000.0, true, false, true).timeout
