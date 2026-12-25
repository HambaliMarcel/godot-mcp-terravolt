import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const godot = await openProject({
  files: {
    "enemies/enemy.gd":
      'class_name Enemy\nextends Node2D\n\nconst Base = preload("../shared/base.gd")\nconst Next = preload("boss.gd")\n\nstatic func make() -> Enemy:\n\treturn Enemy.new() # Enemy\n',
    "enemies/boss.gd":
      'extends "res://enemies/enemy.gd"\n\nvar name_of := "Enemy"\nvar scene := "res://enemies/boss.tscn"\n',
    "enemies/boss.tscn":
      '[gd_scene load_steps=2 format=3]\n\n[ext_resource type="Script" path="res://enemies/boss.gd" id="1"]\n\n[node name="Boss" type="Node2D"]\nscript = ExtResource("1")\n',
    "shared/base.gd": "extends Node\n",
    "uses.gd":
      'extends Node\n\nvar e: Enemy\nvar path := "res://enemies"\nvar other := "res://enemies_old/x"\n',
    "notes.txt": "cat Cat concat\ncat\n",
  },
});
after(() => godot.close());

test("renames a class in code and leaves strings and comments", async () => {
  await godot.fails("refactor.rename_class", { from: "Nope", to: "Foe" }, "script.class_not_found");
  await godot.fails("refactor.rename_class", { from: "Enemy", to: "Player" }, "script.name_taken");
  const dry = await godot("refactor.rename_class", { from: "Enemy", to: "Foe", dry_run: true });
  assert.ok(godot.read("enemies/enemy.gd").startsWith("class_name Enemy"));
  assert.equal(dry.files.length, 2);
  const done = await godot("refactor.rename_class", {
    from: "Enemy",
    to: "Foe",
    rename_file: true,
  });
  assert.equal(done.script, "res://enemies/foe.gd");
  assert.match(
    godot.read("enemies/foe.gd"),
    /class_name Foe\n[\s\S]*-> Foe:\n\treturn Foe\.new\(\) # Enemy/,
  );
  assert.match(godot.read("enemies/boss.gd"), /extends "res:\/\/enemies\/foe\.gd"[\s\S]*"Enemy"/);
  assert.match(godot.read("uses.gd"), /var e: Foe/);
  assert.equal(done.strings_to_check[0].path, "res://enemies/boss.gd");
  assert.equal((await godot("script.validate", { path: "uses.gd" })).valid, true);
});

test("moves a folder and updates every path to it", async () => {
  await godot.fails(
    "refactor.move_folder",
    { from: "enemies", to: "enemies/inner" },
    "value.invalid",
  );
  await godot.fails("refactor.move_folder", { from: "nope", to: "x" }, "file.folder_not_found");
  godot.write("foes/boss.gd", "extends Node\n");
  await godot.fails("refactor.move_folder", { from: "enemies", to: "foes" }, "file.exists");
  const dry = await godot("refactor.move_folder", {
    from: "enemies",
    to: "game/foes",
    dry_run: true,
  });
  assert.ok(godot.exists("enemies/boss.gd"));
  assert.ok(dry.updated.includes("res://uses.gd"));

  await godot("refactor.move_folder", { from: "enemies", to: "game/foes" });
  assert.ok(!godot.exists("enemies"));
  assert.ok(godot.exists("game/foes/boss.tscn"));
  assert.match(godot.read("game/foes/boss.tscn"), /res:\/\/game\/foes\/boss\.gd/);
  assert.match(godot.read("game/foes/boss.gd"), /"res:\/\/game\/foes\/boss\.tscn"/);
  assert.match(
    godot.read("game/foes/foe.gd"),
    /preload\("res:\/\/shared\/base\.gd"\)\nconst Next = preload\("boss\.gd"\)/,
  );
  assert.match(
    godot.read("uses.gd"),
    /"res:\/\/game\/foes"\nvar other := "res:\/\/enemies_old\/x"/,
  );
  assert.equal((await godot("script.validate", { path: "uses.gd" })).valid, true);
});

test("moving the folder of the open scene and an autoload keeps both working", async () => {
  await godot("project.add_autoload", { name: "Base", path: "shared/base.gd" });
  await godot("scene.open", { path: "actors/player.tscn" });
  await godot("refactor.move_folder", { from: "actors", to: "people" });
  assert.match(godot.read("project.godot"), /Base="\*res:\/\/shared\/base\.gd"/);
  await godot("refactor.move_folder", { from: "shared", to: "lib" });
  assert.match(godot.read("project.godot"), /Base="\*res:\/\/lib\/base\.gd"/);
  assert.match(godot.read("main.tscn"), /path="res:\/\/people\/player\.tscn"/);
  const { tree } = await godot("scene.get_tree");
  assert.equal(tree.name, "Player");
  assert.equal(tree.script, "res://people/player.gd");
});

test("replaces text in the files that fit", async () => {
  const dry = await godot("refactor.replace_text", {
    find: "cat",
    replace: "dog",
    pattern: "*.txt",
    dry_run: true,
  });
  assert.equal(dry.total, 3);
  assert.equal(godot.read("notes.txt"), "cat Cat concat\ncat\n");
  await godot.fails(
    "refactor.replace_text",
    { find: "cat", replace: "dog", pattern: "*.txt", limit: 2 },
    "refactor.too_many_changes",
  );
  assert.equal(godot.read("notes.txt"), "cat Cat concat\ncat\n");
  await godot.fails(
    "refactor.replace_text",
    { find: "(", replace: "", pattern: "*.txt", regex: true },
    "value.invalid",
  );
  const done = await godot("refactor.replace_text", {
    find: "\\b(c)at\\b",
    replace: "$1ow",
    pattern: "*.txt",
    regex: true,
    case_sensitive: false,
  });
  assert.deepEqual(done.files[0].lines, [
    { line: 1, text: "cow Cow concat" },
    { line: 2, text: "cow" },
  ]);
  await godot("refactor.replace_text", { find: "concat", replace: "$1", pattern: "notes.txt" });
  assert.match(godot.read("notes.txt"), /\$1\ncow\n$/);
});
