import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

/** The addon writes the pairing token of the editor that listens on `port` to this file. */
export function tokenPath(port: number): string {
  return join(homedir(), ".terravolt-mcp", `editor-${port}.token`);
}

export function readToken(port: number): string | undefined {
  try {
    return readFileSync(tokenPath(port), "utf8").trim() || undefined;
  } catch {
    return undefined;
  }
}
