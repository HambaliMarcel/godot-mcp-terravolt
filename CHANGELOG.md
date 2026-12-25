# Changelog

This project follows [Semantic Versioning](https://semver.org).

## 0.2.0, 25 December 2026

A rewrite of the server and the addon. The settings, the names of some tools and the shape of the
answers changed, so replace both together.

### Added

- Every tool of the addon is a tool of the server. Before, most of them were behind one generic
  call.
- `npm run addon` installs, links and removes the addon in a project.
- `npm run example` builds a small platformer with tool calls only and plays it.
- `--categories` and `--read-only` to offer fewer tools.
- Templates for players in 2D and 3D, a top-down player, an enemy, a HUD, a main menu, a pause menu,
  settings, dialogue and saved games. Before, most of them only described what they would do.
- `scene_validate` shows what the compiler says about each script that a scene uses.
- Tests that run every group of tools in a real Godot, for 4.7 and 4.8.

### Changed

- Godot 4.7 and 4.8, Node.js 22 or newer, and version 2 of the MCP SDK.
- 170 tools instead of 222. The ones that are gone returned made-up results, did the same as another
  tool or did nothing.
- An error has a name and a hint. The numbers are gone.
- The editor always asks for a token. The addon makes a new one at each start and the server finds
  it by itself.
- Code can only run in the editor after you allow it in the project settings.

### Fixed

- Headless Godot could save a scene without its script when the script had an error. Such a scene is
  no longer saved.
- A script that was changed outside of Godot is noticed before the next call.
- A change that fails halfway is taken back.
- Paths can't leave the project any more.
- Two calls at the same time no longer start two Godots or end each other.

### Removed

- The settings for reconnecting and heartbeats, the tools about the tools, and the macros. Templates
  take their place.
- Planning notes, reports and code maps that were made by tools.

## 0.1.0, May 2026

The first version: a server, an addon for Godot 4.6 and a way to work without the editor.
