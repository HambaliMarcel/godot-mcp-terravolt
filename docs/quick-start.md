# Quick start

Last updated: 25 December 2026

## 1. Install

You need Node.js 22 or newer and Godot 4.7 or 4.8.

```bash
git clone https://github.com/HambaliMarcel/godot-mcp-terravolt.git
cd godot-mcp-terravolt
npm install
```

`npm install` also builds the server.

## 2. Put the addon into your game

```bash
npm run addon -- install path/to/your/game
```

This copies the addon to `addons/terravolt_mcp` and enables it in `project.godot`. Restart the
editor if the game is open in it. A panel named Terravolt MCP then shows that the server listens,
and every call that comes in.

You can also copy `packages/godot-mcp-addon` to that folder by hand and enable the plugin in the
project settings.

To work without the editor, skip this step.

## 3. Connect your assistant

Most MCP clients take this block. Use full paths.

```json
{
  "mcpServers": {
    "godot": {
      "command": "node",
      "args": ["/path/to/godot-mcp-terravolt/packages/mcp-server/dist/index.js"],
      "env": {
        "TERRAVOLT_PROJECT_PATH": "/path/to/your/game",
        "TERRAVOLT_GODOT_BINARY": "/path/to/godot"
      }
    }
  }
}
```

| Client      | Where it goes                                                             |
| ----------- | ------------------------------------------------------------------------- |
| Cursor      | `.cursor/mcp.json` in your game, or `~/.cursor/mcp.json` for all projects |
| VS Code     | `.vscode/mcp.json`, with `servers` in place of `mcpServers`               |
| Claude Code | `.mcp.json` in your game                                                  |

Both variables are only for headless Godot. `TERRAVOLT_GODOT_BINARY` can stay out when Godot is on
the `PATH` or in one of the usual folders.

## 4. Check it

Ask the assistant to call `router_status`. It says where the next call goes and what is missing if
it can't reach Godot.

## 5. Ask for something

A few requests to start with:

- "Show me the nodes of the main scene and tell me what looks wrong."
- "Make a main menu from the template, with a button that opens level 1."
- "Add three coins to the level that give ten points each, and show the points in the HUD."
- "Play the level for ten seconds and tell me whether the enemy ever leaves its platform."
- "Which files in the project are not used anywhere?"

In the editor, look at the change and press Ctrl+S to keep it or Ctrl+Z to take it back.

## Without the editor

Close the editor, or never open it. With `TERRAVOLT_PROJECT_PATH` set, the same tools run in
headless Godot. Eight tools need the editor, such as a picture of it or undo. They say so.

Every change is written to the file at once, so commit your work first.

The first call in a project that was never opened in Godot imports its files. That can take minutes
for a big project.
