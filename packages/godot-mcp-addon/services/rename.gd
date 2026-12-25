@tool
extends RefCounted

## Renaming a name in the code of scripts, and where scenes and resources store it.

const Files := preload("files.gd")
const CodeFiles := preload("code_files.gd")

static var _section := RegEx.create_from_string(
	"^\\[(gd_scene|gd_resource|ext_resource|sub_resource|resource|node|connection|editable)\\b"
)
static var _attribute := RegEx.create_from_string("(\\w+)=(\"[^\"]*\"|ExtResource\\([^)]*\\))")
static var _node_path := RegEx.create_from_string("(?<![\\w)\\]]|[\\w)\\]] )[$%](?:\"[^\"\\n]*\"|[\\w%]+(?:/[\\w%]+)*)")


## Where the code of a script uses `name`. Node paths such as `$name` are not uses.
static func uses(path: String, text: String, name: String) -> Array[int]:
	var code := CodeFiles.code_only(path, text)
	for found in _node_path.search_all(code):
		var gap := " ".repeat(found.get_string().length())
		code = code.substr(0, found.get_start()) + gap + code.substr(found.get_end())
	var out: Array[int] = []
	for found in RegEx.create_from_string("\\b%s\\b" % name).search_all(code):
		out.append(found.get_start())
	return out


static func replace_at(text: String, positions: Array[int], length: int, with: String) -> String:
	for i in range(positions.size() - 1, -1, -1):
		text = text.substr(0, positions[i]) + with + text.substr(positions[i] + length)
	return text


## What the scenes of the project hold that belongs to the member `name` of one of the `scripts`:
## `{"nodes": {scene: {node path: true}}, "tracks": {animation resource path: {track: true}}}`.
static func scene_uses(scripts: PackedStringArray, name: String) -> Dictionary:
	var nodes := {}
	var tracks := {}
	for scene_path in Files.list(["tscn"]):
		var scene := load(scene_path) as PackedScene
		var root: Node = null if scene == null else scene.instantiate()
		if root == null:
			continue
		var todo: Array[Node] = [root]
		while not todo.is_empty():
			var node: Node = todo.pop_back()
			todo.append_array(node.get_children())
			if _has_script(node, scripts):
				if not nodes.has(scene_path):
					nodes[scene_path] = {}
				nodes[scene_path][str(root.get_path_to(node))] = true
			if node is AnimationPlayer:
				_animation_uses(node, scripts, name, tracks)
		root.free()
	return {"nodes": nodes, "tracks": tracks}


static func _has_script(node: Node, scripts: PackedStringArray) -> bool:
	var script: Script = null if node == null else node.get_script()
	while script != null:
		if script.resource_path in scripts:
			return true
		script = script.get_base_script()
	return false


static func _animation_uses(player: AnimationPlayer, scripts: PackedStringArray, name: String, out: Dictionary) -> void:
	var base := player.get_node_or_null(player.root_node)
	if base == null:
		return
	for animation_name in player.get_animation_list():
		var animation := player.get_animation(animation_name)
		for track in animation.get_track_count():
			var path := animation.track_get_path(track)
			var named := path.get_subname_count() > 0 and path.get_subname(0) == name
			if animation.track_get_type(track) == Animation.TYPE_METHOD:
				named = range(animation.track_get_key_count(track)).any(
					func(key: int) -> bool: return animation.method_track_get_name(track, key) == name
				)
			if named and _has_script(base.get_node_or_null(NodePath(path.get_concatenated_names())), scripts):
				if not out.has(animation.resource_path):
					out[animation.resource_path] = {}
				out[animation.resource_path][track] = true


## The text of a scene or resource file with `from` renamed to `to` wherever it stands for that member.
static func in_resource(
	path: String, text: String, scripts: PackedStringArray, from: String, to: String, found: Dictionary
) -> String:
	var nodes: Dictionary = found["nodes"].get(path, {})
	var externals := {}
	var lines := text.split("\n")
	var scripted := false
	var animation := ""
	var track := -1
	for i in lines.size():
		var line := lines[i]
		var header := _section.search(line)
		if header != null:
			var attributes := _attributes(line)
			var kind := header.get_string(1)
			scripted = false
			animation = ""
			track = -1
			match kind:
				"ext_resource":
					externals[attributes.get("id", "")] = attributes.get("path", "")
				"node":
					scripted = nodes.has(_path_in_scene(attributes))
				"sub_resource":
					animation = "%s::%s" % [path, attributes.get("id", "")]
				"resource":
					animation = path
				"connection":
					if nodes.has(attributes.get("from", "")):
						lines[i] = lines[i].replace(' signal="%s"' % from, ' signal="%s"' % to)
					if nodes.has(attributes.get("to", "")):
						lines[i] = lines[i].replace(' method="%s"' % from, ' method="%s"' % to)
			continue
		if line.begins_with("script = ExtResource("):
			scripted = scripted or externals.get(line.get_slice('"', 1), "") in scripts
		elif scripted and line.begins_with(from + " = "):
			lines[i] = to + line.substr(from.length())
		if line.begins_with("tracks/"):
			track = int(line.get_slice("/", 1))
		if found["tracks"].get(animation, {}).has(track):
			lines[i] = lines[i].replace('"method": &"%s"' % from, '"method": &"%s"' % to)
			if lines[i].contains("/path = NodePath("):
				lines[i] = lines[i].replace(':%s"' % from, ':%s"' % to).replace(":%s:" % from, ":%s:" % to)
	return "\n".join(lines)


static func _attributes(header: String) -> Dictionary:
	var out := {}
	for found in _attribute.search_all(header):
		out[found.get_string(1)] = found.get_string(2).trim_prefix('"').trim_suffix('"')
	return out


static func _path_in_scene(attributes: Dictionary) -> String:
	if not attributes.has("parent"):
		return "."
	var parent: String = attributes["parent"]
	return attributes.get("name", "") if parent == "." else parent.path_join(attributes.get("name", ""))
