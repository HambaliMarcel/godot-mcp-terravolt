# Contributing

Bug reports, ideas and pull requests are welcome.

## Set up

You need Node.js 22 or newer and Godot 4.7 or 4.8.

```bash
npm install
npm run addon -- link path/to/a/test/project
export TERRAVOLT_GODOT_BINARY=/path/to/godot
```

`link` puts a link to the addon into the project, so your changes are there without copying. Restart
the editor after a change to the addon.

## Before you open a pull request

```bash
npm run lint
npm run format:check
npm run typecheck
npm test
npm run test:godot
```

- Keep a pull request to one thing, and say why it is needed.
- Add a test that fails without your change.
- After a change to a tool, run `npm run docs:tools`.
- Write commit messages as [Conventional Commits](https://www.conventionalcommits.org), such as
  `fix: keep the script of a scene that is renamed`.

[Architecture](docs/architecture.md) shows how the parts fit and how to add a tool.

Report a security problem in private, as [SECURITY.md](SECURITY.md) says. Everyone here follows the
[code of conduct](CODE_OF_CONDUCT.md). Your contribution is under the [MIT license](LICENSE).
