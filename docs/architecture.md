# Architecture

Last updated: 25 December 2026

```text
MCP client
    |  MCP over stdio
packages/mcp-server
    |                         \
    |  WebSocket               \  TCP
the addon in the open editor    the same addon code in headless Godot
    |                           |
    |  TCP                      |  TCP
the running game                the running game, without a window
```

## The path of a call

1. The client calls `node_add`. The server looks up `node.add` in the catalog and checks the
   parameters.
2. If an editor is connected, the call goes there. If not, the server starts headless Godot with
   `headless/headless_driver.gd` and sends it there. An editor that is open but refuses or does not
   answer is an error: two Godots must never write to the same project.
3. `dispatcher.gd` checks the parameters again and runs the handler.
4. The handler changes the scene through a workspace. In the editor that makes an undo step, in
   headless Godot it saves the file. When the handler fails, the change is dropped.
5. The answer is `{ "ok": true, "ran_in": "editor", "result": { ... } }`, or
   `{ "ok": false, "error": "node.type_unknown", "hint": "..." }`.

Godot reads class names, autoloads and changed scripts only when it starts. When one of them
changed, headless Godot refuses the call, and the server starts it again and repeats the call.

## The catalog

`packages/godot-mcp-addon/catalog` has one JSON file for each group of tools, with the title, the
description and the parameters of every tool. It is the only place where a tool is described. The
server publishes it to the client, the addon checks parameters with it, and `docs/tools.md` is
written from it. Both sides compare a hash of these files, so a mismatch between them shows up in
`router_status`.

## The server

| Folder in `packages/mcp-server/src` | What it does                                                 |
| ----------------------------------- | ------------------------------------------------------------ |
| `config.ts`                         | Reads the options                                            |
| `catalog.ts`                        | Reads the catalog                                            |
| `router.ts`                         | Puts the parts together and serves MCP                       |
| `rpc_channel.ts`                    | Matches answers to requests, with time limits and cancelling |
| `editor/`                           | Keeps the connection to the editor                           |
| `headless/`                         | Finds, starts, restarts and ends headless Godot              |
| `tools/`                            | Decides where a call runs and shapes the answer              |

## The addon

| Path in `packages/godot-mcp-addon`       | What it does                                                                     |
| ---------------------------------------- | -------------------------------------------------------------------------------- |
| `main.gd`, `mcp_server.gd`, `editor_ui/` | The plugin: the WebSocket server and the panel                                   |
| `headless/`                              | The same without an editor                                                       |
| `dispatcher.gd`                          | Checks a request and runs its handler                                            |
| `handlers/`                              | One file for each group of tools                                                 |
| `services/`                              | What the handlers share, such as reading values, finding nodes and saving scenes |
| `game/`, `autoloads/`                    | What runs inside the game: reading nodes, sending input, taking pictures         |
| `templates/`, `presets/`                 | The ready-made parts                                                             |

## Add a tool

1. Describe it in `catalog/<group>.json`. Set `readOnly` when it changes nothing and `editorOnly`
   when it can't work without the editor.
2. Write the handler in `handlers/<group>.gd` and register it with `dispatcher.add`. Answer with
   `ok(...)` or with `fail(symbol, hint)`, where the hint says what to do.
3. Add a test in `tests/addon/<group>.test.mjs`.
4. Run `npm run docs:tools`.

The server needs no change.

## Tests

| Command              | What it covers                                                                                     | Needs                                    |
| -------------------- | -------------------------------------------------------------------------------------------------- | ---------------------------------------- |
| `npm test`           | The server and the scripts on their own                                                            | Node.js                                  |
| `npm run test:godot` | Every group of tools in headless Godot, the panel and undo in the editor, and the server with both | Godot, named in `TERRAVOLT_GODOT_BINARY` |

The tests work on copies of `tests/fixtures/game` in the folder for temporary files.
