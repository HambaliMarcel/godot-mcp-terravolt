@tool
extends RefCounted

## Every handler. The editor and headless Godot use the same ones.

const Dispatcher := preload("../dispatcher.gd")
const Game := preload("../services/game.gd")

const _SCRIPTS := [
	preload("analysis.gd"),
	preload("animation.gd"),
	preload("animation_tree.gd"),
	preload("asset.gd"),
	preload("audio.gd"),
	preload("editor.gd"),
	preload("export.gd"),
	preload("input.gd"),
	preload("navigation.gd"),
	preload("node.gd"),
	preload("particle.gd"),
	preload("physics.gd"),
	preload("profile.gd"),
	preload("project.gd"),
	preload("refactor.gd"),
	preload("resource.gd"),
	preload("runtime.gd"),
	preload("scene.gd"),
	preload("scene_3d.gd"),
	preload("script.gd"),
	preload("shader.gd"),
	preload("signal.gd"),
	preload("template.gd"),
	preload("testing.gd"),
	preload("theme_ui.gd"),
	preload("tilemap.gd"),
]


static func create(dispatcher: Dispatcher, game: Game) -> Array:
	return _SCRIPTS.map(func(script: GDScript) -> RefCounted: return script.new(dispatcher, game))
