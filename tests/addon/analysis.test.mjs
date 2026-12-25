import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const godot = await openProject({
  files: {
    "lonely.gd":
      'extends Node\n\n# nothing\nsignal never\nsignal by_name\n\n\nfunc f() -> void:\n\temit_signal("by_name")\n',
    "broken.tscn":
      '[gd_scene format=3]\n\n[node name="Root" type="Node"]\n\n[node name="B" type="Button" parent="."]\n\n[connection signal="pressed" from="B" to="." method="_nope"]\n',
    "art/icon.svg": '<svg xmlns="http://www.w3.org/2000/svg" width="4" height="4"/>\n',
  },
});
after(() => godot.close());

test("measures one scene or the largest ones", async () => {
  const one = (await godot("analysis.scene_complexity", { scene_path: "main.tscn" })).scenes[0];
  assert.equal(one.nodes, 9);
  assert.equal(one.depth, 3);
  assert.deepEqual(one.most_children[0], { path: ".", children: 4 });
  assert.deepEqual(one.instances, [{ path: "res://actors/player.tscn", count: 1 }]);
  const some = await godot("analysis.scene_complexity", { limit: 1 });
  assert.equal(some.scene_count, 3);
  assert.equal(some.scenes[0].path, "res://main.tscn");
  await godot.fails(
    "analysis.scene_complexity",
    { scene_path: "nope.tscn" },
    "scene.path_not_found",
  );
});

test("finds signals nobody uses and connections to missing methods", async () => {
  const flow = await godot("analysis.signal_flow");
  assert.deepEqual(flow.unused_signals.map((s) => s.signal).sort(), ["never", "unused"]);
  assert.equal(flow.broken_connections.length, 1);
  assert.equal(flow.broken_connections[0].method, "_nope");
});

test("counts scripts, code lines, scenes and assets", async () => {
  const metrics = await godot("analysis.metrics");
  assert.deepEqual(metrics.scripts.gdscript, { files: 3, lines_of_code: 31 });
  assert.equal(metrics.scenes, 3);
  assert.equal(metrics.assets.texture.files, 1);
  assert.equal(metrics.largest_scripts[0].path, "res://actors/player.gd");
});
