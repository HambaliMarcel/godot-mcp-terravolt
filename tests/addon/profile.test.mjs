import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const godot = await openProject();
after(async () => {
  await godot("runtime.stop");
  await godot.close();
});

test("needs a running game", async () => {
  await godot.fails("profile.monitor", {}, "runtime.no_session");
});

test("reads the monitors of the running game", async () => {
  await godot("runtime.start_headless");
  const out = await godot("profile.monitor", { duration_ms: 300, samples: 5 });
  assert.equal(out.samples, 5);
  assert.ok(out.duration_ms >= 250);
  const { nodes, static_memory_bytes } = out.monitors;
  assert.ok(nodes.min > 0 && nodes.min <= nodes.avg && nodes.avg <= nodes.max);
  assert.ok(static_memory_bytes.max > 0);
  assert.deepEqual(out.left_out, ["draw_calls", "video_memory_bytes"]);
  assert.equal(out.monitors.draw_calls, undefined);
  const one = await godot("profile.monitor", {
    monitors: ["objects"],
    duration_ms: 50,
    samples: 1,
  });
  assert.deepEqual(Object.keys(one.monitors), ["objects"]);
  await godot.fails("profile.monitor", { monitors: ["nope"] }, "profile.monitor_unknown");
  await godot.fails("profile.monitor", { monitors: ["draw_calls"] }, "profile.no_rendering");
});
