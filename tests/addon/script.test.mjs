import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const godot = await openProject({
  files: {
    "util/helper.gd": "static func twice(v: int) -> int:\n\treturn v * 2\n",
    "util/thing.gd":
      'class_name Thing\nextends Node\n\nconst H = preload("helper.gd")\n\n\nstatic func make() -> Thing:\n\tvar t: Thing = Thing.new()\n\treturn t\n',
    "crlf.gd": "extends Node\r\n\r\n\r\nvar a := 1\r\nvar b := 1\r\n",
    "Code.cs": "using Godot;\n[GlobalClass]\npublic partial class Code : Node { }\n",
    "fx/common.gdshaderinc": "float half_of(float v) {\n\treturn v * 0.5;\n}\n",
    "fx/a.gdshader":
      'shader_type canvas_item;\n#include "common.gdshaderinc"\nvoid fragment() {\n\tCOLOR.a = half_of(1.0);\n}\n',
    "notes.txt": "died\n",
  },
});
after(() => godot.close());

test("lists scripts of every language", async () => {
  const { scripts } = await godot("script.list");
  const by = Object.fromEntries(scripts.map((s) => [s.path, s]));
  assert.equal(by["res://actors/player.gd"].class_name, "Player");
  assert.equal(by["res://actors/player.gd"].extends, "CharacterBody2D");
  assert.equal(by["res://Code.cs"].class_name, "Code");
  assert.equal(by["res://fx/a.gdshader"].language, "shader");
  const only = await godot("script.list", { pattern: "util/*.gd" });
  assert.deepEqual(
    only.scripts.map((s) => s.path),
    ["res://util/helper.gd", "res://util/thing.gd"],
  );
});

test("reads the text as it is, also a range of lines", async () => {
  const whole = await godot("script.read", { path: "crlf.gd" });
  assert.equal(whole.text, godot.read("crlf.gd"));
  assert.equal(whole.total_lines, 5);
  const part = await godot("script.read", { path: "crlf.gd", from_line: 2, to_line: 4 });
  assert.equal(part.text, "\r\n\r\nvar a := 1\r\n");
  assert.equal(part.revision, whole.revision);
  await godot.fails("script.read", { path: "crlf.gd", from_line: 9 }, "script.line_out_of_range");
  await godot.fails("script.read", { path: "nope.gd" }, "script.path_not_found");
  await godot.fails("script.read", { path: "notes.txt" }, "file.wrong_type");
});

test("writes with the revision it read, and reports the compiler", async () => {
  const written = await godot("script.write", { path: "new.gd", content: "extends Node\n" });
  assert.deepEqual(written.problems, []);
  await godot.fails("script.write", { path: "new.gd", content: "x" }, "file.exists");
  await godot.fails(
    "script.write",
    { path: "new.gd", content: "x", if_revision: "0" },
    "script.changed",
  );
  const bad = await godot("script.write", {
    path: "new.gd",
    content: "extends Node\n\nfunc a() -> void:\n\tnope()\n",
    if_revision: written.revision,
  });
  assert.equal(bad.problems[0].line, 4);
  assert.match(bad.problems[0].message, /nope/);
  await godot.fails(
    "script.write",
    { path: "new.gd", content: "", if_revision: written.revision },
    "script.changed",
  );
  godot.takeErrors();
});

test("patches all edits or none, and says which lines changed", async () => {
  const before = godot.read("crlf.gd");
  const edits = [
    { old_text: "var a := 1\nvar b", new_text: "var a := 2\nvar b" },
    { old_text: "nothing", new_text: "x" },
  ];
  await godot.fails("script.patch", { path: "crlf.gd", edits }, "script.text_not_found");
  const twice = await godot.fails(
    "script.patch",
    { path: "crlf.gd", edits: [{ old_text: ":= 1", new_text: ":= 3" }] },
    "script.text_not_unique",
  );
  assert.deepEqual(twice.context.lines, [4, 5]);
  assert.equal(godot.read("crlf.gd"), before);

  const dry = await godot("script.patch", { path: "crlf.gd", edits: [edits[0]], dry_run: true });
  assert.deepEqual(dry.changed_lines, [[4, 5]]);
  assert.equal(godot.read("crlf.gd"), before);

  const done = await godot("script.patch", {
    path: "crlf.gd",
    edits: [
      { old_text: ":= 1", new_text: ":= 3", all: true },
      { old_text: "extends Node\n", new_text: "extends Node\n# one\n# two\n" },
    ],
  });
  assert.deepEqual(done.changed_lines, [
    [1, 3],
    [6, 7],
  ]);
  assert.deepEqual(done.problems, []);
  assert.equal(
    godot.read("crlf.gd"),
    "extends Node\r\n# one\r\n# two\r\n\r\n\r\nvar a := 3\r\nvar b := 3\r\n",
  );
});

test("checks scripts: class_name, relative paths, includes, C#", async () => {
  const one = await godot("script.validate", { path: "util/thing.gd" });
  assert.deepEqual(one, { valid: true, checked: 1, problems: [] });
  const include = await godot("script.validate", { path: "fx/common.gdshaderinc" });
  assert.equal(include.valid, true);
  await godot.fails("script.validate", { path: "Code.cs" }, "script.cannot_check");

  godot.write("broken.gd", 'extends Node\n\n\nvar x: int = "s"\n');
  const all = await godot("script.validate");
  assert.equal(all.valid, false);
  const broken = all.problems.filter((p) => p.path !== "res://new.gd");
  assert.ok(
    broken.length && broken.every((p) => p.path === "res://broken.gd" && p.line === 4),
    JSON.stringify(all.problems),
  );
  assert.deepEqual(
    all.unchecked.map((u) => u.path),
    ["res://Code.cs"],
  );
  godot.takeErrors();
});

test("checking leaves a loaded script and its nodes alone", async () => {
  await godot("scene.open", { path: "main.tscn" });
  await godot("script.validate", { path: "actors/player.gd" });
  const { signals } = await godot("signal.list_declared", { path: "Actors/Player" });
  assert.equal(signals.length, 2);
  assert.equal((await godot("script.validate", { path: "actors/player.gd" })).valid, true);
});

test("finds whole words in code, and in strings and scenes when asked", async () => {
  const found = await godot("script.find_usages", { symbol: "died" });
  assert.deepEqual(
    found.uses.map((u) => [u.path, u.line]),
    [
      ["res://actors/player.gd", 5],
      ["res://actors/player.gd", 22],
      ["res://main.gd", 6],
    ],
  );
  assert.equal(found.mentions, undefined);
  const all = await godot("script.find_usages", { symbol: "died", include_strings: true });
  assert.ok(all.mentions.some((m) => m.path === "res://main.tscn"));
  assert.ok(all.mentions.some((m) => m.text.includes("# died here")));
});

test("renames a property, a signal and a method, also in scenes and animations", async () => {
  godot.write(
    "anim.tscn",
    `[gd_scene load_steps=4 format=3]

[ext_resource type="PackedScene" path="res://actors/player.tscn" id="1"]

[sub_resource type="Animation" id="a"]
tracks/0/type = "method"
tracks/0/path = NodePath("P")
tracks/0/keys = {
"times": PackedFloat32Array(0),
"transitions": PackedFloat32Array(1),
"values": [{
"args": [],
"method": &"_on_button_pressed"
}]
}
tracks/1/type = "value"
tracks/1/path = NodePath("P:speed")
tracks/1/keys = {
"times": PackedFloat32Array(0),
"transitions": PackedFloat32Array(1),
"update": 0,
"values": [1.0]
}

[sub_resource type="AnimationLibrary" id="l"]
_data = {
&"x": SubResource("a")
}

[node name="Root" type="Node2D"]

[node name="P" parent="." instance=ExtResource("1")]

[node name="Anim" type="AnimationPlayer" parent="."]
libraries = {
&"": SubResource("l")
}
`,
  );
  godot.write(
    "other.gd",
    'extends Node\n\n\nfunc f(p: Player) -> void:\n\tp.speed = 1.0\n\tprint("speed", $speed)\n',
  );

  const dry = await godot("script.rename_symbol", { from: "speed", to: "pace", dry_run: true });
  assert.ok(godot.read("actors/player.gd").includes("var speed"));
  assert.deepEqual(dry.files.map((f) => f.path).sort(), [
    "res://actors/player.gd",
    "res://actors/player.tscn",
    "res://anim.tscn",
    "res://main.tscn",
    "res://other.gd",
  ]);
  assert.equal(dry.strings_to_check[0].path, "res://other.gd");

  await godot("script.rename_symbol", { from: "speed", to: "pace" });
  assert.match(godot.read("actors/player.gd"), /@export var pace := 300\.0/);
  assert.match(godot.read("actors/player.tscn"), /^pace = 250\.0$/m);
  assert.match(godot.read("main.tscn"), /^pace = 400\.0$/m);
  assert.match(godot.read("anim.tscn"), /NodePath\("P:pace"\)/);
  assert.match(godot.read("other.gd"), /p\.pace = 1\.0\n\tprint\("speed", \$speed\)/);
  assert.equal((await godot("node.get", { path: "Actors/Player" })).properties.pace, 400);

  await godot("script.rename_symbol", { from: "_on_button_pressed", to: "_on_start" });
  assert.match(godot.read("main.tscn"), /to="Actors\/Player" method="_on_start"/);
  assert.match(godot.read("anim.tscn"), /"method": &"_on_start"/);

  await godot("script.rename_symbol", { from: "died", to: "fell" });
  assert.match(godot.read("main.tscn"), /signal="fell" from="Actors\/Player"/);
  assert.equal((await godot("script.validate", { pattern: "*.gd", path: "main.gd" })).valid, true);
  godot.takeErrors();
});

test("refuses names that would break code", async () => {
  await godot.fails("script.rename_symbol", { from: "Player", to: "Hero" }, "script.is_class_name");
  await godot.fails("script.rename_symbol", { from: "lives", to: "for" }, "value.invalid");
  await godot.fails("script.rename_symbol", { from: "lives", to: "hurt" }, "script.name_taken");
  await godot.fails(
    "script.rename_symbol",
    { from: "lives", to: "velocity" },
    "script.builtin_name",
  );
  await godot.fails(
    "script.rename_symbol",
    { from: "position", to: "spot" },
    "script.symbol_not_declared",
  );
});
