@tool
extends "handler.gd"

## The animations of an AnimationPlayer. Targets are paths in the scene, the tracks store them relative
## to the root node of the player. Playing happens in the game, in `game/animation.gd`.

const Keys := preload("../services/animation_keys.gd")

const _LOOPS := ["none", "linear", "pingpong"]


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("animation.list", _list)
	dispatcher.add("animation.get", _get_animation)
	dispatcher.add("animation.create", _create)
	dispatcher.add("animation.add_track", _add_track)
	dispatcher.add("animation.set_keyframes", _set_keyframes)
	dispatcher.add_task("animation.play", _play)


func _list(p: Dictionary) -> Dictionary:
	var scene := node_of(p, "path", "AnimationPlayer") if p.has("path") else scene_of(p)
	if not scene["ok"]:
		return scene
	var nodes: Array = [scene["node"]] if p.has("path") else Nodes.walk(scene["root"])
	var players := []
	for player: Node in nodes.filter(func(n: Node) -> bool: return n is AnimationPlayer):
		var animations := []
		for name: String in player.get_animation_list():
			var animation: Animation = player.get_animation(name)
			animations.append(
				{
					"name": name,
					"length": animation.length,
					"loop": _LOOPS[animation.loop_mode],
					"tracks": animation.get_track_count(),
				}
			)
		players.append(
			{
				"path": Nodes.path_of(scene["root"], player),
				"root_node": str(player.root_node),
				"autoplay": player.autoplay,
				"libraries": Array(player.get_animation_library_list()).map(str),
				"animations": animations,
			}
		)
	return ok({"scene": workspace.scene_path(), "players": players})


## The player of `path`, and with `with_animation` also the animation the request names.
func _player(p: Dictionary, with_animation: bool = true) -> Dictionary:
	var found := node_of(p, "path", "AnimationPlayer")
	if not found["ok"] or not with_animation:
		return found
	var player: AnimationPlayer = found["node"]
	var name: String = p["animation"]
	if not player.has_animation(name):
		return fail(
			"animation.not_found",
			"The player has no animation %s. Create it with animation_create." % name,
			{"animations": Array(player.get_animation_list())}
		)
	found["animation"] = player.get_animation(name)
	found["tracks_from"] = player.get_node_or_null(player.root_node)
	return found


func _get_animation(p: Dictionary) -> Dictionary:
	var found := _player(p)
	if not found["ok"]:
		return found
	var animation: Animation = found["animation"]
	var tracks := []
	for i in animation.get_track_count():
		tracks.append(Keys.describe(animation, i, found["root"], found["tracks_from"]))
	return ok(
		{
			"animation": p["animation"],
			"length": animation.length,
			"loop": _LOOPS[animation.loop_mode],
			"step": animation.step,
			"tracks": tracks,
		}
	)


func _create(p: Dictionary) -> Dictionary:
	var found := _player(p, false)
	if not found["ok"]:
		return found
	var player: AnimationPlayer = found["node"]
	var full: String = p["animation"]
	var library_name := full.get_slice("/", 0) if full.contains("/") else ""
	var name := full.trim_prefix(library_name + "/")
	if name.is_empty() or name.validate_node_name() != name or name.contains(","):
		return fail("value.invalid", "%s is not a name for an animation. Leave out / : . , [ and quotes." % name)
	if player.has_animation(full) and not p.get("overwrite", false):
		return fail("animation.name_exists", "The player already has %s. Set overwrite to replace it." % full)

	var animation := Animation.new()
	animation.loop_mode = _LOOPS.find(p.get("loop", "none")) as Animation.LoopMode
	if p.has("step"):
		animation.step = p["step"]
	var last := 0.0
	for spec: Dictionary in p.get("tracks", []):
		var added := Keys.add_track(animation, spec, found["root"], player.get_node_or_null(player.root_node))
		if not added["ok"]:
			return added
		last = maxf(last, added["last_time"])
	animation.length = p.get("length", last if last > 0 else 1.0)
	var late := _after_end(animation)
	if not late.is_empty():
		return late

	var library: AnimationLibrary = null
	if player.has_animation_library(library_name):
		library = player.get_animation_library(library_name)
		var owned := _own(library)
		if not owned["ok"]:
			return owned
	var change := workspace.edit("Create animation %s" % full)
	if library == null:
		library = AnimationLibrary.new()
		library.add_animation(name, animation)
		change.call_method(
			player, &"add_animation_library", [library_name, library], &"remove_animation_library", [library_name]
		)
	else:
		if library.has_animation(name):
			var old := library.get_animation(name)
			change.call_method(library, &"add_animation", [name, animation], &"add_animation", [name, old])
		else:
			change.call_method(library, &"add_animation", [name, animation], &"remove_animation", [name])
		change.touch(library)
	change.commit()
	return ok({"animation": full, "length": animation.length, "tracks": animation.get_track_count()})


## A resource that lives in another scene would not be saved with this one.
func _own(resource: Resource) -> Dictionary:
	var path := resource.resource_path
	if path.contains("::") and path.get_slice("::", 0) != workspace.scene_path():
		var other := path.get_slice("::", 0)
		return fail("resource.read_only", "It belongs to %s, so change it in that scene." % other, {"path": other})
	return {"ok": true}


func _add_track(p: Dictionary) -> Dictionary:
	var found := _player(p)
	if not found["ok"]:
		return found
	var animation: Animation = found["animation"]
	var owned := _own(animation)
	if not owned["ok"]:
		return owned
	var changed: Animation = animation.duplicate()
	var added := Keys.add_track(changed, p, found["root"], found["tracks_from"])
	if not added["ok"]:
		return added
	var late := _after_end(changed)
	if not late.is_empty():
		return late
	_replace("Add animation track", animation, changed)
	return ok({"track": added["track"], "keys": changed.track_get_key_count(added["track"])})


func _set_keyframes(p: Dictionary) -> Dictionary:
	var found := _player(p)
	if not found["ok"]:
		return found
	var animation: Animation = found["animation"]
	var owned := _own(animation)
	if not owned["ok"]:
		return owned
	var track := _track_of(animation, p["track"], found["root"], found["tracks_from"])
	if not track["ok"]:
		return track
	var index: int = track["track"]
	var changed: Animation = animation.duplicate()
	if p.get("replace", false):
		for key in range(changed.track_get_key_count(index) - 1, -1, -1):
			changed.track_remove_key(index, key)
	var inserted := Keys.insert(changed, index, p["keys"], found["root"], found["tracks_from"])
	if not inserted["ok"]:
		return inserted
	changed.length = p.get("length", changed.length)
	var late := _after_end(changed)
	if not late.is_empty():
		return late
	_replace("Set keyframes", animation, changed)
	return ok({"track": index, "keys": changed.track_get_key_count(index), "length": changed.length})


## A failure when a key comes after the end, where Godot would never play it. Empty otherwise.
func _after_end(animation: Animation) -> Dictionary:
	for i in animation.get_track_count():
		var count := animation.track_get_key_count(i)
		if count > 0 and animation.track_get_key_time(i, count - 1) > animation.length + 0.0001:
			return fail(
				"animation.key_after_end",
				"A key at %s s comes after the end at %s s. Give a longer length." % [
					animation.track_get_key_time(i, count - 1), animation.length
				]
			)
	return {}


func _track_of(animation: Animation, wanted: Variant, root: Node, tracks_from: Node) -> Dictionary:
	var matching := []
	for i in animation.get_track_count():
		var target: String = Keys.target_of(animation, i, root, tracks_from)
		if wanted is String and wanted in [target, str(animation.track_get_path(i))]:
			matching.append(i)
		elif (wanted is float or wanted is int) and int(wanted) == i:
			matching.append(i)
	if matching.size() == 1:
		return {"ok": true, "track": matching[0]}
	if matching.is_empty():
		return fail("animation.track_not_found", "There is no track %s. Look at animation_get." % wanted)
	var hint := "Several tracks have the target %s. Give the index." % wanted
	return fail("animation.track_ambiguous", hint, {"tracks": matching})


## Put the content of `changed` into `animation` as one undo step. The resource stays the same one.
func _replace(title: String, animation: Animation, changed: Animation) -> void:
	var change := workspace.edit(title)
	change.call_method(self, &"_copy", [changed, animation], &"_copy", [animation.duplicate(), animation])
	change.touch(animation)
	change.commit()


func _copy(from: Animation, to: Animation) -> void:
	to.clear()
	for i in from.get_track_count():
		from.copy_track(i, to)
	to.length = from.length
	to.loop_mode = from.loop_mode
	to.step = from.step


func _play(p: Dictionary, call: RefCounted) -> Dictionary:
	return await game.request("animation.play", p, call)
