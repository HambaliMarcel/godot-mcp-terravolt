import { McpServer } from "@modelcontextprotocol/server";
import { serveStdio, type StdioServerHandle } from "@modelcontextprotocol/server/stdio";

import { loadCatalog } from "./catalog.js";
import type { Config } from "./config.js";
import { EditorLink } from "./editor/link.js";
import { HeadlessGodot } from "./headless/session.js";
import type { Logger } from "./logger.js";
import { godotTool, selectTools } from "./tools/godot.js";
import { localTools } from "./tools/local.js";
import { Metrics } from "./tools/metrics.js";
import { registerTool } from "./tools/register.js";

const INSTRUCTIONS = `These tools work on one Godot 4 project. They run in the open Godot editor when it is there, and in headless Godot otherwise; "ran_in" in the answer says which. In the editor a change can be undone and is saved with scene_save. Headless Godot saves every change at once. Most tools take "_mode": "auto" (the default), "editor" or "headless".

Files are res:// paths. Nodes are paths from the root of the open scene, and "." is the root. Values are JSON: [1, 2] or {"x": 1, "y": 2} for a vector, "#ff8800" for a color, the name for an enum value.

Look before you change something: scene_get_tree shows the nodes of a scene and node_get the properties of a node. The runtime tools need a running game: start it with runtime_play, or without a window with runtime_start_headless. When calls do not reach Godot, router_status says what is missing.`;

export type Router = {
  /** Serve MCP on stdin and stdout. */
  serve(): void;
  /** Stop headless Godot and close the connections. */
  shutdown(): Promise<void>;
};

export function createRouter(config: Config, version: string, log: Logger): Router {
  const catalog = loadCatalog();
  const editor = new EditorLink(config, log);
  const headless = new HeadlessGodot(config, log);
  const metrics = new Metrics();
  const tools = [
    ...selectTools(catalog.tools, config).map((tool) =>
      godotTool(tool, { editor, headless }, config.requestTimeoutMs),
    ),
    ...localTools({ config, catalogSha256: catalog.sha256, editor, headless, metrics }),
  ];

  const createServer = (): McpServer => {
    const mcp = new McpServer(
      { name: "terravolt-godot-mcp", version },
      { capabilities: { tools: { listChanged: false } }, instructions: INSTRUCTIONS },
    );
    for (const tool of tools) registerTool(mcp, tool, metrics);
    return mcp;
  };

  let handle: StdioServerHandle | undefined;
  return {
    serve() {
      editor.start();
      handle = serveStdio(createServer, {
        onerror: (err) => log("warn", "mcp", "protocol_error", { message: err.message }),
      });
    },
    async shutdown() {
      editor.stop();
      await Promise.allSettled([headless.stop(), handle?.close()]);
    },
  };
}
