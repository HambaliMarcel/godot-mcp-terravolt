# Security

## Report a problem

Please don't open a public issue. Use
[Report a vulnerability](https://github.com/HambaliMarcel/godot-mcp-terravolt/security/advisories/new)
and say how to reproduce it. Only the newest version gets fixes.

## What protects you

- The editor listens on `127.0.0.1` and lets in only programs that know the token. The addon makes a
  new token at each start and writes it to `~/.terravolt-mcp`, where only your user can read it.
- Headless Godot and a running game talk to the server on `127.0.0.1`, each with a token of its own.
- Paths are checked and have to stay inside the project.
- Running code inside the editor is off until you turn on
  `terravolt_mcp/security/allow_execute_script`.
- The token is never written to a log. There is no telemetry.

## What does not

- An assistant with these tools can change your project, write scripts and start the game. That
  means it can run code as your user. Use version control, look at the changes, and use
  `--read-only` when it only has to look.
- Text in a project can try to steer an assistant. Be careful with projects from people you don't
  know.
- If you set `bind_address` to something else than `127.0.0.1`, the connection crosses your network
  without encryption.
