import type { LogLevel } from "./config.js";

const ORDER: Record<LogLevel, number> = { debug: 0, info: 1, warn: 2, error: 3 };

export type Logger = (
  level: LogLevel,
  area: string,
  event: string,
  fields?: Record<string, unknown>,
) => void;

/** One JSON object per line on stderr. stdout belongs to MCP. */
export function createLogger(lowest: LogLevel): Logger {
  return (level, area, event, fields) => {
    if (ORDER[level] < ORDER[lowest]) return;
    const entry = { time: new Date().toISOString(), level, area, event, ...fields };
    process.stderr.write(`${JSON.stringify(entry)}\n`);
  };
}
