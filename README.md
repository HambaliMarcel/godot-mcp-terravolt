# Godot MCP Terravolt

Build a Godot 4 game by telling your AI assistant what you want. It adds nodes, writes scripts,
connects signals, plays the game and checks the result, in the editor you have open or without one.

![A small platformer that was built with tool calls only](docs/images/coin-run.png)

- **In your open editor.** Changes appear while you watch, and Ctrl+Z takes them back.
- **Without the editor too.** When none is open, the same tools run in headless Godot, so they also
  work in CI.
- **It plays the game.** The assistant starts it, holds down buttons, reads any node and checks what
  happened.
- **170 tools.** Scenes, scripts, signals, animation, tile maps, physics, shaders, audio, tests,
  export and more. The [full list](docs/tools.md).
- **Ready-made parts.** Templates for players in 2D and 3D, an enemy, a HUD, menus, dialogue and
  saved games.
- **Errors that help.** Each one says what was wrong and what to try next, so the assistant can go
  on by itself.
- **Stays on your computer.** No account and no telemetry. The editor only lets in programs that
  know its token.

## Quick start

You need [Node.js](https://nodejs.org) 22 or newer and Godot 4.7 or 4.8.

```bash
git clone https://github.com/HambaliMarcel/godot-mcp-terravolt.git
cd godot-mcp-terravolt
npm install
npm run addon -- install path/to/your/game
```

Then add the server to your MCP client:

```json
{
  "mcpServers": {
    "godot": {
      "command": "node",
      "args": ["/path/to/godot-mcp-terravolt/packages/mcp-server/dist/index.js"],
      "env": { "TERRAVOLT_PROJECT_PATH": "/path/to/your/game" }
    }
  }
}
```

Open the game in Godot and ask for something:

> Add a double jump to the player. Then play the level and check that the player reaches the second
> platform.

The [quick start guide](docs/quick-start.md) has the steps in detail, also for working without the
editor.

## Try it without a game

```bash
npm run example
```

This builds the platformer from the picture in the folder `coin-run`, with tool calls and nothing
else. Then it plays the level and says how it went:

```text
The player collected all 5 coins and reached the flag with 100 health.
The game took 32 tool calls.
```

## Commands

| Command                           | What it does                                            |
| --------------------------------- | ------------------------------------------------------- |
| `npm run addon -- install <game>` | Copy the addon into a project and enable it             |
| `npm run addon -- remove <game>`  | Take it out again                                       |
| `npm run example -- [folder]`     | Build and play the example game                         |
| `npm test`                        | Test the server. This needs no Godot                    |
| `npm run test:godot`              | Test all tools in the Godot of `TERRAVOLT_GODOT_BINARY` |
| `npm run lint`                    | Check the code                                          |
| `npm run docs:tools`              | Write `docs/tools.md` again after a tool changed        |

## Documentation

- [Overview](docs/overview.md): what it is, how it works, what it can't do
- [Quick start](docs/quick-start.md): from nothing to the first change
- [Tools](docs/tools.md): all tools with their parameters
- [Settings](docs/settings.md): options, environment variables, project settings
- [Troubleshooting](docs/troubleshooting.md)
- [Architecture](docs/architecture.md): how the parts fit, and how to add a tool
- [Roadmap](docs/roadmap.md) and [changelog](CHANGELOG.md)

[Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT license](LICENSE)
