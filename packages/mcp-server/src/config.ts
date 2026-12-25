import { parseArgs, type ParseArgsConfig } from "node:util";

export type LogLevel = "debug" | "info" | "warn" | "error";

export type Config = {
  readonly projectPath: string | undefined;
  readonly godotBinary: string | undefined;
  /** The tool categories to offer. Undefined means all of them. */
  readonly categories: readonly string[] | undefined;
  readonly readOnly: boolean;
  readonly godotHost: string;
  readonly godotPort: number;
  readonly requestTimeoutMs: number;
  readonly headlessBootTimeoutMs: number;
  readonly logLevel: LogLevel;
  /** From TERRAVOLT_TOKEN. Without it, the token file that the addon writes is used. */
  readonly token: string | undefined;
};

const OPTIONS = {
  project: { type: "string" },
  "godot-binary": { type: "string" },
  categories: { type: "string" },
  "read-only": { type: "boolean" },
  "godot-host": { type: "string" },
  "godot-port": { type: "string" },
  "request-timeout-ms": { type: "string" },
  "headless-boot-timeout-ms": { type: "string" },
  "log-level": { type: "string" },
  "print-config": { type: "boolean" },
  version: { type: "boolean" },
  help: { type: "boolean", short: "h" },
} as const satisfies ParseArgsConfig["options"];

type TextOption = {
  [K in keyof typeof OPTIONS]: (typeof OPTIONS)[K]["type"] extends "string" ? K : never;
}[keyof typeof OPTIONS];

const ENV_NAMES: Partial<Record<TextOption | "read-only", string>> = {
  project: "TERRAVOLT_PROJECT_PATH",
};

const LOG_LEVELS: readonly LogLevel[] = ["debug", "info", "warn", "error"];

export const USAGE = `terravolt-godot-mcp [options]

An MCP server that works on a Godot 4 project: in the open editor when it is there, and in
headless Godot otherwise.

  --project <folder>               the project for headless Godot
  --godot-binary <file>            the Godot 4 executable for headless Godot
  --categories <a,b>               offer only these groups of tools
  --read-only                      offer only tools that change nothing
  --godot-host <host>              where the editor listens (127.0.0.1)
  --godot-port <port>              the port of the editor (6505)
  --request-timeout-ms <n>         how long a call may take (60000)
  --headless-boot-timeout-ms <n>   how long headless Godot may take to start (30000)
  --log-level <level>              debug, info, warn or error (info), written to stderr

  --print-config                   print the settings and exit
  --version                        print the version and exit
  --help                           print this text and exit

Every option can also be set in the environment: --godot-port is TERRAVOLT_GODOT_PORT, and
--project is TERRAVOLT_PROJECT_PATH. TERRAVOLT_TOKEN sets the pairing token by hand. Normally the
addon writes it to ~/.terravolt-mcp and it is read from there.
`;

/** What the user typed or set is wrong. The message says what. */
export class ConfigError extends Error {}

export type CommandLine = {
  readonly config: Config;
  /** Print something and exit, instead of serving. */
  readonly print: "help" | "version" | "config" | undefined;
};

export function readCommandLine(argv: string[], env = process.env): CommandLine {
  const values = parse(argv);
  const setting = (name: TextOption | "read-only"): string | undefined => {
    const variable = ENV_NAMES[name] ?? `TERRAVOLT_${name.toUpperCase().replaceAll("-", "_")}`;
    return env[variable]?.trim() || undefined;
  };
  const text = (name: TextOption): string | undefined => values[name] ?? setting(name);

  const wholeNumber = (name: TextOption, fallback: number, max = 86_400_000): number => {
    const raw = text(name);
    if (raw === undefined) return fallback;
    const n = /^\d+$/.test(raw) ? Number(raw) : 0;
    if (n >= 1 && n <= max) return n;
    throw new ConfigError(`--${name} must be a whole number from 1 to ${max}, got "${raw}"`);
  };

  const logLevel = text("log-level") ?? "info";
  if (!isLogLevel(logLevel)) {
    throw new ConfigError(`--log-level must be one of ${LOG_LEVELS.join(", ")}, got "${logLevel}"`);
  }
  const categories = (text("categories") ?? "")
    .split(",")
    .map((name) => name.trim())
    .filter(Boolean);

  return {
    print: values.help
      ? "help"
      : values.version
        ? "version"
        : values["print-config"]
          ? "config"
          : undefined,
    config: {
      projectPath: text("project"),
      godotBinary: text("godot-binary"),
      categories: categories.length > 0 ? categories : undefined,
      readOnly: values["read-only"] ?? /^(1|true|yes)$/i.test(setting("read-only") ?? ""),
      godotHost: text("godot-host") ?? "127.0.0.1",
      godotPort: wholeNumber("godot-port", 6505, 65_535),
      requestTimeoutMs: wholeNumber("request-timeout-ms", 60_000),
      headlessBootTimeoutMs: wholeNumber("headless-boot-timeout-ms", 30_000),
      logLevel,
      token: env["TERRAVOLT_TOKEN"]?.trim() || undefined,
    },
  };
}

function parse(argv: string[]) {
  try {
    return parseArgs({ args: argv, allowPositionals: false, options: OPTIONS }).values;
  } catch (err) {
    throw new ConfigError(err instanceof Error ? err.message : String(err));
  }
}

function isLogLevel(value: string): value is LogLevel {
  return (LOG_LEVELS as readonly string[]).includes(value);
}
