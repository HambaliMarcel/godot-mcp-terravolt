import path from "node:path";

import type { Config } from "../config.js";
import type { EditorInfo, EditorLink } from "../editor/link.js";
import type { HeadlessGodot } from "../headless/session.js";
import type { Metrics } from "./metrics.js";
import type { JsonSchema, RunnableTool, ToolParams } from "./tool.js";

type Parts = {
  readonly config: Pick<Config, "projectPath" | "godotBinary">;
  readonly catalogSha256: string;
  readonly editor: Pick<EditorLink, "status" | "url">;
  readonly headless: Pick<HeadlessGodot, "binary" | "running" | "start" | "stop">;
  readonly metrics: Metrics;
};

/** The tools about the server itself. They work without Godot. */
export function localTools(parts: Parts): RunnableTool[] {
  const { headless, metrics } = parts;
  return [
    local({
      name: "router_status",
      title: "Is Godot reachable",
      description:
        "Show whether the next call runs in the editor or in headless Godot, and what is missing when neither works.",
      readOnly: true,
      run: () => status(parts),
    }),
    local({
      name: "router_metrics",
      title: "Tool times",
      description: "Show how often each tool ran since the server started and how long it took.",
      readOnly: true,
      run: () => metrics.list(),
    }),
    local({
      name: "headless_start",
      title: "Start headless Godot",
      description:
        "Start Godot without a window for a project. Calls do this by themselves for the project from the settings, so this is for working on another one.",
      properties: {
        project_path: {
          type: "string",
          minLength: 1,
          description:
            "The folder with project.godot. The default is the project from the settings.",
        },
      },
      run: async ({ project_path }) => {
        await headless.start(project_path as string | undefined);
        return headless.running();
      },
    }),
    local({
      name: "headless_stop",
      title: "Stop headless Godot",
      description: "Stop headless Godot. The next call that needs it starts it again.",
      run: async () => {
        await headless.stop();
        return { running: false };
      },
    }),
  ];
}

function local(spec: {
  name: string;
  title: string;
  description: string;
  properties?: Record<string, JsonSchema>;
  readOnly?: boolean;
  run: (params: ToolParams) => unknown;
}): RunnableTool {
  const { run, properties = {}, readOnly = false, ...names } = spec;
  return {
    tool: {
      ...names,
      category: "router",
      readOnly,
      inputSchema: { type: "object", properties, required: [], additionalProperties: false },
    },
    run: async (params) => ({ result: await run(params), ranIn: "router" }),
  };
}

async function status({ config, catalogSha256, editor, headless }: Parts): Promise<unknown> {
  const answer = await editor.status();
  const running = headless.running();
  const godotBinary = headless.binary();
  const project = running?.project_path ?? config.projectPath;
  const available = godotBinary !== undefined && project !== undefined;
  const advice: string[] = [];

  if ("info" in answer) {
    advice.push(...editorAdvice(answer.info, config.projectPath, catalogSha256));
  } else {
    advice.push(answer.problem.hint);
    if (answer.problem.symbol === "transport.not_connected") {
      if (project === undefined) advice.push("Set TERRAVOLT_PROJECT_PATH to use headless Godot.");
      if (godotBinary === undefined) {
        advice.push(
          config.godotBinary === undefined
            ? "Set TERRAVOLT_GODOT_BINARY to use headless Godot."
            : `TERRAVOLT_GODOT_BINARY is not a Godot executable: ${config.godotBinary}`,
        );
      }
    }
  }

  const headlessTakesOver =
    "problem" in answer && answer.problem.symbol === "transport.not_connected" && available;
  return {
    next_call: "info" in answer ? "editor" : headlessTakesOver ? "headless" : "nowhere",
    editor: {
      url: editor.url,
      connected: "info" in answer,
      ...("info" in answer
        ? {
            project_path: answer.info.project_path,
            godot_version: answer.info.godot_version,
            addon_version: answer.info.addon_version,
          }
        : { problem: answer.problem.symbol }),
    },
    headless: {
      available,
      running: running !== undefined,
      project_path: project,
      godot_binary: godotBinary,
    },
    advice,
  };
}

function editorAdvice(info: EditorInfo, wanted: string | undefined, sha256: string): string[] {
  const advice: string[] = [];
  if (info.catalog_sha256 !== sha256) {
    advice.push(
      "The addon in the project and this server are from different versions, so some tools can fail. Copy the addon of this version into the project and restart the editor.",
    );
  }
  if (wanted && info.project_path && !samePath(wanted, info.project_path)) {
    advice.push(
      `The editor has ${info.project_path} open, but the settings name ${path.resolve(wanted)}. Calls go to the editor.`,
    );
  }
  return advice;
}

function samePath(a: string, b: string): boolean {
  const [left, right] = [path.resolve(a), path.resolve(b)];
  return process.platform === "linux" ? left === right : left.toLowerCase() === right.toLowerCase();
}
