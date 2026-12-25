import assert from "node:assert/strict";
import { after, test } from "node:test";

import { gltf, png, wav } from "../lib/media.mjs";
import { openProject } from "../lib/project.mjs";

const godot = await openProject({
  files: { "art/coin.png": png(8, 4), "sound/beep.wav": wav(0.5) },
});
after(() => godot.close());

const base64 = (bytes) => Buffer.from(bytes).toString("base64");

test("shows what is not imported, and imports it", async () => {
  const before = await godot("asset.import_status");
  assert.deepEqual(
    before.problems.map((p) => p.status),
    ["not_imported", "not_imported"],
  );
  const done = await godot("asset.reimport", { pattern: "*" });
  assert.deepEqual(done, { imported: ["res://art/coin.png", "res://sound/beep.wav"], failed: [] });
  assert.deepEqual((await godot("asset.import_status")).problems, []);
  godot.write("art/coin.png", png(16, 16));
  assert.deepEqual((await godot("asset.import_status")).problems, [
    { path: "res://art/coin.png", status: "changed" },
  ]);
  await godot("asset.reimport", { paths: ["art/coin.png"] });
  assert.deepEqual((await godot("asset.import_status")).problems, []);
  await godot.fails("asset.reimport", { paths: ["main.tscn"] }, "file.wrong_type");
  await godot.fails("asset.reimport", {}, "protocol.invalid_params");
});

test("adds assets and lists them by kind", async () => {
  const added = await godot("asset.add", {
    path: "models/tri.gltf",
    content_base64: base64(gltf()),
  });
  assert.match(added.uid, /^uid:/);
  await godot.fails(
    "asset.add",
    { path: "art/coin.png", content_base64: base64(png(2, 2)) },
    "file.exists",
  );
  await godot.fails(
    "asset.add",
    { path: "art/x.png", content_base64: "not base64!" },
    "value.invalid",
  );
  await godot.fails("asset.add", { path: "art/x.txt", content_base64: "aGk=" }, "file.wrong_type");
  godot.takeErrors();
  await godot.fails(
    "asset.add",
    { path: "art/broken.png", content_base64: "aGVsbG8=" },
    "asset.import_failed",
  );
  godot.takeErrors();
  assert.equal(godot.exists("art/broken.png"), false);

  const { assets } = await godot("asset.list");
  assert.deepEqual(
    assets.map((a) => [a.path, a.kind]),
    [
      ["res://art/coin.png", "image"],
      ["res://models/tri.gltf", "model"],
      ["res://sound/beep.wav", "audio"],
    ],
  );
  assert.equal((await godot("asset.list", { kind: "audio" })).assets.length, 1);
});

test("tells what Godot knows about an asset", async () => {
  const image = await godot("asset.metadata", { path: "art/coin.png" });
  assert.equal(image.width, 16);
  const sound = await godot("asset.metadata", { path: "sound/beep.wav" });
  assert.equal(sound.length_sec, 0.5);
  assert.equal(sound.mix_rate_hz, 8000);
  const model = await godot("asset.metadata", { path: "models/tri.gltf" });
  assert.equal(model.meshes[0].vertices, 3);
  assert.equal(model.animations[0].name, "slide");
  assert.equal(model.animations[0].length_sec, 1);
  assert.equal(model.bounds.position.x, 5);
  await godot.fails("asset.metadata", { path: "main.tscn" }, "file.wrong_type");
});

test("shows a picture of an image", async () => {
  const picture = await godot("asset.preview", { path: "art/coin.png", max_size: 16 });
  assert.equal(picture.mime, "image/png");
  assert.equal(picture.width, 16);
  await godot.fails("asset.preview", { path: "models/tri.gltf" }, "asset.no_preview");
});

test("changes import settings and keeps their types", async () => {
  const { settings, importer } = await godot("asset.get_import_settings", { path: "art/coin.png" });
  assert.equal(importer, "texture");
  assert.equal(settings["mipmaps/generate"], false);
  const change = {
    paths: ["art/coin.png"],
    settings: { "mipmaps/generate": true, "process/size_limit": 8 },
  };
  const dry = await godot("asset.set_import_settings", { ...change, dry_run: true });
  assert.deepEqual(dry.changed["res://art/coin.png"]["process/size_limit"], {
    before: 0,
    after: 8,
  });
  assert.match(godot.read("art/coin.png.import"), /size_limit=0/);
  await godot("asset.set_import_settings", change);
  assert.match(godot.read("art/coin.png.import"), /mipmaps\/generate=true/);
  assert.match(godot.read("art/coin.png.import"), /process\/size_limit=8\n/);
  assert.deepEqual((await godot("asset.import_status")).problems, []);
  await godot.fails(
    "asset.set_import_settings",
    { pattern: "*.png", settings: { nope: 1 } },
    "asset.unknown_setting",
  );
  await godot.fails(
    "asset.set_import_settings",
    { pattern: "*.png", settings: { "mipmaps/generate": "x" } },
    "value.invalid",
  );
});

test("finds the assets that nothing mentions", async () => {
  godot.write("uses.gd", 'extends Node\n\nconst Beep := preload("sound/beep.wav")\n');
  const { unused } = await godot("asset.find_unused");
  assert.deepEqual(
    unused.map((u) => u.path),
    ["res://art/coin.png", "res://models/tri.gltf"],
  );
  const images = await godot("asset.find_unused", { kinds: ["image"] });
  assert.equal(images.checked, 1);
});
