import { createHash } from "node:crypto";
import { readFileSync, readdirSync } from "node:fs";
import { basename, join } from "node:path";
import { fileURLToPath } from "node:url";

import type { JsonSchema, Tool } from "./tools/tool.js";

/** The addon in the same checkout. Headless Godot runs from there. */
export const ADDON_FOLDER = fileURLToPath(new URL("../../godot-mcp-addon/", import.meta.url));

/** A tool that runs inside Godot. */
export type GodotTool = Tool & {
  /** The name in the addon: `scene.open` for the tool `scene_open`. */
  readonly method: string;
  readonly editorOnly: boolean;
};

export type Catalog = { readonly tools: readonly GodotTool[]; readonly sha256: string };

/** One entry of a file in the addon's `catalog/` folder. */
type Entry = {
  title: string;
  description: string;
  properties?: Record<string, JsonSchema>;
  required?: string[];
  readOnly?: boolean;
  editorOnly?: boolean;
};

/** Read the tools from the addon. It reads the same files and reports the same hash. */
export function loadCatalog(folder = join(ADDON_FOLDER, "catalog")): Catalog {
  const hash = createHash("sha256");
  const tools: GodotTool[] = [];
  const files = readdirSync(folder).filter((name) => name.endsWith(".json"));
  for (const file of files.sort()) {
    const text = readFileSync(join(folder, file), "utf8").replaceAll("\r", "");
    hash.update(text);
    for (const [method, entry] of Object.entries(JSON.parse(text) as Record<string, Entry>)) {
      tools.push(toTool(basename(file, ".json"), method, entry));
    }
  }
  return { tools, sha256: hash.digest("hex") };
}

function toTool(category: string, method: string, entry: Entry): GodotTool {
  const { title, description, properties = {}, required = [] } = entry;
  return {
    // Some MCP clients refuse names with dots.
    name: method.replaceAll(".", "_"),
    title,
    description,
    category,
    readOnly: entry.readOnly === true,
    inputSchema: { type: "object", properties, required, additionalProperties: false },
    method,
    editorOnly: entry.editorOnly === true,
  };
}
