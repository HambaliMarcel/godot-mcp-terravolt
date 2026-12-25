import { strict as assert } from "node:assert";
import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

import { cleanEnv } from "../lib/client.mjs";
import { godotBinary } from "../../../../tests/lib/project.mjs";

const example = fileURLToPath(new URL("../../../../examples/build-a-game.mjs", import.meta.url));

test("the example builds a game that can be finished", (t) => {
  const folder = mkdtempSync(join(tmpdir(), "terravolt-example-"));
  t.after(() => rmSync(folder, { recursive: true, force: true, maxRetries: 20, retryDelay: 200 }));
  const run = () =>
    spawnSync(process.execPath, [example, folder], {
      encoding: "utf8",
      env: { ...cleanEnv, TERRAVOLT_GODOT_BINARY: godotBinary() },
    });

  const { status, stdout, stderr } = run();
  assert.equal(status, 0, `${stdout}\n${stderr}`);
  assert.match(stdout, /collected all 5 coins and reached the flag/);
  assert.match(readFileSync(join(folder, "level.tscn"), "utf8"), /signal="collected"/);

  const again = run();
  assert.equal(again.status, 1);
  assert.match(again.stderr, /is not empty/, "a project that is there already stays as it is");
});
