import { strict as assert } from "node:assert";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

import { findGodot } from "../../dist/headless/binary.js";

const exe = process.platform === "win32" ? ".exe" : "";

function folderWith(t, ...names) {
  const folder = mkdtempSync(join(tmpdir(), "terravolt-godot-"));
  t.after(() => rmSync(folder, { recursive: true }));
  for (const name of names) writeFileSync(join(folder, name), "");
  return folder;
}

test("an executable that was set by hand is used as it is", (t) => {
  const file = join(folderWith(t, `my-godot${exe}`), `my-godot${exe}`);
  assert.equal(findGodot(file), file);
});

test("a wrong path is not replaced by another install", () => {
  assert.equal(findGodot(join(tmpdir(), "no", "such", "godot")), undefined);
  assert.equal(findGodot(tmpdir()), undefined);
});

test("wrapper scripts are refused, because Node cannot start them", (t) => {
  const folder = folderWith(t, "godot.cmd", "godot.bat");
  assert.equal(findGodot(join(folder, "godot.cmd")), undefined);
  assert.equal(findGodot(join(folder, "godot.bat")), undefined);
});

test("PATH is searched before the usual install folders", (t) => {
  const folder = folderWith(t, `godot${exe}`);
  const before = process.env.PATH;
  t.after(() => (process.env.PATH = before));
  process.env.PATH = folder;
  assert.equal(findGodot(), join(folder, `godot${exe}`));
});
