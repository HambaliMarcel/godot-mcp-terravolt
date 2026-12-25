/** The server together with a real Godot editor, which runs without a window. */
import { strict as assert } from "node:assert";
import test from "node:test";

import { caller, connectClient, patience } from "../lib/client.mjs";
import { openEditor } from "../../../../tests/lib/editor.mjs";
import { godotBinary } from "../../../../tests/lib/project.mjs";

test("the tools work in the editor, and on the files once it is closed", async (t) => {
  const editor = await openEditor();
  t.after(() => editor.close());
  // The server finds the token of the editor in the home folder.
  const client = await connectClient(t, ["--godot-port", String(editor.port)], {
    HOME: editor.home,
    USERPROFILE: editor.home,
    TERRAVOLT_GODOT_BINARY: godotBinary(),
    TERRAVOLT_PROJECT_PATH: editor.folder,
    ...patience,
  });
  const call = caller(client);
  const names = async () => JSON.stringify((await call("scene_get_tree")).result);

  assert.equal((await call("router_status")).result.next_call, "editor");
  assert.equal((await call("scene_open", { path: "main.tscn" })).ran_in, "editor");
  const added = await call("node_add", { type: "Marker2D", name: "Goal" });
  assert.equal(added.ran_in, "editor");
  assert.doesNotMatch(editor.read("main.tscn"), /Goal/, "the user decides when to save");
  assert.match(await names(), /"Goal"/);
  assert.equal((await call("editor_run_undo")).ok, true);
  assert.doesNotMatch(await names(), /"Goal"/);

  await call("node_add", { type: "Marker2D", name: "Exit" });
  assert.equal((await call("scene_save")).ok, true);
  assert.match(editor.read("main.tscn"), /Exit/);

  await editor.kill();
  const later = await call("node_add", {
    type: "Marker2D",
    name: "Later",
    scene_path: "main.tscn",
  });
  assert.equal(later.ran_in, "headless", JSON.stringify(later));
  assert.match(editor.read("main.tscn"), /Exit[\s\S]*Later/);
  await client.close();
});
