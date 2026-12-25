import type { GodotTool } from "../catalog.js";
import type { Config } from "../config.js";
import { ConfigError } from "../config.js";
import type { EditorLink } from "../editor/link.js";
import { LinkError, ToolError } from "../errors.js";
import type { HeadlessGodot } from "../headless/session.js";
import type { CallOptions } from "../rpc_channel.js";
import type { Answer, RunnableTool, ToolParams } from "./tool.js";

/** Godot gets this much longer than the limit of the tool, so that it can say itself what took long. */
const EXTRA_MS = 5_000;

const MODE = { type: "string", enum: ["auto", "editor", "headless"] };

type Sides = {
  readonly editor: Pick<EditorLink, "request">;
  readonly headless: Pick<HeadlessGodot, "request">;
};

/** The tools of the addon that the settings allow. */
export function selectTools(
  tools: readonly GodotTool[],
  { categories, readOnly }: Pick<Config, "categories" | "readOnly">,
): GodotTool[] {
  const known = [...new Set(tools.map((tool) => tool.category))];
  const unknown = categories?.filter((name) => !known.includes(name)) ?? [];
  if (unknown.length > 0) {
    throw new ConfigError(
      `there is no tool category ${unknown.join(", ")}. The categories are ${known.join(", ")}.`,
    );
  }
  return tools.filter(
    (tool) => (categories?.includes(tool.category) ?? true) && (tool.readOnly || !readOnly),
  );
}

/** Make a tool of the addon callable, in the editor or in headless Godot. */
export function godotTool(tool: GodotTool, sides: Sides, requestTimeoutMs: number): RunnableTool {
  const { inputSchema } = tool;
  const properties = tool.editorOnly
    ? inputSchema.properties
    : { ...inputSchema.properties, _mode: MODE };
  return {
    tool: { ...tool, inputSchema: { ...inputSchema, properties } },
    run: async ({ _mode, ...params }, signal) => {
      const timeoutMs = Math.max(requestTimeoutMs, ownLimit(tool, params) + EXTRA_MS);
      const call = new Call(tool, params, { timeoutMs, signal }, sides);
      if (_mode === "headless") return await call.inHeadless();
      if (_mode === "editor" || tool.editorOnly) return await call.inEditor();
      return await call.whereItWorks();
    },
  };
}

function ownLimit(tool: GodotTool, params: ToolParams): number {
  const limit = params["timeout_ms"] ?? tool.inputSchema.properties["timeout_ms"]?.["default"];
  return typeof limit === "number" ? limit : 0;
}

class Call {
  constructor(
    private readonly tool: GodotTool,
    private readonly params: ToolParams,
    private readonly options: CallOptions,
    private readonly sides: Sides,
  ) {}

  async inHeadless(): Promise<Answer> {
    const { method } = this.tool;
    const result = await this.sides.headless.request(method, this.params, this.options);
    return { result, ranIn: "headless" };
  }

  async inEditor(): Promise<Answer> {
    try {
      return await this.askEditor();
    } catch (err) {
      // The editor may only have reloaded the addon. Only a tool that changes nothing may run twice.
      if (!this.tool.readOnly || !hasSymbol(err, "transport.connection_lost")) throw err;
      return await this.askEditor();
    }
  }

  /**
   * Headless Godot takes over only when no editor is there. An editor that refuses or does not answer may
   * have the same project open, and two processes must not write to it.
   */
  async whereItWorks(): Promise<Answer> {
    try {
      return await this.inEditor();
    } catch (err) {
      if (!hasSymbol(err, "transport.not_connected")) throw err;
      try {
        return await this.inHeadless();
      } catch (other) {
        if (!hasSymbol(other, "headless.no_project", "headless.no_godot")) throw other;
        throw new LinkError("transport.not_connected", false, `${err.hint} ${other.hint}`);
      }
    }
  }

  private async askEditor(): Promise<Answer> {
    const { method } = this.tool;
    const result = await this.sides.editor.request(method, this.params, this.options);
    return { result, ranIn: "editor" };
  }
}

function hasSymbol(err: unknown, ...symbols: string[]): err is ToolError {
  return err instanceof ToolError && symbols.includes(err.symbol);
}
