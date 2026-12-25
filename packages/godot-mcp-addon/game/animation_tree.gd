extends "command.gd"

## Moves the state machine of an AnimationTree of the running game.


func do_travel(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	if not found["node"] is AnimationTree:
		return fail("node.wrong_type", "%s is a %s, not an AnimationTree." % [p["path"], found["node"].get_class()])
	var player: AnimationTree = found["node"]
	var machine: AnimationNode = player.tree_root
	var path: String = p.get("machine", "")
	for part in path.split("/", false):
		machine = machine.get_node(part) if machine is AnimationNodeStateMachine and machine.has_node(part) else null
	var prefix := "parameters/" + ("" if path.is_empty() else path + "/")
	var playback := player.get(prefix + "playback") as AnimationNodeStateMachinePlayback
	if not machine is AnimationNodeStateMachine or playback == null:
		var where := "the root" if path.is_empty() else path
		return fail("animation_tree.not_a_state_machine", "There is no state machine at %s." % where)

	if p.has("state"):
		if not machine.has_node(p["state"]):
			var states := {"states": Array(machine.get_node_list())}
			return fail("animation_tree.state_not_found", "There is no state %s." % p["state"], states)
		if not player.active:
			var hint := "The tree is not active, so it does not move. Set active to true."
			return fail("animation_tree.inactive", hint)
		playback.travel(p["state"])
	await wait(p.get("wait_ms", 100))
	return ok(
		{
			"state": playback.get_current_node(),
			"playing": playback.is_playing(),
			"travel_path": Array(playback.get_travel_path()),
			"position": playback.get_current_play_position(),
			"length": playback.get_current_length(),
		}
	)
