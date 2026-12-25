import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const shader = `shader_type canvas_item;
#include "common.gdshaderinc"
uniform float strength : hint_range(0.0, 2.0, 0.5) = 1.5; // = 9.0;
uniform vec4 tint : source_color = vec4(1.0, 0.0, 0.0, 1.0);
uniform int mode : hint_enum("Off", "On") = 1;
uniform sampler2D noise;
void fragment() {
	COLOR = tint * strength;
}
`;
const material = `[gd_resource type="ShaderMaterial" load_steps=2 format=3]

[ext_resource type="Shader" path="res://fx/glow.gdshader" id="1"]

[resource]
shader = ExtResource("1")
shader_parameter/strength = 0.5
`;

const godot = await openProject({
  files: {
    "fx/common.gdshaderinc": "uniform float shared = 2.0;\n",
    "fx/glow.gdshader": shader,
    "fx/glow.tres": material,
    "fx/bad.gdshader": "shader_type canvas_item;\nvoid fragment() {\n\tCOLOR = nope;\n}\n",
    "fx/lonely.gdshaderinc": "float f() { return 1.0; }\n",
    "fx/untyped.gdshader": "void fragment() {}\n",
    "fx/visual.tres": '[gd_resource type="VisualShader" format=3]\n\n[resource]\n',
  },
});
after(() => godot.close());

test("lists shaders and the materials that use them", async () => {
  const found = await godot("shader.list");
  assert.ok(found.shaders.includes("res://fx/glow.gdshader"));
  assert.ok(found.shaders.includes("res://fx/common.gdshaderinc"));
  assert.deepEqual(found.shader_resources, ["res://fx/visual.tres"]);
  assert.equal((await godot("shader.validate", { path: "fx/visual.tres" })).valid, true);
  assert.deepEqual((await godot("shader.list_params", { path: "fx/visual.tres" })).params, []);
  assert.deepEqual(found.materials, [
    { path: "res://fx/glow.tres", shader: "res://fx/glow.gdshader" },
  ]);
});

test("reports the compiler with line numbers", async () => {
  assert.deepEqual(await godot("shader.validate", { path: "fx/glow.gdshader" }), {
    valid: true,
    problems: [],
  });
  assert.equal((await godot("shader.validate", { path: "fx/common.gdshaderinc" })).valid, true);
  const bad = await godot("shader.validate", { path: "fx/bad.gdshader" });
  assert.equal(bad.valid, false);
  assert.equal(bad.problems[0].line, 3);
  assert.match(bad.problems[0].message, /nope/);
  assert.equal((await godot("shader.validate", { path: "fx/untyped.gdshader" })).valid, false);
  await godot.fails("shader.validate", { path: "fx/lonely.gdshaderinc" }, "shader.cannot_check");
  await godot.fails("shader.list_params", { path: "fx/bad.gdshader" }, "shader.compile_error");

  godot.write("fx/common.gdshaderinc", "uniform float shared = 2.0;\nfloat g() { return zz; }\n");
  const through = await godot("shader.validate", { path: "fx/common.gdshaderinc" });
  assert.deepEqual(
    [through.problems[0].path, through.problems[0].line],
    ["res://fx/common.gdshaderinc", 2],
  );
  godot.write("fx/common.gdshaderinc", "uniform float shared = 2.0;\n");
  godot.takeErrors();
});

test("lists uniforms with type, default, range and the material's value", async () => {
  const { params } = await godot("shader.list_params", { path: "fx/glow.tres" });
  const by = Object.fromEntries(params.map((p) => [p.name, p]));
  assert.deepEqual(by.strength, {
    name: "strength",
    type: "float",
    default: "1.5",
    range: { min: 0, max: 2, step: 0.5 },
    value: 0.5,
  });
  assert.equal(by.shared.default, "2.0");
  assert.equal(by.tint.default, "vec4(1.0, 0.0, 0.0, 1.0)");
  assert.equal(by.tint.value, null);
  assert.deepEqual(by.mode.values, ["Off", "On"]);
  assert.equal(by.noise.default, null);
});

test("sets uniforms in a material file, or none of them", async () => {
  await godot.fails(
    "shader.set_material_params",
    { material_path: "fx/glow.tres", params: { strength: 1, nope: 1 } },
    "shader.uniform_unknown",
  );
  await godot.fails(
    "shader.set_material_params",
    { material_path: "fx/glow.tres", params: { strength: "a" } },
    "value.invalid",
  );
  assert.equal(godot.read("fx/glow.tres").includes("shader_parameter/strength = 0.5"), true);
  const set = await godot("shader.set_material_params", {
    material_path: "fx/glow.tres",
    params: { strength: 1.25, tint: "#00ff00" },
  });
  assert.equal(set.changed.strength.before, 0.5);
  assert.match(godot.read("fx/glow.tres"), /shader_parameter\/strength = 1\.25/);
  assert.match(godot.read("fx/glow.tres"), /shader_parameter\/tint = Color\(0, 1, 0, 1\)/);
});

test("sets uniforms on the material of a node", async () => {
  await godot.fails(
    "shader.set_material_params",
    { path: "Actors", params: { strength: 1 } },
    "shader.no_material",
  );
  await godot("node.modify", {
    path: "Actors",
    properties: {
      material: { class: "ShaderMaterial", properties: { shader: "res://fx/glow.gdshader" } },
    },
  });
  await godot("shader.set_material_params", { path: "Actors", params: { strength: 0.25 } });
  assert.match(godot.read("main.tscn"), /shader_parameter\/strength = 0\.25/);
});
