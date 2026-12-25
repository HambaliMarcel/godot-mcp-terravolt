extends "command.gd"

## Controls an AnimationPlayer of the running game.


func do_play(p: Dictionary) -> Dictionary:
	var found := node_of(p)
	if not found["ok"]:
		return found
	if not found["node"] is AnimationPlayer:
		return fail("node.wrong_type", "%s is a %s, not an AnimationPlayer." % [p["path"], found["node"].get_class()])
	var player: AnimationPlayer = found["node"]
	var action: String = p.get("action", "play")
	var name: String = p.get("animation", player.assigned_animation)
	if name.is_empty():
		name = player.autoplay
	if p.has("animation") and not player.has_animation(name):
		var known := {"animations": Array(player.get_animation_list())}
		return fail("animation.not_found", "The player has no animation %s." % name, known)
	if action in ["play", "seek"] and name.is_empty():
		return fail("animation.none_chosen", "Nothing was played yet. Name an animation.")
	if action == "seek" and not p.has("seek"):
		return fail("protocol.invalid_params", "The action seek needs the time in seek.")

	var speed := float(p.get("speed", 1.0))
	var backwards: bool = p.get("backwards", false)
	# Godot prints an error when the position is read while there is none, as after stop().
	var has_position := action in ["play", "seek"] or player.is_playing()
	match action:
		"play":
			player.play(name, -1.0, -speed if backwards else speed, backwards)
		"pause":
			player.pause()
		"stop":
			player.stop()
		"seek":
			if player.assigned_animation != name:
				player.assigned_animation = name
	if p.has("seek") and action != "stop":
		player.seek(p["seek"], true)
	await tree.process_frame

	var current := player.assigned_animation
	var out := {"animation": current, "playing": player.is_playing()}
	if not current.is_empty():
		if action == "stop":
			out["position"] = 0.0
		elif has_position:
			out["position"] = player.current_animation_position
		out["length"] = player.get_animation(current).length
		out["speed"] = player.get_playing_speed()
	return ok(out)
