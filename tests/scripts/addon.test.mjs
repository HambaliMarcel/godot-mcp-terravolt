import assert from "node:assert/strict";
import {
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";

import { run, setPlugin } from "../../scripts/addon.mjs";

const ours = '"res://addons/terravolt_mcp/plugin.cfg"';

test("adds the plugin to the ones a project has, once", () => {
  const plain = 'config_version=5\n\n[application]\n\nconfig/name="Game"\n';
  const added = setPlugin(plain, true);
  assert.equal(added, `${plain}\n[editor_plugins]\n\nenabled=PackedStringArray(${ours})\n`);
  assert.equal(setPlugin(added, true), added);

  const other =
    '[editor_plugins]\r\n\r\nenabled=PackedStringArray("res://addons/gut/plugin.cfg")\r\n\r\n[input]\r\n\r\nenabled=PackedStringArray("x")\r\n';
  const both = setPlugin(other, true);
  assert.equal(both, other.replace('plugin.cfg")', `plugin.cfg", ${ours})`));
  assert.equal(setPlugin(both, false), other);
  assert.equal(setPlugin(plain, false), plain);

  const empty = "[editor_plugins]\n\n[input]\n";
  assert.match(setPlugin(empty, true), /^\[editor_plugins\]\n\nenabled=Packed.*\n\n\[input\]\n$/);
});

test("copies, links and removes the addon, but no other folder", (t) => {
  const project = mkdtempSync(join(tmpdir(), "terravolt-addon-"));
  t.after(() => rmSync(project, { recursive: true, force: true }));
  const settings = join(project, "project.godot");
  const target = join(project, "addons", "terravolt_mcp");
  assert.throws(() => run("install", project), /no project\.godot/);
  writeFileSync(settings, "config_version=5\n");
  assert.throws(() => run("copy", project), /Usage/);

  run("install", project);
  assert.ok(existsSync(join(target, "main.gd")));
  assert.match(readFileSync(settings, "utf8"), /terravolt_mcp/);
  run("link", project);
  assert.ok(lstatSync(target).isSymbolicLink());
  run("remove", project);
  assert.equal(existsSync(target), false);
  assert.doesNotMatch(readFileSync(settings, "utf8"), /terravolt_mcp/);
  const source = new URL("../../packages/godot-mcp-addon/main.gd", import.meta.url);
  assert.ok(existsSync(source), "removing a link leaves the addon itself alone");

  mkdirSync(target);
  writeFileSync(join(target, "notes.txt"), "mine");
  assert.throws(() => run("install", project), /something else/);
  assert.ok(existsSync(join(target, "notes.txt")));
});
