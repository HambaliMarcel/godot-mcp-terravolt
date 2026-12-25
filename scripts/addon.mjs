/**
 * Puts the addon into a Godot project and enables it.
 *
 *   npm run addon -- install <project>   copy it, or replace an older copy
 *   npm run addon -- link <project>      link it instead, to work on the addon itself
 *   npm run addon -- remove <project>
 */
import {
  cpSync,
  existsSync,
  lstatSync,
  mkdirSync,
  readFileSync,
  rmSync,
  symlinkSync,
  unlinkSync,
  writeFileSync,
} from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const source = fileURLToPath(new URL("../packages/godot-mcp-addon", import.meta.url));
const plugin = "res://addons/terravolt_mcp/plugin.cfg";

/** Change which plugins a project.godot enables, and nothing else in it. */
export function setPlugin(text, enabled) {
  const eol = text.includes("\r\n") ? "\r\n" : "\n";
  const line = /^enabled=PackedStringArray\((.*)\)[^\S\r\n]*$/m;
  const section = /^\[editor_plugins\][^\S\r\n]*$/m.exec(text);
  if (!section) {
    if (!enabled) return text;
    return `${text.trimEnd()}${eol}${eol}[editor_plugins]${eol}${eol}enabled=PackedStringArray("${plugin}")${eol}`;
  }
  const start = section.index + section[0].length;
  const next = text.slice(start).search(/^\[/m);
  const end = next < 0 ? text.length : start + next;
  const body = text.slice(start, end);
  const plugins = [...(line.exec(body)?.[1] ?? "").matchAll(/"([^"]*)"/g)].map(([, path]) => path);
  const wanted = plugins.filter((path) => path !== plugin).concat(enabled ? [plugin] : []);
  const list = `enabled=PackedStringArray(${wanted.map((path) => `"${path}"`).join(", ")})`;
  const changed = line.test(body) ? body.replace(line, () => list) : `${eol}${eol}${list}${body}`;
  return text.slice(0, start) + changed + text.slice(end);
}

function removeAddon(target) {
  const found = lstatSync(target, { throwIfNoEntry: false });
  if (!found) return;
  if (found.isSymbolicLink()) return unlinkSync(target);
  const config = join(target, "plugin.cfg");
  if (!existsSync(config) || !readFileSync(config, "utf8").includes('name="Terravolt MCP"')) {
    throw new Error(`${target} is something else, so it stays as it is.`);
  }
  rmSync(target, { recursive: true });
}

export function run(command, folder) {
  if (!["install", "link", "remove"].includes(command) || !folder) {
    throw new Error("Usage: npm run addon -- install|link|remove <project folder>");
  }
  const project = resolve(folder);
  const settings = join(project, "project.godot");
  if (!existsSync(settings)) throw new Error(`There is no project.godot in ${project}.`);

  const target = join(project, "addons", "terravolt_mcp");
  removeAddon(target);
  if (command !== "remove") {
    mkdirSync(dirname(target), { recursive: true });
    if (command === "link") symlinkSync(source, target, "junction");
    else cpSync(source, target, { recursive: true, filter: (file) => !file.endsWith(".uid") });
  }
  const before = readFileSync(settings, "utf8");
  const after = setPlugin(before, command !== "remove");
  if (after !== before) writeFileSync(settings, after);
  return target;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const [command, folder] = process.argv.slice(2);
  try {
    const target = run(command, folder);
    const done = { install: "Copied to", link: "Linked at", remove: "Removed" }[command];
    console.log(`${done} ${target}. Restart the Godot editor if this project is open in it.`);
  } catch (error) {
    console.error(error.message);
    process.exit(1);
  }
}
