import { fromJsonSchema, type McpServer } from "@modelcontextprotocol/server";
import { AjvJsonSchemaValidator } from "@modelcontextprotocol/server/validators/ajv";

import type { Metrics } from "./metrics.js";
import { errorResult, successResult } from "./results.js";
import type { RunnableTool, ToolParams } from "./tool.js";

type Validator = NonNullable<Parameters<typeof fromJsonSchema>[1]>;

const ajv = new AjvJsonSchemaValidator();

/** Compiles a schema when its tool is called for the first time. All of them at once would be slow. */
const validator: Validator = {
  getValidator<T>(schema: Parameters<Validator["getValidator"]>[0]) {
    let check: ReturnType<typeof ajv.getValidator<T>> | undefined;
    return (input: unknown) => (check ??= ajv.getValidator<T>(schema))(input);
  },
};

/** Offer a tool to the MCP client. The time and the outcome of every call are recorded. */
export function registerTool(mcp: McpServer, { tool, run }: RunnableTool, metrics: Metrics): void {
  mcp.registerTool(
    tool.name,
    {
      title: tool.title,
      description: tool.description,
      inputSchema: fromJsonSchema<ToolParams>(tool.inputSchema, validator),
      annotations: { readOnlyHint: tool.readOnly, openWorldHint: false },
    },
    async (params, ctx) => {
      const startedAt = performance.now();
      const done = (ok: boolean): void =>
        metrics.record(tool.name, ok, performance.now() - startedAt);
      try {
        const answer = await run({ ...params }, ctx.mcpReq.signal);
        done(true);
        return successResult(answer);
      } catch (err) {
        done(false);
        return errorResult(err);
      }
    },
  );
}
