# Troubleshooting

Last updated: 25 December 2026

Ask the assistant to call `router_status` first. It says whether the editor was found, whether
headless Godot can start and what is missing.

| What you see                                 | What to do                                                                                                                                                                                                                              |
| -------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `transport.not_connected`                    | No editor with the addon was found. Open the project in Godot and enable the plugin Terravolt MCP. To work without the editor, set `TERRAVOLT_PROJECT_PATH`, and `TERRAVOLT_GODOT_BINARY` if Godot isn't found by itself.               |
| `transport.unauthorized`                     | The token does not fit. The editor and the assistant have to run as the same user. If you set `TERRAVOLT_TOKEN`, set the same value for both.                                                                                           |
| `transport.no_answer`                        | The editor is open but busy: it imports files or shows a dialog. An addon from an older version also looks like this, so install it again.                                                                                              |
| `transport.peer_busy`                        | Too many programs are connected. Close one, or raise `server/max_clients`.                                                                                                                                                              |
| "Port 6505 is taken" in the panel            | Another editor uses the port. Give this project another one, see [settings](settings.md).                                                                                                                                               |
| `dispatch.timeout`                           | The call took longer than allowed. Look whether the change was made before you repeat it. The first call in a project that was never opened in Godot also imports its files, so open it once in Godot, or raise `--request-timeout-ms`. |
| `headless.start_timeout`                     | Godot starts slowly. Raise `--headless-boot-timeout-ms`.                                                                                                                                                                                |
| `headless.start_failed`                      | Godot ended right away. The hint has its last lines.                                                                                                                                                                                    |
| `editor.not_available`                       | This tool works only in the editor.                                                                                                                                                                                                     |
| `scene.file_not_loaded`                      | Something the scene needs has an error, for example a script. The scene is not saved, because Godot would drop that part. Fix the file that is named first.                                                                             |
| "from different versions" in `router_status` | The addon in the project is older than the server. Run `npm run addon -- install <game>` again and restart the editor.                                                                                                                  |
| The tools are missing in the assistant       | Run `node packages/mcp-server/dist/index.js --print-config`. If that fails, run `npm install` again.                                                                                                                                    |

## Logs

- The server writes to stderr. Most MCP clients keep that in their own log.
- The addon writes to `user://mcp_log.txt` in the project. The button Open log in the panel shows
  it.
- `runtime_log_tail` returns what the game printed, `editor_error_log_tail` what Godot printed.

## Report a problem

[Open an issue](https://github.com/HambaliMarcel/godot-mcp-terravolt/issues/new/choose) with the
version of Godot, the answer of `router_status`, the name of the tool and what you gave it.
