export type JsonSchema = Record<string, unknown>;

export type ObjectSchema = {
  readonly type: "object";
  readonly properties: Record<string, JsonSchema>;
  readonly required: readonly string[];
  readonly additionalProperties: false;
};

export type Tool = {
  readonly name: string;
  readonly title: string;
  readonly description: string;
  readonly category: string;
  /** The tool changes nothing. */
  readonly readOnly: boolean;
  readonly inputSchema: ObjectSchema;
};

export type ToolParams = Record<string, unknown>;

export type Answer = {
  readonly result: unknown;
  readonly ranIn: "editor" | "headless" | "router";
};

export type ToolRun = (params: ToolParams, signal: AbortSignal) => Promise<Answer>;

export type RunnableTool = { readonly tool: Tool; readonly run: ToolRun };
