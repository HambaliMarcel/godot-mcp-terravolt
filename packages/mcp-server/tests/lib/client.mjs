import { fileURLToPath } from "node:url";

import { Client } from "@modelcontextprotocol/client";
import { StdioClientTransport } from "@modelcontextprotocol/client/stdio";

export const entry = fileURLToPath(new URL("../../dist/index.js", import.meta.url));

/** The environment without the TERRAVOLT settings of the computer that runs the tests. */
export const cleanEnv = Object.fromEntries(
  Object.entries(process.env).filter(([name]) => !name.startsWith("TERRAVOLT_")),
);

/** Start the server and connect to it, as an MCP client does. By default no editor can be found. */
export async function connectClient(t, args = [], env = {}) {
  const client = new Client({ name: "test", version: "0" });
  const port = args.includes("--godot-port") ? [] : ["--godot-port", "1"];
  await client.connect(
    new StdioClientTransport({
      command: process.execPath,
      args: [entry, ...port, ...args],
      env: { ...cleanEnv, ...env },
      stderr: "ignore",
    }),
  );
  t.after(() => client.close());
  return client;
}

/** Settings for tests that start Godot, which takes long on a busy computer. */
export const patience = {
  TERRAVOLT_REQUEST_TIMEOUT_MS: "180000",
  TERRAVOLT_HEADLESS_BOOT_TIMEOUT_MS: "180000",
};

/** Call a tool and get what it answered as data. */
export function caller(client) {
  return async (name, params = {}) => {
    const request = { name, arguments: params };
    const { structuredContent } = await client.callTool(request, { timeout: 200_000 });
    return structuredContent;
  };
}
