import assert from "node:assert/strict";
import { deflateSync, crc32 } from "node:zlib";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

/** A PNG of `width` x `height` RGBA pixels. */
function png(width, height, pixel) {
  const chunk = (type, data) => {
    const body = Buffer.concat([Buffer.from(type), data]);
    const out = Buffer.alloc(body.length + 8);
    out.writeUInt32BE(data.length, 0);
    body.copy(out, 4);
    out.writeUInt32BE(crc32(body), body.length + 4);
    return out;
  };
  const head = Buffer.alloc(13);
  head.writeUInt32BE(width, 0);
  head.writeUInt32BE(height, 4);
  head.set([8, 6, 0, 0, 0], 8);
  const rows = [];
  for (let y = 0; y < height; y++) {
    rows.push(0);
    for (let x = 0; x < width; x++) rows.push(...pixel(x, y));
  }
  const signature = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);
  return Buffer.concat([
    signature,
    chunk("IHDR", head),
    chunk("IDAT", deflateSync(Buffer.from(rows))),
    chunk("IEND", Buffer.alloc(0)),
  ]);
}

const tree = (body) => `extends SceneTree\n\n\nfunc _initialize() -> void:\n${body}\n`;

// A stand-in for GUT: it writes the kind of JUnit report that GUT writes. Real GUT is not tested here.
const fakeGut = tree(`	var out := ""
	for argument in OS.get_cmdline_args():
		if argument.begins_with("-gjunit_xml_file="):
			out = argument.get_slice("=", 1)
	var file := FileAccess.open(out, FileAccess.WRITE)
	file.store_string('<?xml version="1.0"?><testsuites><testsuite name="s"><testcase name="test_a" classname="s"></testcase><testcase name="test_b" classname="s"><failure message="boom">at line 3</failure></testcase><testcase name="test_c" classname="s"><skipped/></testcase></testsuite></testsuites>')
	file.close()
	quit(1)`);

const godot = await openProject({
  files: {
    "tests/test_good.gd": tree('\tprint("all good")\n\tquit(0)'),
    "tests/test_bad.gd": tree('\tprint("1 != 2")\n\tquit(3)'),
    "tests/hang_test.gd": tree('\tprint("waiting")'),
    "tests/test_crash.gd": `extends SceneTree\n\n\nfunc _initialize() -> void:\n\tbroken()\n\tquit(0)\n\n\nfunc broken() -> void:\n\tvar a: Array = []\n\tprint(a[3])\n`,
    "tests/test_plain.gd": "extends Node\n",
    "a.png": png(4, 2, () => [0, 0, 0, 255]),
    "b.png": png(4, 2, (x, y) => (x === 0 && y === 0 ? [255, 255, 255, 255] : [0, 0, 0, 255])),
    "c.png": png(2, 2, () => [0, 0, 0, 255]),
  },
});
after(() => godot.close());

test("finds plain test scripts", async () => {
  const found = await godot("testing.list_suites");
  assert.deepEqual(
    found.script.suites.map((s) => s.path),
    [
      "res://tests/hang_test.gd",
      "res://tests/test_bad.gd",
      "res://tests/test_crash.gd",
      "res://tests/test_good.gd",
    ],
  );
  assert.equal(found.gut.installed, false);
});

test("runs test scripts and reports what happened", async () => {
  const run = await godot("testing.run", {
    framework: "script",
    paths: ["tests/test_good.gd", "tests/test_bad.gd", "tests/test_crash.gd"],
    timeout_ms: 20_000,
  });
  assert.equal(run.success, false);
  assert.equal(run.passed, 1);
  assert.equal(run.failed, 2);
  assert.equal(run.runs[1].exit_code, 3);
  assert.match(run.runs[1].output, /1 != 2/);
  assert.match(run.failures[1].message, /script error/);
  godot.takeErrors();
});

test("stops a test that does not end", async () => {
  const run = await godot("testing.run", {
    framework: "script",
    paths: ["tests/hang_test.gd"],
    timeout_ms: 4000,
  });
  assert.equal(run.success, false);
  assert.equal(run.runs[0].timed_out, true);
  assert.match(run.runs[0].output, /waiting/);
});

test("refuses a framework that is not installed", async () => {
  await godot.fails("testing.run", { framework: "gut" }, "testing.not_installed");
  await godot.fails(
    "testing.run",
    { framework: "script", paths: ["nope"] },
    "script.path_not_found",
  );
});

test("reads a GUT style report, and does not pass without one", async () => {
  godot.write("addons/gut/gut_cmdln.gd", fakeGut);
  godot.write("tests/test_unit.gd", "extends GutTest\n\n\nfunc test_a() -> void:\n\tpass\n");
  const listed = await godot("testing.list_suites");
  assert.deepEqual(listed.gut.suites, [{ path: "res://tests/test_unit.gd", tests: 1 }]);
  const run = await godot("testing.run", { framework: "gut" });
  assert.deepEqual(
    [run.success, run.passed, run.failed, run.skipped, run.exit_code],
    [false, 1, 1, 1, 1],
  );
  assert.deepEqual(run.failures, [
    { suite: "s", test: "test_b", message: "boom", details: "at line 3" },
  ]);

  godot.write("addons/gut/gut_cmdln.gd", tree("\tquit(0)"));
  await godot.fails("testing.run", { framework: "gut" }, "testing.no_results");
  godot.takeErrors();
});

test("checks expressions and runs a scenario in the game", async () => {
  await godot.fails(
    "testing.check",
    { checks: [{ expression: "1", is_true: true }] },
    "runtime.no_session",
  );
  await godot("runtime.start_headless");
  const checked = await godot("testing.check", {
    checks: [
      { path: "Actors/Player", expression: "lives", equals: 3 },
      { path: "Actors/Player", expression: "position", near: [5.001, 5], tolerance: 0.01 },
      { path: "Actors/Player", expression: "lives > 5", is_true: true },
      { path: "Nope", expression: "1", equals: 1 },
    ],
  });
  assert.equal(checked.passed, false);
  assert.deepEqual(
    checked.checks.map((c) => c.holds),
    [true, true, false, false],
  );
  assert.equal(checked.checks[2].value, false);
  await godot.fails("testing.check", { checks: [{ expression: "1" }] }, "value.invalid");

  const scenario = await godot("testing.run_scenario", {
    steps: [
      { input: { sequence: [{ action: "jump", hold_ms: 20 }] } },
      { wait_ms: 20 },
      { wait_until: "lives == 3", path: "Actors/Player" },
      { check: { path: "Actors/Player", expression: "lives", equals: 0 } },
      { wait_ms: 1 },
    ],
  });
  assert.equal(scenario.passed, false);
  assert.deepEqual(
    scenario.steps.map((s) => s.ok),
    [true, true, true, false],
  );
  assert.equal(scenario.steps[3].value, 3);
  assert.equal(scenario.not_run, 1);
  const rest = await godot("testing.run_scenario", {
    stop_on_failure: false,
    steps: [
      { wait_until: "lives == 0", path: "Actors/Player", timeout_ms: 50 },
      { screenshot: "shot.png" },
    ],
  });
  assert.deepEqual(
    rest.steps.map((s) => s.error),
    ["testing.wait_timeout", "runtime.no_picture"],
  );
  await godot.fails(
    "testing.run_scenario",
    { steps: [{ wait_ms: 1, screenshot: "x.png" }] },
    "value.invalid",
  );
  await godot("runtime.stop");
  godot.takeErrors();
});

test("compares pictures", async () => {
  const same = await godot("testing.compare_images", { path: "a.png", golden_path: "a.png" });
  assert.deepEqual([same.match, same.different], [true, 0]);
  const other = await godot("testing.compare_images", {
    path: "a.png",
    golden_path: "b.png",
    diff_path: "diff.png",
  });
  assert.deepEqual([other.match, other.different, other.different_pixels], [false, 0.125, 1]);
  assert.ok(godot.exists("diff.png"));
  assert.equal(
    (await godot("testing.compare_images", { path: "a.png", golden_path: "b.png", tolerance: 0.2 }))
      .match,
    true,
  );
  assert.equal(
    (await godot("testing.compare_images", { path: "a.png", golden_path: "c.png" })).match,
    false,
  );
  await godot.fails(
    "testing.compare_images",
    { path: "a.png", golden_path: "gold.png" },
    "testing.image_not_found",
  );
  await godot("testing.compare_images", {
    path: "a.png",
    golden_path: "gold.png",
    create_golden: true,
  });
  assert.ok(godot.exists("gold.png"));
});
