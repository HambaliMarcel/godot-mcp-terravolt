import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const godot = await openProject();
after(() => godot.close());

const buses = async () => (await godot("audio.list_buses")).buses;
const layout = () => godot.read("default_bus_layout.tres");

test("lists the Master bus of a project without a layout", async () => {
  const { layout: path, buses: list } = await godot("audio.list_buses");
  assert.equal(path, "res://default_bus_layout.tres");
  assert.deepEqual(
    list.map((b) => b.name),
    ["Master"],
  );
  assert.ok(!godot.exists(path));
});

test("adds buses and saves them in the layout file", async () => {
  const music = await godot("audio.add_bus", { name: "Music", volume_db: -6 });
  assert.equal(music.send_to, "Master");
  await godot("audio.add_bus", { name: "Drums", send_to: "Music" });
  await godot("audio.add_bus", { name: "SFX", index: 1 });
  assert.deepEqual(
    (await buses()).map((b) => b.name),
    ["Master", "SFX", "Music", "Drums"],
  );
  assert.match(layout(), /&"Music"[\s\S]*volume_db = -6\.0/);
  await godot.fails("audio.add_bus", { name: "Music" }, "audio.bus_exists");
  await godot.fails(
    "audio.add_bus",
    { name: "Voice", send_to: "Drums", index: 1 },
    "audio.send_invalid",
  );
  await godot.fails("audio.add_bus", { name: "Voice", send_to: "Nope" }, "audio.bus_unknown");
});

test("changes a bus, and the sends follow a new name", async () => {
  const bus = await godot("audio.set_bus", {
    bus: "Music",
    name: "Songs",
    mute: true,
    solo: true,
    bypass_effects: true,
    volume_db: 3,
  });
  assert.deepEqual(
    [bus.name, bus.mute, bus.solo, bus.bypass_effects, bus.volume_db],
    ["Songs", true, true, true, 3],
  );
  assert.equal((await buses()).find((b) => b.name === "Drums").send_to, "Songs");
  assert.match(layout(), /send = &"Songs"/);
  await godot.fails("audio.set_bus", { bus: "Songs", send_to: "Drums" }, "audio.send_invalid");
  await godot.fails("audio.set_bus", { bus: "Master", name: "Main" }, "audio.master_bus");
  await godot.fails("audio.set_bus", { bus: "Nope", mute: true }, "audio.bus_unknown");
});

test("adds effects with properties", async () => {
  await godot("audio.add_effect", { bus: "SFX", type: "Reverb", properties: { room_size: 0.9 } });
  const bus = await godot("audio.add_effect", { bus: "SFX", type: "low_pass_filter", index: 0 });
  assert.deepEqual(
    bus.effects.map((e) => e.type),
    ["AudioEffectLowPassFilter", "AudioEffectReverb"],
  );
  assert.match(layout(), /room_size = 0\.9/);
  await godot.fails("audio.add_effect", { bus: "SFX", type: "Wobble" }, "audio.effect_unknown");
  await godot.fails(
    "audio.add_effect",
    { bus: "SFX", type: "Reverb", properties: { nope: 1 } },
    "value.invalid",
  );
  assert.equal((await buses())[1].effects.length, 2);
});

test("removes a bus and sends its senders elsewhere", async () => {
  await godot.fails("audio.remove_bus", { bus: "Master" }, "audio.master_bus");
  await godot.fails("audio.remove_bus", { bus: "Songs", send_to: "Drums" }, "audio.send_invalid");
  const removed = await godot("audio.remove_bus", { bus: "Songs", send_to: "SFX" });
  assert.deepEqual(removed, { removed: "Songs", rerouted: ["Drums"], send_to: "SFX" });
  assert.doesNotMatch(layout(), /Songs/);
  assert.match(layout(), /send = &"SFX"/);
});

test("reads a layout that changed on disk", async () => {
  godot.write("default_bus_layout.tres", layout().replace('&"Drums"', '&"Percussion"'));
  assert.ok((await buses()).some((b) => b.name === "Percussion"));
});
