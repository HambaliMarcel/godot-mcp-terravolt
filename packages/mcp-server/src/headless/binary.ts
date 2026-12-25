import { existsSync, readdirSync, statSync } from "node:fs";
import { homedir } from "node:os";
import path from "node:path";

/** Folders that hold a Godot executable, directly or one level down. */
function installFolders(): string[] {
  const home = homedir();
  const steam = path.join("steamapps", "common", "Godot Engine");
  if (process.platform === "win32") {
    const local = process.env.LOCALAPPDATA ?? path.join(home, "AppData", "Local");
    return [
      path.join(local, "Programs", "Godot"),
      path.join(home, "Tools", "Godot"),
      path.join(home, "scoop", "apps", "godot", "current"),
      path.join(process.env.ProgramFiles ?? "C:\\Program Files", "Godot"),
      "C:\\Tools\\Godot",
      path.join(process.env["ProgramFiles(x86)"] ?? "C:\\Program Files (x86)", "Steam", steam),
    ];
  }
  if (process.platform === "darwin") {
    return ["/Applications/Godot.app/Contents/MacOS", "/Applications/Godot 4.app/Contents/MacOS"];
  }
  return [
    path.join(home, ".local", "share", "godot"),
    path.join(home, ".local", "bin"),
    path.join(home, ".steam", "steam", steam),
  ];
}

function isExecutableName(name: string): boolean {
  if (process.platform === "win32") return /^godot.*\.exe$/i.test(name);
  return /^godot([\d._-].*)?$/i.test(name) && !/\.(zip|txt|md|sh|desktop|png|svg)$/i.test(name);
}

function isFile(file: string): boolean {
  try {
    return statSync(file).isFile();
  } catch {
    return false;
  }
}

function pickFrom(dir: string): string | undefined {
  let names: string[];
  try {
    names = readdirSync(dir).filter(isExecutableName);
  } catch {
    return undefined;
  }
  // The console build of Godot for Windows is the one that always writes to a pipe.
  names.sort((a, b) => Number(/console/i.test(b)) - Number(/console/i.test(a)));
  return names.map((name) => path.join(dir, name)).find(isFile);
}

function subfolders(dir: string): string[] {
  try {
    return readdirSync(dir, { withFileTypes: true })
      .filter((entry) => entry.isDirectory())
      .map((entry) => path.join(dir, entry.name));
  } catch {
    return [];
  }
}

/**
 * The Godot 4 executable to use. A path that was set by hand is used or refused, never replaced by
 * another install. Otherwise PATH is searched first and the usual install folders second.
 */
export function findGodot(explicit?: string): string | undefined {
  if (explicit !== undefined) {
    // Node cannot start .cmd and .bat wrappers directly.
    const usable = existsSync(explicit) && isFile(explicit) && !/\.(cmd|bat)$/i.test(explicit);
    return usable ? path.resolve(explicit) : undefined;
  }

  const ext = process.platform === "win32" ? ".exe" : "";
  for (const dir of (process.env.PATH ?? "").split(path.delimiter).filter(Boolean)) {
    for (const name of ["godot", "godot4"]) {
      const candidate = path.join(dir, name + ext);
      if (isFile(candidate)) return candidate;
    }
  }
  for (const folder of installFolders()) {
    for (const dir of [folder, ...subfolders(folder)]) {
      const hit = pickFrom(dir);
      if (hit !== undefined) return hit;
    }
  }
  return undefined;
}
