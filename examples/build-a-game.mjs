/**
 * Builds a small platformer with nothing but tool calls, plays it, and says how it went.
 *
 *   npm run example -- [folder]
 *
 * An AI assistant works the same way: it starts the MCP server and calls its tools.
 */
import { existsSync, mkdirSync, readdirSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import { Client } from "@modelcontextprotocol/client";
import { StdioClientTransport } from "@modelcontextprotocol/client/stdio";

const folder = resolve(process.argv[2] ?? "coin-run");
if (existsSync(folder) && readdirSync(folder).length > 0) {
  console.error(`${folder} is not empty. Name a new folder: npm run example -- <folder>`);
  process.exit(1);
}
mkdirSync(folder, { recursive: true });
writeFileSync(join(folder, "project.godot"), "config_version=5\n");

/** The first call also imports the project, which takes a while on a slow computer. */
const PATIENCE_MS = 300_000;

const server = fileURLToPath(new URL("../packages/mcp-server/dist/index.js", import.meta.url));
const client = new Client({ name: "build-a-game", version: "1.0.0" });
await client.connect(
  new StdioClientTransport({
    command: process.execPath,
    args: [server, "--project", folder],
    env: {
      ...process.env,
      // No editor listens on port 1, so the example never changes the project that is open in Godot.
      TERRAVOLT_GODOT_PORT: "1",
      TERRAVOLT_REQUEST_TIMEOUT_MS: String(PATIENCE_MS),
      TERRAVOLT_HEADLESS_BOOT_TIMEOUT_MS: String(PATIENCE_MS),
      TERRAVOLT_LOG_LEVEL: "warn",
    },
  }),
);

let calls = 0;

async function call(tool, params = {}) {
  calls += 1;
  const start = performance.now();
  const answer = await client.callTool({ name: tool, arguments: params }, { timeout: PATIENCE_MS });
  if (answer.isError) throw new Error(`${tool}: ${answer.content[0].text}`);
  const subject = params.template ?? params.name ?? params.path ?? params.scene ?? "";
  console.log(
    `${tool.padEnd(24)} ${subject.padEnd(28)} ${Math.round(performance.now() - start)} ms`,
  );
  return answer.structuredContent.result;
}

const box = (width, height) => [
  [-width / 2, -height / 2],
  [width / 2, -height / 2],
  [width / 2, height / 2],
  [-width / 2, height / 2],
];
const shape = (type, properties) => ({
  type: "CollisionShape2D",
  properties: { shape: { class: type, properties } },
});
const drawing = (polygon, color, position = [0, 0]) => ({
  type: "Polygon2D",
  properties: { polygon, color, position },
});

const COLORS = {
  sky: "#0b2a3a",
  farHills: "#0f3a4e",
  nearHills: "#134c64",
  ground: "#118ab2",
  grass: "#6fd3ea",
  hero: "#f8f4e3",
  enemy: "#ef476f",
  coin: "#ffd166",
  flag: "#06d6a0",
};

/** A block whose top left corner is at x, y. */
const platform = (name, x, y, width) => ({
  type: "StaticBody2D",
  name,
  properties: { position: [x + width / 2, y + 200] },
  children: [
    shape("RectangleShape2D", { size: [width, 400] }),
    drawing(box(width, 400), COLORS.ground),
    drawing(box(width, 8), COLORS.grass, [0, -196]),
  ],
});

/** Hills that move slower than the level when the camera moves, and repeat for ever. */
const hills = (name, color, speed, top) => ({
  type: "Parallax2D",
  name,
  properties: { scroll_scale: [speed, speed], repeat_size: [960, 0], repeat_times: 3 },
  children: [
    drawing(
      [
        [0, top + 90],
        [180, top],
        [390, top + 120],
        [640, top + 20],
        [810, top + 110],
        [960, top + 90],
        [960, 1400],
        [0, 1400],
      ],
      color,
    ),
  ],
});

/** Gives the figure of a template a color and eyes. */
async function dress(scene, color) {
  await call("node_modify", { path: "Body", properties: { color }, scene_path: scene });
  for (const [name, x] of [
    ["LeftEye", -2],
    ["RightEye", 6],
  ]) {
    await call("node_add", {
      type: "Polygon2D",
      name,
      properties: { position: [x, -8], polygon: box(4, 8), color: COLORS.sky },
      scene_path: scene,
    });
  }
}

const LEVEL = "res://level.tscn";
const COINS = [
  [300, 440],
  [550, 390],
  [850, 440],
  [1330, 380],
  [1800, 440],
];

async function build() {
  await call("project_set_settings", {
    settings: {
      "application/config/name": "Coin Run",
      "display/window/stretch/mode": "canvas_items",
      "rendering/environment/defaults/default_clear_color": COLORS.sky,
    },
  });

  // The templates bring their scenes, scripts and input actions.
  await call("template_create", { template: "player_2d", options: { demo: false } });
  await call("template_create", { template: "enemy_2d", options: { demo: false } });
  await call("template_create", { template: "hud" });
  await call("template_create", {
    template: "main_menu",
    options: { title: "Coin Run", game_scene: LEVEL },
  });
  await call("template_create", {
    template: "pause_menu",
    options: { menu_scene: "res://main_menu/main_menu.tscn" },
  });

  await call("script_write", {
    path: "res://player/hero.gd",
    content: `extends "player.gd"
## The player of the template, who can also get hurt.

signal health_changed(health: int, max_health: int)

const MAX_HEALTH := 100

var health := MAX_HEALTH


func take_damage(amount: int) -> void:
	health = maxi(health - amount, 0)
	health_changed.emit(health, MAX_HEALTH)
`,
  });
  await call("node_attach_script", {
    path: ".",
    script_path: "res://player/hero.gd",
    replace: true,
    scene_path: "res://player/player.tscn",
  });

  await dress("res://player/player.tscn", COLORS.hero);
  await dress("res://enemy/enemy.tscn", COLORS.enemy);
  await call("node_modify", {
    path: "Camera2D",
    properties: { zoom: [1.5, 1.5], offset: [90, -70] },
    scene_path: "res://player/player.tscn",
  });

  await call("theme_ui_set", {
    path: "Margin/Rows/HealthBar",
    styleboxes: { fill: { bg_color: COLORS.enemy }, background: { bg_color: COLORS.farHills } },
    scene_path: "res://hud/hud.tscn",
  });

  await call("script_write", {
    path: "res://coin.gd",
    content: `extends Area2D

signal collected


func _on_body_entered(body: Node2D) -> void:
	if body.is_in_group("player"):
		collected.emit()
		queue_free()
`,
  });
  await call("scene_create", {
    path: "res://coin.tscn",
    root_type: "Area2D",
    root_name: "Coin",
    properties: { script: "res://coin.gd" },
    children: [
      shape("CircleShape2D", { radius: 14 }),
      drawing(
        [
          [0, -14],
          [10, 0],
          [0, 14],
          [-10, 0],
        ],
        COLORS.coin,
      ),
    ],
  });
  await call("signal_connect", {
    path: ".",
    signal: "body_entered",
    target_path: ".",
    method: "_on_body_entered",
    scene_path: "res://coin.tscn",
  });

  await call("script_write", {
    path: "res://level.gd",
    content: `extends Node2D
## A level ends at the flag. Falling down or losing all health starts it again.

var finished := false


func _ready() -> void:
	$Hud.follow($Player)
	$Hud.died.connect(_restart)


func _physics_process(_delta: float) -> void:
	if $Player.position.y > 900.0:
		_restart()


func _restart() -> void:
	get_tree().reload_current_scene.call_deferred()


func _on_flag_body_entered(body: Node2D) -> void:
	if body == $Player:
		finished = true
		$Player.set_physics_process(false)
`,
  });
  await call("scene_create", {
    path: LEVEL,
    root_name: "Level",
    properties: { script: "res://level.gd" },
    children: [
      hills("FarHills", COLORS.farHills, 0.2, 60),
      hills("NearHills", COLORS.nearHills, 0.5, 190),
      platform("Start", 0, 480, 500),
      platform("Middle", 600, 480, 500),
      platform("Step", 1200, 420, 280),
      platform("End", 1580, 480, 700),
      ...COINS.map((position, index) => ({
        type: "res://coin.tscn",
        name: `Coin${index + 1}`,
        properties: { position },
      })),
      {
        type: "Area2D",
        name: "Flag",
        properties: { position: [2200, 440] },
        children: [
          shape("RectangleShape2D", { size: [20, 80] }),
          drawing(
            [
              [-3, -60],
              [40, -45],
              [3, -30],
              [3, 40],
              [-3, 40],
            ],
            COLORS.flag,
          ),
        ],
      },
      { type: "res://player/player.tscn", name: "Player", properties: { position: [80, 440] } },
      { type: "res://enemy/enemy.tscn", name: "Enemy", properties: { position: [1950, 460] } },
      { type: "res://hud/hud.tscn", name: "Hud" },
      { type: "res://pause_menu/pause_menu.tscn", name: "PauseMenu" },
    ],
  });
  for (const index of COINS.keys()) {
    await call("signal_connect", {
      path: `Coin${index + 1}`,
      signal: "collected",
      target_path: "Hud",
      method: "add_score",
      binds: [10],
      scene_path: LEVEL,
    });
  }
  await call("signal_connect", {
    path: "Flag",
    signal: "body_entered",
    target_path: ".",
    method: "_on_flag_body_entered",
    scene_path: LEVEL,
  });
  await call("project_set_main_scene", { path: "res://main_menu/main_menu.tscn" });
}

/** Walk to the right, jump at each edge and over the enemy, and see what the HUD says at the end. */
async function play() {
  const jumpAt = (x) => [
    { path: "/root/Level/Player", wait_until: `position.x > ${x}`, timeout_ms: 20_000 },
    { input: { sequence: [{ action: "jump", hold_ms: 400 }] } },
  ];
  await call("runtime_start_headless", { scene: LEVEL });
  const played = await call("testing_run_scenario", {
    steps: [
      { input: { sequence: [{ action: "move_right", hold_ms: 0, then_release: false }] } },
      ...[470, 1070, 1450, 1850].flatMap(jumpAt),
      { path: "/root/Level", wait_until: "finished", timeout_ms: 20_000 },
      { check: { path: "/root/Level/Hud", expression: "score", equals: COINS.length * 10 } },
    ],
  });
  const { value: health } = await call("runtime_evaluate", {
    path: "/root/Level/Hud",
    expression: "health",
  });
  await call("runtime_stop");
  if (!played.passed) {
    throw new Error(`The level could not be finished:\n${JSON.stringify(played, null, 2)}`);
  }
  return health;
}

try {
  await build();
  const health = await play();
  console.log(`
The player collected all ${COINS.length} coins and reached the flag with ${health} health.
The game took ${calls} tool calls.
Open ${folder} in Godot and press F5 to play it yourself.`);
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
} finally {
  await client.close();
}
