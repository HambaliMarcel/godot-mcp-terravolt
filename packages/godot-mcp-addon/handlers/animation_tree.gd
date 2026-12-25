@tool
extends "handler.gd"

## The state machines of an AnimationTree. Travelling happens in the game, in `game/animation_tree.gd`.

const _ADVANCE := ["disabled", "enabled", "auto"]
const _SWITCH := ["immediate", "sync", "at_end"]
const _TYPES := {
	"animation": "AnimationNodeAnimation",
	"state_machine": "AnimationNodeStateMachine",
	"blend_tree": "AnimationNodeBlendTree",
	"blend_space_1d": "AnimationNodeBlendSpace1D",
	"blend_space_2d": "AnimationNodeBlendSpace2D",
}


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("animation_tree.describe", _describe)
	dispatcher.add("animation_tree.add_state", _add_state)
	dispatcher.add("animation_tree.remove_state", _remove_state)
	dispatcher.add("animation_tree.add_transition", _add_transition)
	dispatcher.add("animation_tree.remove_transition", _remove_transition)
	dispatcher.add_task("animation_tree.travel", _travel)


func _describe(p: Dictionary) -> Dictionary:
	var found := node_of(p, "path", "AnimationTree")
	if not found["ok"]:
		return found
	var tree: AnimationTree = found["node"]
	var out := {"active": tree.active, "anim_player": str(tree.anim_player), "root": null, "parameters": _parameters(tree)}
	if tree.tree_root == null:
		return ok(out)
	out["root"] = _type_of(tree.tree_root)
	var graphs := []
	_collect(tree.tree_root, "", graphs)
	out["graphs"] = graphs
	return ok(out)


static func _parameters(tree: AnimationTree) -> Dictionary:
	var out := {}
	for info in tree.get_property_list():
		var name: String = info["name"]
		if not name.begins_with("parameters/") or name.get_file() in ["current_length", "current_position", "current_delta"]:
			continue
		if info["type"] != TYPE_OBJECT:
			out[name] = Values.to_json(tree.get(name))
	return out


## Add `node` and the nodes inside of it to `graphs`, each with its path.
static func _collect(node: AnimationNode, path: String, graphs: Array) -> void:
	var inner := {}
	var graph := {"path": path, "type": _type_of(node)}
	if node is AnimationNodeStateMachine:
		var states := []
		for name: StringName in node.get_node_list():
			if not name in [&"Start", &"End"]:
				inner[name] = node.get_node(name)
				states.append(_state(name, inner[name], node.get_node_position(name)))
		var transitions := []
		for i in node.get_transition_count():
			var transition: AnimationNodeStateMachineTransition = node.get_transition(i)
			var entry := {
				"from": node.get_transition_from(i),
				"to": node.get_transition_to(i),
				"advance_mode": _ADVANCE[transition.advance_mode],
				"switch_mode": _SWITCH[transition.switch_mode],
				"xfade_time": transition.xfade_time,
			}
			if not transition.advance_condition.is_empty():
				entry["advance_condition"] = transition.advance_condition
			if not transition.advance_expression.is_empty():
				entry["advance_expression"] = transition.advance_expression
			transitions.append(entry)
		graph["states"] = states
		graph["transitions"] = transitions
	elif node is AnimationNodeBlendTree:
		var nodes := []
		for name: StringName in node.get_node_list():
			inner[name] = node.get_node(name)
			nodes.append(_state(name, inner[name], node.get_node_position(name)))
		var connections := []
		var raw: Array = node.get("node_connections")
		for i in range(0, raw.size(), 3):
			connections.append({"to": raw[i], "input": raw[i + 1], "from": raw[i + 2]})
		graph["nodes"] = nodes
		graph["connections"] = connections
	elif node is AnimationNodeBlendSpace1D or node is AnimationNodeBlendSpace2D:
		var points := []
		for i in node.get_blend_point_count():
			var point: AnimationRootNode = node.get_blend_point_node(i)
			var entry := _state(StringName(str(i)), point, Vector2.ZERO)
			entry["position"] = Values.to_json(node.get_blend_point_position(i))
			points.append(entry)
		graph["points"] = points
	else:
		return
	graphs.append(graph)
	for name: StringName in inner:
		_collect(inner[name], str(name) if path.is_empty() else "%s/%s" % [path, name], graphs)


static func _state(name: StringName, node: AnimationNode, position: Vector2) -> Dictionary:
	var out := {"name": name, "type": _type_of(node), "position": Values.to_json(position)}
	if node is AnimationNodeAnimation:
		out["animation"] = node.animation
	return out


static func _type_of(node: AnimationNode) -> String:
	var type: Variant = _TYPES.find_key(node.get_class())
	return node.get_class() if type == null else type


## The tree of `path` and the state machine `machine` names, as `"tree"` and `"machine"`. With `create` a
## tree without a root gets one, which the caller has to add to the scene (`"new_root"`).
func _machine(p: Dictionary, create: bool = false) -> Dictionary:
	var found := node_of(p, "path", "AnimationTree")
	if not found["ok"]:
		return found
	var tree: AnimationTree = found["node"]
	var path: String = p.get("machine", "")
	var node: AnimationNode = tree.tree_root
	found["new_root"] = node == null and create and path.is_empty()
	if found["new_root"]:
		node = AnimationNodeStateMachine.new()
	for part in path.split("/", false):
		if not node is AnimationNodeStateMachine or not node.has_node(part):
			return fail("animation_tree.machine_not_found", "There is no state machine %s in the tree." % path)
		node = node.get_node(part)
	if not node is AnimationNodeStateMachine:
		return fail(
			"animation_tree.not_a_state_machine",
			"This needs a state machine, and %s is not one." % ("the root" if path.is_empty() else path)
		)
	var file := node.resource_path
	if file.contains("::") and file.get_slice("::", 0) != workspace.scene_path():
		return fail("resource.read_only", "It belongs to %s, so change it in that scene." % file.get_slice("::", 0))
	found["tree"] = tree
	found["machine"] = node
	return found


func _add_state(p: Dictionary) -> Dictionary:
	var found := _machine(p, true)
	if not found["ok"]:
		return found
	var tree: AnimationTree = found["tree"]
	var machine: AnimationNodeStateMachine = found["machine"]
	var name: String = p["name"]
	if name.validate_node_name() != name:
		return fail("value.invalid", "%s is not a name for a state. Leave out / : . %% and quotes." % name)
	if machine.has_node(name):
		return fail("animation_tree.state_exists", "There is a state %s already." % name)
	if p.has("animation") == p.has("type"):
		return fail("protocol.invalid_params", "Give either an animation or a type.")

	var node: AnimationRootNode
	if p.has("animation"):
		var animation: String = p["animation"]
		var player := tree.get_node_or_null(tree.anim_player) as AnimationPlayer
		if not tree.has_animation(animation) and (player == null or not player.has_animation(animation)):
			return fail(
				"animation.not_found",
				"There is no animation %s. Set anim_player of the tree to an AnimationPlayer that has it." % animation
			)
		node = AnimationNodeAnimation.new()
		node.animation = animation
	else:
		node = ClassDB.instantiate(_TYPES[p["type"]])

	var count := machine.get_node_list().size() - 2
	var position := Vector2(350 + 200 * (count % 4), 100 + 120 * (count / 4))
	if p.has("position"):
		var given := Values.convert_to(p["position"], {"name": "position", "type": TYPE_VECTOR2})
		if not given["ok"]:
			return given
		position = given["result"]

	var change := workspace.edit("Add state %s" % name)
	if found["new_root"]:
		machine.add_node(name, node, position)
		change.set_property(tree, &"tree_root", machine)
	else:
		change.call_method(machine, &"add_node", [name, node, position], &"remove_node", [name])
		change.touch(machine)
	change.commit()
	return ok({"state": name, "type": _type_of(node), "created_root": found["new_root"]})


func _remove_state(p: Dictionary) -> Dictionary:
	var found := _machine(p)
	if not found["ok"]:
		return found
	var machine: AnimationNodeStateMachine = found["machine"]
	var name: String = p["name"]
	if name in ["Start", "End"] or not machine.has_node(name):
		return fail("animation_tree.state_not_found", "There is no state %s that can be removed." % name)
	var change := workspace.edit("Remove state %s" % name)
	var removed := []
	for i in machine.get_transition_count():
		var from := machine.get_transition_from(i)
		var to := machine.get_transition_to(i)
		if from == StringName(name) or to == StringName(name):
			removed.append({"from": from, "to": to})
			change.call_method(
				machine, &"remove_transition", [from, to], &"add_transition", [from, to, machine.get_transition(i)]
			)
	change.call_method(
		machine, &"remove_node", [name], &"add_node", [name, machine.get_node(name), machine.get_node_position(name)]
	)
	change.touch(machine)
	change.commit()
	return ok({"removed": name, "removed_transitions": removed})


static func _transition_index(machine: AnimationNodeStateMachine, from: String, to: String) -> int:
	for i in machine.get_transition_count():
		if machine.get_transition_from(i) == StringName(from) and machine.get_transition_to(i) == StringName(to):
			return i
	return -1


func _add_transition(p: Dictionary) -> Dictionary:
	var found := _machine(p)
	if not found["ok"]:
		return found
	var machine: AnimationNodeStateMachine = found["machine"]
	var from: String = p["from"]
	var to: String = p["to"]
	for state: String in [from, to]:
		if not machine.has_node(state):
			return fail(
				"animation_tree.state_not_found",
				"There is no state %s." % state,
				{"states": Array(machine.get_node_list())}
			)
	if from == to or from == "End" or to == "Start":
		return fail("value.invalid", "A transition leads to another state, never out of End or into Start.")
	if _transition_index(machine, from, to) >= 0:
		return fail("animation_tree.transition_exists", "%s already leads to %s." % [from, to])

	var transition := AnimationNodeStateMachineTransition.new()
	var automatic: bool = p.has("advance_condition") or p.has("advance_expression")
	var advance := _ADVANCE.find(p.get("advance_mode", "auto" if automatic else "enabled"))
	transition.advance_mode = advance as AnimationNodeStateMachineTransition.AdvanceMode
	var switching := _SWITCH.find(p.get("switch_mode", "immediate"))
	transition.switch_mode = switching as AnimationNodeStateMachineTransition.SwitchMode
	transition.xfade_time = p.get("xfade_time", 0.0)
	transition.advance_condition = p.get("advance_condition", "")
	transition.advance_expression = p.get("advance_expression", "")
	var change := workspace.edit("Add transition")
	change.call_method(machine, &"add_transition", [from, to, transition], &"remove_transition", [from, to])
	change.touch(machine)
	change.commit()
	return ok({"from": from, "to": to, "advance_mode": _ADVANCE[transition.advance_mode]})


func _remove_transition(p: Dictionary) -> Dictionary:
	var found := _machine(p)
	if not found["ok"]:
		return found
	var machine: AnimationNodeStateMachine = found["machine"]
	var from: String = p["from"]
	var to: String = p["to"]
	var index := _transition_index(machine, from, to)
	if index < 0:
		return fail("animation_tree.transition_not_found", "There is no transition from %s to %s." % [from, to])
	var change := workspace.edit("Remove transition")
	change.call_method(
		machine, &"remove_transition", [from, to], &"add_transition", [from, to, machine.get_transition(index)]
	)
	change.touch(machine)
	change.commit()
	return ok({"removed": {"from": from, "to": to}})


func _travel(p: Dictionary, call: RefCounted) -> Dictionary:
	return await game.request("animation_tree.travel", p, call, int(p.get("wait_ms", 100)) + 10_000)
