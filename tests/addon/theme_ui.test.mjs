import assert from "node:assert/strict";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

const godot = await openProject();
after(() => godot.close());

const file = { theme_path: "ui/theme.tres" };
const button = { path: "UI/Start" };

test("creates a theme file with items and changes them", async () => {
  const made = await godot("theme_ui.set", {
    ...file,
    type: "Button",
    colors: { font_color: "#ff0000" },
    constants: { h_separation: 9 },
    font_sizes: { font_size: 20 },
    styleboxes: {
      normal: {
        bg_color: "#112233",
        corner_radius: 6,
        border_width: { left: 2 },
        border_color: "#ffffff",
      },
    },
    default_font_size: 18,
  });
  assert.equal(made.created, true);
  await godot("theme_ui.set", {
    ...file,
    type: "Button",
    styleboxes: { normal: { content_margin: 4 } },
  });
  const { types, default_font_size } = await godot("theme_ui.describe", file);
  assert.equal(default_font_size, 18);
  assert.equal(types.Button.colors.font_color, "#ff0000");
  assert.deepEqual(types.Button.styleboxes.normal, {
    bg_color: "#112233",
    border_width: { left: 2, top: 0, right: 0, bottom: 0 },
    corner_radius: 6,
    content_margin: 4,
    border_color: "#ffffff",
  });
  assert.match(godot.read("ui/theme.tres"), /Button\/constants\/h_separation = 9/);
  await godot("theme_ui.set", { ...file, type: "Button", constants: { h_separation: null } });
  assert.doesNotMatch(godot.read("ui/theme.tres"), /h_separation/);
});

test("makes type variations and refuses unknown names", async () => {
  await godot("theme_ui.set", {
    ...file,
    type: "Danger",
    base_type: "Button",
    colors: { font_color: "#aa0000" },
  });
  assert.equal((await godot("theme_ui.describe", file)).types.Danger.base_type, "Button");
  const before = godot.read("ui/theme.tres");
  const error = await godot.fails(
    "theme_ui.set",
    { ...file, type: "Button", colors: { font_color: "#000000", nope: "#000000" } },
    "theme_ui.item_unknown",
  );
  assert.match(error.hint, /font_hover_color/);
  await godot.fails(
    "theme_ui.set",
    { ...file, type: "Buton", colors: { font_color: "#000000" } },
    "theme_ui.type_unknown",
  );
  await godot.fails(
    "theme_ui.set",
    { ...file, type: "Button", styleboxes: { normal: { radius: 1 } } },
    "value.invalid",
  );
  await godot.fails(
    "theme_ui.set",
    { ...file, type: "Button", colors: { font_color: "reddish" } },
    "value.invalid",
  );
  await godot.fails(
    "theme_ui.set",
    { ...file, colors: { font_color: "#000000" } },
    "protocol.invalid_params",
  );
  assert.equal(godot.read("ui/theme.tres"), before);
});

test("sets overrides of a control and shows what it uses", async () => {
  await godot("node.modify", { path: "UI/Start", properties: { theme: "res://ui/theme.tres" } });
  let now = await godot("theme_ui.describe", button);
  assert.deepEqual(now.overrides, {});
  assert.equal(now.effective.colors.font_color, "#ff0000");
  assert.equal(now.effective.font_sizes.font_size, 20);
  await godot("node.modify", { path: "UI/Start", properties: { theme_type_variation: "Danger" } });
  assert.equal((await godot("theme_ui.describe", button)).effective.colors.font_color, "#aa0000");

  await godot("theme_ui.set", {
    ...button,
    colors: { font_color: "#00ff00" },
    styleboxes: { hover: { bg_color: "#000000" } },
  });
  now = await godot("theme_ui.describe", button);
  assert.equal(now.overrides.colors.font_color, "#00ff00");
  assert.equal(now.effective.styleboxes.hover.bg_color, "#000000");
  assert.match(godot.read("main.tscn"), /theme_override_colors\/font_color = Color\(0, 1, 0, 1\)/);
  await godot("theme_ui.set", { ...button, colors: { font_color: null } });
  assert.doesNotMatch(godot.read("main.tscn"), /theme_override_colors/);
  await godot.fails(
    "theme_ui.set",
    { ...button, type: "Button", colors: { font_color: "#000000" } },
    "protocol.invalid_params",
  );
  await godot.fails("theme_ui.set", { ...button, constants: { nope: 1 } }, "theme_ui.item_unknown");
  await godot.fails("theme_ui.describe", { path: "Camera" }, "node.wrong_type");
});

test("needs the editor for a preview", async () => {
  await godot.fails("theme_ui.preview", file, "editor.not_available");
});
