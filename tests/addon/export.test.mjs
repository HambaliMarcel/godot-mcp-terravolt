import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import {
  chmodSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, test } from "node:test";

import { openProject } from "../lib/project.mjs";

// Godot gets its own settings folders, and TERRAVOLT_ADB points it at a fake adb. The real adb and the
// devices of this computer are never used.
const sandbox = mkdtempSync(join(tmpdir(), "terravolt-export-"));
const tools = join(sandbox, "sdk", "platform-tools");
const calls = join(tools, "calls.txt");
mkdirSync(tools, { recursive: true });
for (const name of ["APPDATA", "XDG_CONFIG_HOME", "XDG_DATA_HOME"])
  process.env[name] = join(sandbox, name);
process.env.TERRAVOLT_ADB = join(tools, process.platform === "win32" ? "adb.exe" : "adb");

function makeFakeAdb() {
  if (process.platform !== "win32") {
    const script = `#!/bin/sh
echo "$@" >> "$(dirname "$0")/calls.txt"
if [ "$1" = devices ]; then
  printf 'List of devices attached\\nfake-1 device product:x model:Pixel_Fake transport_id:1\\nfake-2 unauthorized transport_id:2\\n'
else
  echo Success
fi
`;
    writeFileSync(join(tools, "adb"), script);
    chmodSync(join(tools, "adb"), 0o755);
    return;
  }
  const source = join(tools, "adb.cs");
  writeFileSync(
    source,
    `using System; using System.IO;
class Adb {
  static void Main(string[] args) {
    var here = AppDomain.CurrentDomain.BaseDirectory;
    File.AppendAllText(Path.Combine(here, "calls.txt"), string.Join(" ", args) + "\\n");
    if (args[0] == "devices")
      Console.Write("List of devices attached\\nfake-1 device product:x model:Pixel_Fake transport_id:1\\nfake-2 unauthorized transport_id:2\\n");
    else
      Console.WriteLine("Success");
  }
}`,
  );
  const csc = join(process.env.SystemRoot, "Microsoft.NET", "Framework64", "v4.0.30319", "csc.exe");
  const built = spawnSync(csc, ["/nologo", `/out:${join(tools, "adb.exe")}`, source], {
    encoding: "utf8",
  });
  assert.equal(built.status, 0, built.stdout);
}

makeFakeAdb();

const preset = (index, name, platform, path, options = "") => `[preset.${index}]

name="${name}"
platform="${platform}"
runnable=true
export_filter="all_resources"
include_filter=""
exclude_filter=""
export_path="${path}"

[preset.${index}.options]

${options}
`;

const godot = await openProject({
  files: {
    "export_presets.cfg":
      preset(0, "Windows", "Windows Desktop", "build/game.exe", 'custom_template/debug=""') +
      preset(
        1,
        "Android",
        "Android",
        "build/game.apk",
        'custom_template/debug="res://no-template.apk"\npackage/unique_name="org.test.$genname"\nkeystore/debug_password="hunter2"',
      ) +
      preset(
        2,
        "Broken",
        "Windows Desktop",
        "build/broken.exe",
        'custom_template/release="res://no-template.exe"',
      ),
    "build/ready.apk": "not a real apk",
  },
});
after(async () => {
  await godot.close();
  rmSync(sandbox, { recursive: true, force: true, maxRetries: 5 });
});

test("lists the presets without their passwords", async () => {
  const out = await godot("export.list_presets");
  assert.deepEqual(out.presets[0], {
    name: "Windows",
    platform: "Windows Desktop",
    runnable: true,
    export_path: "build/game.exe",
  });
  assert.equal(out.presets.length, 3);
  // Whether templates are installed depends on the computer.
  assert.equal(typeof out.templates.installed, "boolean");
  assert.match(out.templates.path, /export_templates\/\d+\.\d+(\.\d+)?\.\w+/);
  assert.doesNotMatch(JSON.stringify(out), /hunter2/);
});

test("builds a pack file, and replaces an old one", async () => {
  const built = await godot("export.build", {
    preset: "Windows",
    pack_only: true,
    timeout_ms: 60_000,
  });
  assert.equal(built.path, "res://build/game.pck");
  assert.ok(built.size_bytes > 0);
  const again = await godot("export.build", {
    preset: "Windows",
    pack_only: true,
    output_path: "build/game.pck",
  });
  assert.ok(again.size_bytes > 0);
  assert.equal(godot.exists("build/game.pck.previous"), false);
});

test("reports a failed export with the output of Godot, and keeps the old file", async () => {
  godot.write("build/broken.exe", "old");
  const error = await godot.fails("export.build", { preset: "Broken" }, "export.failed");
  assert.match(error.hint, /template/i);
  assert.equal(godot.read("build/broken.exe"), "old");
  await godot.fails("export.build", { preset: "Nope" }, "export.preset_unknown");
  await godot.fails(
    "export.build",
    { preset: "Windows", pack_only: true, output_path: "a.exe" },
    "file.wrong_type",
  );
});

test("lists Android devices", async () => {
  const { devices } = await godot("export.list_android_devices");
  assert.deepEqual(devices, [
    { serial: "fake-1", state: "device", model: "Pixel_Fake" },
    { serial: "fake-2", state: "unauthorized" },
  ]);
});

test("installs an APK and starts the app", async () => {
  const done = await godot("export.install_android", { apk_path: "build/ready.apk", launch: true });
  assert.deepEqual(done, { installed: true, device: "fake-1", launched: "org.test.gameone" });
  const log = readFileSync(calls, "utf8");
  assert.match(log, /-s fake-1 install -r .*ready\.apk/);
  assert.match(log, /-s fake-1 shell monkey -p org\.test\.gameone /);
  await godot.fails(
    "export.install_android",
    { apk_path: "build/ready.apk", device: "fake-2" },
    "android.device_unknown",
  );
  await godot.fails(
    "export.install_android",
    { apk_path: "build/none.apk" },
    "android.apk_not_found",
  );
  await godot.fails("export.install_android", { preset: "Windows" }, "export.preset_unknown");
  await godot.fails("export.install_android", {}, "protocol.invalid_params");
  // Building first fails here, because the template of the preset does not exist.
  await godot.fails("export.install_android", { preset: "Android" }, "export.failed");
  assert.ok(existsSync(calls));
});
