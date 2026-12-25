# Overview

Last updated: 25 December 2026

## What this is

An MCP server and a Godot addon. Together they give an AI assistant hands inside a Godot 4 project:
it can look at scenes, change them, write scripts, run the game and see what happened.

It is for people who make games with Godot and want an assistant that does the work in the project
instead of describing it. The assistant can be any program that speaks MCP, such as Cursor, Claude
Code or VS Code.

## How it works

The assistant starts the MCP server and calls its tools. Every call goes to one of two places:

- **The editor**, when the project is open there with the addon enabled. A change is part of the
  undo history. It is saved with `scene_save`, or by you.
- **Headless Godot**, when no editor is open. The server starts Godot without a window, keeps it for
  the next calls and ends it when the assistant leaves. A change is saved at once.

Both run the same code, so a tool behaves the same way in both. The answer says where it ran.

The tools that need a running game talk to a small script inside it. The game can run in a window,
started from the editor, or in the background without one.

## Files

| Path                                 | What it is                                                   |
| ------------------------------------ | ------------------------------------------------------------ |
| `packages/mcp-server`                | The MCP server, in TypeScript                                |
| `packages/godot-mcp-addon`           | The addon, in GDScript                                       |
| `packages/godot-mcp-addon/catalog`   | The description of every tool. The server reads it from here |
| `packages/godot-mcp-addon/templates` | The ready-made parts                                         |
| `examples/build-a-game.mjs`          | Builds a small game with tool calls only                     |
| `scripts`                            | Installs the addon, writes the tool list                     |
| `tests`                              | Tests that run every group of tools in a real Godot          |

[Architecture](architecture.md) goes into detail.

## Privacy and safety

- Nothing leaves your computer through this project. What the assistant itself sends to its provider
  is up to that program.
- The editor listens on `127.0.0.1` only. A program has to know the token that the addon writes to
  `~/.terravolt-mcp` at each start, and that folder belongs to your user.
- File paths have to stay inside the project.
- The tool that runs code in the editor is off until you allow it. See [settings](settings.md).
- The assistant can still write a script and start the game, so it can run code that way. Work in a
  project that is under version control.

## Limits

- Tested with Godot 4.7.2 and 4.8. The addon can't load in anything older than 4.6.
- C# files can be read and written, but they are not compiled or checked.
- Pictures of the game need a window. A game in the background has none.
- Starting headless Godot again ends a game that runs in the background. It starts again when a
  script was changed outside of the tools.
- One server works on one project at a time.
