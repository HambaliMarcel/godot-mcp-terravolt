import assert from "node:assert/strict";
import { after, test } from "node:test";

import { png } from "../lib/media.mjs";
import { openProject } from "../lib/project.mjs";

const ITEM = `class_name Item
extends Resource

@export var label := "thing"
@export var weight := 1.0
@export var shape: Shape2D
@export var icon: Texture2D
`;

const godot = await openProject({
  files: {
    "items/item.gd": ITEM,
    "art/coin.png": png(8, 8),
    "art/gem.png": png(4, 4),
    "lib/base.gd": "extends RefCounted\n",
    "lib/user.gd":
      'extends "base.gd"\n\nconst Coin := preload("../art/coin.png")\n# preload("res://nothing.png")\n',
  },
});
after(() => godot.close());

test("creates resources of engine and script classes, and reads them", async () => {
  await godot("asset.reimport", { pattern: "*.png" });
  await godot("resource.create", {
    path: "items/box.tres",
    type: "RectangleShape2D",
    properties: { size: [4, 6] },
  });
  const made = await godot("resource.create", {
    path: "items/sword.tres",
    type: "Item",
    properties: { label: "sword", shape: "res://items/box.tres", icon: "res://art/coin.png" },
  });
  assert.match(made.uid, /^uid:/);
  assert.match(godot.read("items/sword.tres"), /label = "sword"/);
  await godot("resource.create", {
    path: "items/own.res",
    type: "Item",
    properties: { icon: "res://art/coin.png" },
  });

  const read = await godot("resource.get", { path: "items/sword.tres" });
  assert.equal(read.type, "Resource");
  assert.equal(read.script_class, "Item");
  assert.deepEqual(read.properties, {
    label: "sword",
    shape: { resource: "res://items/box.tres" },
    icon: { resource: "res://art/coin.png" },
  });
  const named = await godot("resource.get", { path: "items/sword.tres", properties: ["weight"] });
  assert.deepEqual(named.properties, { weight: 1 });

  await godot.fails("resource.create", { path: "items/sword.tres", type: "Item" }, "file.exists");
  await godot.fails(
    "resource.create",
    { path: "items/a.tres", type: "Node2D" },
    "resource.type_unknown",
  );
  await godot.fails(
    "resource.create",
    { path: "items/a.tres", type: "Item", properties: { nope: 1 } },
    "value.invalid",
  );
  assert.equal(godot.exists("items/a.tres"), false);
});

test("lists resources by class and subclass", async () => {
  const shapes = await godot("resource.list", { type: "Shape2D" });
  assert.deepEqual(shapes.resources, [{ path: "res://items/box.tres", type: "RectangleShape2D" }]);
  const items = await godot("resource.list", { type: "Item" });
  assert.deepEqual(
    items.resources.map((r) => r.path),
    ["res://items/own.res", "res://items/sword.tres"],
  );
  const none = await godot("resource.list", { pattern: "res://art/**" });
  assert.deepEqual(none.resources, []);
  await godot.fails("resource.list", { type: "Nope" }, "resource.type_unknown");
});

test("changes a resource and refuses what it can't change", async () => {
  const dry = await godot("resource.update", {
    path: "items/box.tres",
    properties: { "size:x": 10 },
    dry_run: true,
  });
  assert.deepEqual(dry.changed["size:x"], { before: 4, after: 10 });
  assert.match(godot.read("items/box.tres"), /Vector2\(4, 6\)/);
  await godot("resource.update", { path: "items/box.tres", properties: { "size:x": 10 } });
  assert.match(godot.read("items/box.tres"), /Vector2\(10, 6\)/);
  await godot.fails(
    "resource.update",
    { path: "items/box.tres", properties: { nope: 1 } },
    "value.invalid",
  );
  await godot.fails(
    "resource.update",
    { path: "items/sword.tres", properties: { "shape:size": [1, 1] } },
    "value.invalid",
  );
  await godot.fails("resource.update", { path: "art/coin.png", properties: {} }, "file.wrong_type");
});

test("says what a file uses and who uses it", async () => {
  const { dependencies, missing } = await godot("resource.get_dependencies", {
    path: "lib/user.gd",
  });
  assert.deepEqual(dependencies.sort(), ["res://art/coin.png", "res://lib/base.gd"]);
  assert.deepEqual(missing, []);
  const deep = await godot("resource.get_dependencies", { path: "items/sword.tres", deep: true });
  assert.deepEqual(deep.dependencies.sort(), [
    "res://art/coin.png",
    "res://items/box.tres",
    "res://items/item.gd",
  ]);
  const coin = await godot("resource.get_dependents", { path: "art/coin.png" });
  assert.deepEqual(coin.dependents.sort(), [
    "res://items/own.res",
    "res://items/sword.tres",
    "res://lib/user.gd",
  ]);
});

test("moves a texture and every reference to it", async () => {
  const dry = await godot("resource.rename", {
    from: "art/coin.png",
    to: "art/money/coin.png",
    dry_run: true,
  });
  assert.equal(dry.updated.length, 3);
  assert.equal(godot.exists("art/coin.png"), true);
  await godot("resource.rename", { from: "art/coin.png", to: "art/money/coin.png" });
  assert.equal(godot.exists("art/coin.png"), false);
  assert.equal(godot.exists("art/coin.png.import"), false);
  assert.match(
    godot.read("art/money/coin.png.import"),
    /source_file="res:\/\/art\/money\/coin.png"/,
  );
  assert.match(godot.read("items/sword.tres"), /res:\/\/art\/money\/coin.png/);
  assert.match(godot.read("lib/user.gd"), /preload\("res:\/\/art\/money\/coin.png"\)/);
  const binary = await godot("resource.get_dependencies", { path: "items/own.res" });
  assert.ok(binary.dependencies.includes("res://art/money/coin.png"));
  const { problems } = await godot("resource.validate", { pattern: "res://{art,items,lib}/**" });
  assert.deepEqual(problems, []);
  const status = await godot("asset.import_status");
  assert.deepEqual(status.problems, []);
  const check = await godot("resource.validate", { path: "items/sword.tres" });
  assert.deepEqual(check, { checked: 1, problems: [] });
});

test("moves a script with a class name and a scene, which still work", async () => {
  await godot("resource.rename", { from: "items/item.gd", to: "types/item.gd" });
  assert.match(godot.read("items/sword.tres"), /path="res:\/\/types\/item.gd"/);
  const read = await godot("resource.get", { path: "items/sword.tres" });
  assert.equal(read.script, "res://types/item.gd");
  assert.equal(read.properties.label, "sword");
  await godot("resource.create", { path: "items/shield.tres", type: "Item" });

  await godot("resource.rename", { from: "lib/base.gd", to: "lib/core/base.gd" });
  assert.match(godot.read("lib/user.gd"), /extends "res:\/\/lib\/core\/base.gd"/);

  await godot("resource.rename", { from: "actors/player.tscn", to: "actors/hero.tscn" });
  assert.match(godot.read("main.tscn"), /path="res:\/\/actors\/hero.tscn"/);
  const scene = await godot("node.get", { path: "Actors/Player" });
  assert.ok(scene);

  await godot("resource.rename", { from: "main.tscn", to: "levels/main.tscn" });
  assert.match(godot.read("project.godot"), /run\/main_scene="res:\/\/levels\/main.tscn"/);
  await godot("node.modify", { path: "Actors", properties: { position: [1, 2] } });
  assert.match(godot.read("levels/main.tscn"), /position = Vector2\(1, 2\)/);
  assert.equal(godot.exists("main.tscn"), false);
  await godot.fails(
    "resource.rename",
    { from: "lib/user.gd", to: "lib/user.txt" },
    "file.wrong_type",
  );
  await godot.fails(
    "resource.rename",
    { from: "project.godot", to: "other.godot" },
    "file.wrong_type",
  );
});

test("duplicates files under a new UID", async () => {
  const copy = await godot("resource.duplicate", {
    path: "items/sword.tres",
    new_path: "items/blade.tres",
  });
  const original = await godot("resource.get_dependencies", { path: "items/sword.tres" });
  assert.notEqual(copy.uid, godot.read("items/sword.tres").match(/uid="(uid:[^"]+)"/)[1]);
  assert.deepEqual(
    await godot("resource.get_dependencies", { path: "items/blade.tres" }),
    original,
  );

  const script = await godot("resource.duplicate", {
    path: "types/item.gd",
    new_path: "types/item_copy.gd",
  });
  assert.equal(script.removed_class_name, "Item");
  assert.doesNotMatch(godot.read("types/item_copy.gd"), /class_name/);

  const image = await godot("resource.duplicate", {
    path: "art/gem.png",
    new_path: "art/gem2.png",
  });
  assert.notEqual(image.uid, godot.read("art/gem.png.import").match(/uid="(uid:[^"]+)"/)[1]);
  assert.deepEqual((await godot("asset.import_status", { pattern: "gem2.png" })).problems, []);
});

test("makes files use another file", async () => {
  const dry = await godot("resource.replace_references", {
    from: "art/money/coin.png",
    to: "art/gem.png",
    dry_run: true,
  });
  assert.equal(dry.files.length, 4);
  const done = await godot("resource.replace_references", {
    from: "art/money/coin.png",
    to: "art/gem.png",
  });
  assert.deepEqual(done.files.sort(), [
    "res://items/blade.tres",
    "res://items/own.res",
    "res://items/sword.tres",
    "res://lib/user.gd",
  ]);
  const gemUid = godot.read("art/gem.png.import").match(/uid="(uid:[^"]+)"/)[1];
  assert.ok(godot.read("items/sword.tres").includes(`uid="${gemUid}" path="res://art/gem.png"`));
  const read = await godot("resource.get", { path: "items/own.res" });
  assert.deepEqual(read.properties.icon, { resource: "res://art/gem.png" });
  assert.deepEqual(
    (await godot("resource.get_dependents", { path: "art/money/coin.png" })).dependents,
    [],
  );
  await godot.fails(
    "resource.replace_references",
    { from: "art/gem.png", to: "items/box.tres" },
    "resource.type_mismatch",
  );
});

test("deletes a file only when nothing uses it, or when forced", async () => {
  const error = await godot.fails("resource.delete", { path: "items/box.tres" }, "resource.in_use");
  assert.ok(error.context.users.includes("res://items/sword.tres"));
  const done = await godot("resource.delete", { path: "art/money/coin.png" });
  assert.deepEqual(done.deleted, ["res://art/money/coin.png", "res://art/money/coin.png.import"]);
  const forced = await godot("resource.delete", { path: "items/box.tres", force: true });
  assert.ok(forced.still_used_by.length > 0);
  assert.equal(godot.exists("items/box.tres"), false);
  await godot.fails("resource.delete", { path: "items/box.tres" }, "resource.path_not_found");
});

test("reports missing files and load errors with the messages of Godot", async () => {
  godot.write(
    "bad/corrupt.tres",
    '[gd_resource type="Resource" format=3]\n\n[resource]\nx = = 3\n',
  );
  godot.write("bad/script.gd", "extends Node\nvar = 1\n");
  const all = await godot("resource.validate", { pattern: "*" });
  const found = Object.fromEntries(all.problems.map((p) => [p.path, p]));
  assert.ok(all.checked > all.problems.length);
  assert.match(found["res://bad/corrupt.tres"].errors.join(), /Parse Error/);
  assert.match(found["res://bad/script.gd"].errors.join(), /variable name/);
  assert.deepEqual(found["res://items/sword.tres"].missing, ["res://items/box.tres"]);
  assert.deepEqual(found["res://items/shield.tres"], undefined);
  godot.write(
    "bad/lost.tres",
    '[gd_resource type="Resource" format=3]\n\n[ext_resource type="Script" path="res://gone.gd" id="1"]\n\n[resource]\nscript = ExtResource("1")\n',
  );
  const lost = await godot("resource.validate", { path: "bad/lost.tres" });
  assert.deepEqual(lost.problems[0].missing, ["res://gone.gd"]);
  await godot.fails("resource.validate", {}, "protocol.invalid_params");
  // The errors above come with a backtrace through the addon.
  await new Promise((done) => setTimeout(done, 200));
  godot.takeErrors();
});
