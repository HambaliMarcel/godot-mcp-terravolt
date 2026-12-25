/** Writes docs/tools.md from the tool descriptions in the addon. With --check it only compares. */
import { readdirSync, readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

import { format, resolveConfig } from "prettier";

const catalog = new URL("../packages/godot-mcp-addon/catalog/", import.meta.url);
const target = fileURLToPath(new URL("../docs/tools.md", import.meta.url));

const cell = (text) => text.replaceAll("|", "\\|").replaceAll("\n", " ");

function row([method, tool]) {
  const required = tool.required ?? [];
  const params = Object.keys(tool.properties ?? {}).map((name) =>
    required.includes(name) ? `**${name}**` : name,
  );
  const where = tool.editorOnly ? " Only in the editor." : "";
  const name = `\`${method.replaceAll(".", "_")}\`${tool.readOnly ? "" : " *"}`;
  return `| ${name} | ${cell(tool.description)}${where} | ${params.join(", ")} |`;
}

const groups = readdirSync(catalog)
  .sort()
  .map((file) => [file.replace(".json", ""), JSON.parse(readFileSync(new URL(file, catalog)))]);
const count = groups.reduce((sum, [, tools]) => sum + Object.keys(tools).length, 0);

const text = `# Tools

${count} tools in ${groups.length} groups. This file is written by \`npm run docs:tools\` from
\`packages/godot-mcp-addon/catalog\`, where every parameter has its description too.

A star marks a tool that changes something. \`--read-only\` leaves those out. Parameters in bold are
required. Most tools that work on a scene also take \`_mode\`, see [settings](settings.md).

${groups
  .map(
    ([name, tools]) => `## ${name}

| Tool | What it does | Parameters |
| --- | --- | --- |
${Object.entries(tools).map(row).join("\n")}
`,
  )
  .join("\n")}
## router

These belong to the MCP server and work without Godot.

| Tool | What it does | Parameters |
| --- | --- | --- |
| \`router_status\` | Show whether the next call runs in the editor or in headless Godot, and what is missing when neither works. | |
| \`router_metrics\` | Show how often each tool ran and how long it took. | |
| \`headless_start\` * | Start headless Godot, also for another project than the one in the settings. | project_path |
| \`headless_stop\` * | Stop headless Godot. The next call that needs it starts it again. | |
`;

const wanted = await format(text, { ...(await resolveConfig(target)), parser: "markdown" });
if (process.argv.includes("--check")) {
  if (readFileSync(target, "utf8") !== wanted) {
    console.error("docs/tools.md is out of date. Run: npm run docs:tools");
    process.exit(1);
  }
} else {
  writeFileSync(target, wanted);
  console.log(`${count} tools written to docs/tools.md`);
}
