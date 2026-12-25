import { strict as assert } from "node:assert";
import { createHash } from "node:crypto";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

import { AjvJsonSchemaValidator } from "@modelcontextprotocol/server/validators/ajv";

import { loadCatalog } from "../../dist/catalog.js";
import { selectTools } from "../../dist/tools/godot.js";

const { tools } = loadCatalog();

function folderWith(t, files) {
  const folder = mkdtempSync(join(tmpdir(), "terravolt-catalog-"));
  t.after(() => rmSync(folder, { recursive: true }));
  for (const [name, text] of Object.entries(files)) writeFileSync(join(folder, name), text);
  return folder;
}

test("an entry becomes a tool, with the file name as its category", (t) => {
  const entry = {
    title: "Open",
    description: "Open a scene.",
    properties: { path: { type: "string" } },
    required: ["path"],
    editorOnly: true,
  };
  const folder = folderWith(t, { "scene.json": JSON.stringify({ "scene.open": entry }) });
  assert.deepEqual(loadCatalog(folder).tools, [
    {
      name: "scene_open",
      title: "Open",
      description: "Open a scene.",
      category: "scene",
      readOnly: false,
      inputSchema: {
        type: "object",
        properties: { path: { type: "string" } },
        required: ["path"],
        additionalProperties: false,
      },
      method: "scene.open",
      editorOnly: true,
    },
  ]);
});

test("the hash covers the files in the order of their names, whatever their line ends are", (t) => {
  const folder = folderWith(t, { "b.json": "{\r\n}", "a.json": "{ }", "notes.txt": "no" });
  const expected = createHash("sha256").update("{ }{\n}").digest("hex");
  assert.equal(loadCatalog(folder).sha256, expected);
});

test("every tool has a name that MCP clients accept, and a title and description", () => {
  assert.equal(new Set(tools.map((tool) => tool.name)).size, tools.length);
  for (const tool of tools) {
    assert.match(tool.name, /^[a-z][a-z0-9_]{0,60}$/);
    assert.ok(tool.title && tool.title.length <= 60, tool.name);
    assert.match(tool.description, /\.$/, tool.name);
  }
});

test("every input schema compiles, and names only parameters that it has", () => {
  const ajv = new AjvJsonSchemaValidator();
  for (const { name, inputSchema } of tools) {
    assert.doesNotThrow(() => ajv.getValidator(inputSchema), name);
    for (const required of inputSchema.required) {
      assert.ok(required in inputSchema.properties, `${name}: ${required}`);
    }
    for (const [key, schema] of Object.entries(inputSchema.properties)) {
      assert.match(key, /^[a-z][a-z0-9_]*$/, name);
      assert.ok(
        schema.type || schema.enum || schema.oneOf || schema.description,
        `${name}: ${key}`,
      );
    }
  }
});

test("categories limit the tools, and an unknown one is an error", () => {
  const some = selectTools(tools, { categories: ["scene", "node"], readOnly: false });
  assert.deepEqual([...new Set(some.map((tool) => tool.category))].sort(), ["node", "scene"]);
  assert.throws(
    () => selectTools(tools, { categories: ["scene", "scnee"], readOnly: false }),
    /there is no tool category scnee\. The categories are .*scene/,
  );
});

test("read-only leaves out everything that changes something or runs code", () => {
  const names = new Set(
    selectTools(tools, { categories: undefined, readOnly: true }).map((tool) => tool.name),
  );
  for (const name of ["scene_list", "node_get", "project_info"]) assert.ok(names.has(name), name);
  for (const name of [
    "scene_create",
    "node_delete",
    "editor_execute_script",
    "runtime_evaluate",
    "runtime_call_method",
    "node_evaluate_expression",
  ]) {
    assert.ok(!names.has(name), name);
  }
});
