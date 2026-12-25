# Settings

Last updated: 25 December 2026

## The server

Every option can be given on the command line or in the environment. The command line wins.

| Option                       | Environment                          | Default     | What it does                                                                                        |
| ---------------------------- | ------------------------------------ | ----------- | --------------------------------------------------------------------------------------------------- |
| `--project`                  | `TERRAVOLT_PROJECT_PATH`             |             | The project for headless Godot                                                                      |
| `--godot-binary`             | `TERRAVOLT_GODOT_BINARY`             | searched    | The Godot 4 executable for headless Godot. Without it, `PATH` and the usual folders are searched    |
| `--categories`               | `TERRAVOLT_CATEGORIES`               | all         | Offer only these groups of tools, such as `scene,node,script`                                       |
| `--read-only`                | `TERRAVOLT_READ_ONLY`                | off         | Offer only tools that change nothing                                                                |
| `--godot-host`               | `TERRAVOLT_GODOT_HOST`               | `127.0.0.1` | Where the editor listens                                                                            |
| `--godot-port`               | `TERRAVOLT_GODOT_PORT`               | `6505`      | The port of the editor                                                                              |
| `--request-timeout-ms`       | `TERRAVOLT_REQUEST_TIMEOUT_MS`       | `60000`     | How long a call may take. Tools that take longer by nature, such as an export, have their own limit |
| `--headless-boot-timeout-ms` | `TERRAVOLT_HEADLESS_BOOT_TIMEOUT_MS` | `30000`     | How long headless Godot may take to start                                                           |
| `--log-level`                | `TERRAVOLT_LOG_LEVEL`                | `info`      | `debug`, `info`, `warn` or `error`. The log goes to stderr, one JSON object per line                |
|                              | `TERRAVOLT_TOKEN`                    |             | The token for the editor, when you want to set it yourself. Set the same for the editor             |
|                              | `TERRAVOLT_ADB`                      | searched    | The `adb` program, for installing a game on an Android device                                       |

`--print-config` prints the settings in use and exits.

170 tools take room in what the assistant can keep in mind. When you only work on levels, for
example, `TERRAVOLT_CATEGORIES=scene,node,tilemap,script,runtime` makes that room smaller. The
groups are the headings in the [tool list](tools.md).

## The addon

In the editor under Project, Project Settings, Terravolt MCP:

| Setting                         | Default     | What it does                                                                   |
| ------------------------------- | ----------- | ------------------------------------------------------------------------------ |
| `server/port`                   | `6505`      | The port to listen on. The server has to use the same                          |
| `server/bind_address`           | `127.0.0.1` | The address to listen on. Leave it, unless the server runs on another computer |
| `server/max_clients`            | `8`         | How many programs may be connected at the same time                            |
| `server/start_with_editor`      | on          | Listen as soon as the editor is open                                           |
| `security/allow_execute_script` | off         | Let the assistant run code inside the editor                                   |

Two editors at the same time need two ports. Give each project its own port, and each server the
port of its project.

The addon writes what it does to `user://mcp_log.txt`. The panel has a button that opens it.

## For one call

Most tools take `_mode`:

| Value      | Where the call runs                                              |
| ---------- | ---------------------------------------------------------------- |
| `auto`     | In the editor when one is open, otherwise in headless Godot      |
| `editor`   | Only in the editor                                               |
| `headless` | Always in headless Godot, for example to run something alongside |

Don't change the same scene in both at the same time. The editor doesn't know about the change and
writes over it when it saves.
