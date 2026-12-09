#!/usr/bin/env node
// Copies ./config onto this machine (macOS, Linux, Windows). Idempotent.
// Merges into existing config instead of replacing it: synced values win, but
// anything only this machine has (extra providers, MCP servers, env) is kept.
// --reset replaces the settings files with the synced ones exactly (old file kept as .bak-devbox).
// Usage: node scripts/apply-config.mjs [--dry-run] [--reset] [--only=t3,git,claude,skills,codex,opencode]
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const cfg = path.join(repo, "config");
const dry = process.argv.includes("--dry-run");
const reset = process.argv.includes("--reset");
const home = os.homedir();
const isWin = process.platform === "win32";
const sections = {};

// ---- helpers ---------------------------------------------------------------
const log = (...a) => console.log(dry ? "[dry-run]" : "  ", ...a);
const src = (...p) => path.join(cfg, ...p);
const readJson = p => { try { return JSON.parse(fs.readFileSync(p, "utf8")); } catch { return {}; } };
const readText = p => (fs.existsSync(p) ? fs.readFileSync(p, "utf8") : null);

function write(dest, text) {
  if (readText(dest) === text) return;
  log("write", dest);
  if (dry) return;
  fs.mkdirSync(path.dirname(dest), { recursive: true });
  if (fs.existsSync(dest)) fs.copyFileSync(dest, dest + ".bak-devbox");
  fs.writeFileSync(dest, text);
}
const writeJson = (dest, obj) => write(dest, JSON.stringify(obj, null, 2) + "\n");
function copyFile(from, dest) {
  const t = readText(from);
  if (t !== null) write(dest, t);
}
function copyBinary(from, dest) {
  if (fs.existsSync(dest) && fs.statSync(dest).size === fs.statSync(from).size) return;
  log("copy", dest);
  if (!dry) { fs.mkdirSync(path.dirname(dest), { recursive: true }); fs.copyFileSync(from, dest); }
}
// Adds/updates entries; never deletes local-only files.
function copyTree(from, dest) {
  if (!fs.existsSync(from)) return;
  for (const e of fs.readdirSync(from, { withFileTypes: true })) {
    const a = path.join(from, e.name), b = path.join(dest, e.name);
    if (e.isDirectory()) copyTree(a, b);
    else if (/\.(md|json|toml|txt|ya?ml|sh|js|mjs|ts|py|patch)$/i.test(e.name)) copyFile(a, b);
    else copyBinary(a, b);
  }
}
const sh = (cmd, args) => {
  log("$", cmd, ...args);
  if (!dry) try { execFileSync(cmd, args, { stdio: "inherit" }); } catch (e) { console.warn("   warn:", e.message); }
};
function processRunning(pattern) {
  try {
    const out = isWin
      ? execFileSync("tasklist", { encoding: "utf8" })
      : execFileSync("ps", ["-axo", "command"], { encoding: "utf8" });
    return out.split("\n").some(l => pattern.test(l));
  } catch { return false; }
}
// Minimal TOML merge: keep the local file, add top-level keys and [sections] it lacks.
function mergeToml(local, tpl) {
  const split = t => {
    const out = { top: [], sections: new Map() };
    let cur = null;
    for (const line of t.split(/\r?\n/)) {
      const h = line.match(/^\s*\[([^\]]+)\]\s*$/);
      if (h) { cur = h[1]; out.sections.set(cur, [line]); }
      else if (cur) out.sections.get(cur).push(line);
      else out.top.push(line);
    }
    return out;
  };
  const L = split(local), T = split(tpl);
  const key = l => l.match(/^\s*([A-Za-z0-9_.-]+)\s*=/)?.[1];
  const localKeys = new Set(L.top.map(key).filter(Boolean));
  const block = lines => lines.join("\n").replace(/\n+$/, "");
  const parts = [block([...L.top, ...T.top.filter(l => key(l) && !localKeys.has(key(l)))])];
  for (const [, lines] of L.sections) parts.push(block(lines));
  for (const [name, lines] of T.sections) if (!L.sections.has(name)) parts.push(block(lines));
  return parts.filter(Boolean).join("\n\n") + "\n";
}

// ---- Claude Code -----------------------------------------------------------
sections.claude = () => {
  const dir = process.env.CLAUDE_CONFIG_DIR || path.join(home, ".claude");
  console.log("Claude Code ->", dir);
  const tpl = readJson(src("claude/settings.json"));
  const local = reset ? {} : readJson(path.join(dir, "settings.json"));
  const out = { ...local, ...tpl };
  if (local.env || tpl.env) out.env = { ...local.env, ...tpl.env };
  writeJson(path.join(dir, "settings.json"), out);
  copyFile(src("claude/CLAUDE.md"), path.join(dir, "CLAUDE.md"));
  copyFile(src("claude/keybindings.json"), path.join(dir, "keybindings.json"));
  copyTree(src("claude/skills"), path.join(dir, "skills"));
};

// ---- Shared agent skills (~/.agents) -----------------------------------------
sections.skills = () => {
  console.log("Agent skills -> ~/.agents");
  copyTree(src("agents"), path.join(home, ".agents"));
  const dir = path.join(home, ".agents", "skills"), url = "https://github.com/squidllee/skills.git";
  if (fs.existsSync(path.join(dir, ".git"))) sh("git", ["-C", dir, "pull", "--ff-only", "--quiet"]);
  else if (fs.existsSync(dir) && fs.readdirSync(dir).length) console.warn("   ~/.agents/skills exists and is not a git repo; left alone.");
  else sh("git", ["clone", "--quiet", url, dir]);
};

// ---- Codex -----------------------------------------------------------------
sections.codex = () => {
  const dir = process.env.CODEX_HOME || path.join(home, ".codex");
  console.log("Codex ->", dir);
  const tpl = readText(src("codex/config.toml"));
  if (tpl !== null) {
    const local = reset ? null : readText(path.join(dir, "config.toml"));
    write(path.join(dir, "config.toml"), local === null ? tpl : mergeToml(local, tpl));
  }
  copyFile(src("codex/hooks.json"), path.join(dir, "hooks.json"));
};

// ---- OpenCode --------------------------------------------------------------
sections.opencode = () => {
  const dir = path.join(home, ".config", "opencode");
  console.log("OpenCode ->", dir);
  const tpl = readJson(src("opencode/opencode.json"));
  const local = reset ? {} : readJson(path.join(dir, "opencode.json"));
  const out = { ...local, ...tpl };
  for (const k of ["mcp", "provider"]) if (local[k] || tpl[k]) out[k] = { ...local[k], ...tpl[k] };
  writeJson(path.join(dir, "opencode.json"), out);
  copyFile(src("opencode/package.json"), path.join(dir, "package.json"));
};

// ---- T3 Code ---------------------------------------------------------------
sections.t3 = () => {
  const t3u = path.join(process.env.T3CODE_HOME || path.join(home, ".t3"), "userdata");
  console.log("T3 Code ->", t3u);
  copyTree(src("t3/themes"), path.join(t3u, "themes"));
  copyFile(src("t3/keybindings.json"), path.join(t3u, "keybindings.json"));
  if (!process.env.DEVBOX_IGNORE_T3_RUNNING && processRunning(/T3 Code|[\\/]t3(\.exe)?\s|t3code/i)) {
    console.warn("   T3 Code is running, so settings.json was not touched (it would be overwritten).");
    console.warn("   Quit T3 Code and run: node scripts/apply-config.mjs --only=t3");
    return;
  }
  // Synced settings win, except values that belong to this machine.
  const keepLocal = ["usageLimitSources", "addProjectBaseDirectory", "branchNamingMode"];
  for (const name of ["settings.json", "client-settings.json"]) {
    if (!fs.existsSync(src("t3", name))) continue;
    const local = reset ? {} : readJson(path.join(t3u, name));
    const out = { ...local, ...readJson(src("t3", name)) };
    for (const k of keepLocal) if (k in local) out[k] = local[k];
    writeJson(path.join(t3u, name), out);
  }
};

// ---- git -------------------------------------------------------------------
sections.git = () => {
  console.log("git");
  copyFile(src("home/gitignore_global"), path.join(home, ".gitignore_global"));
  const readTxt = f => (readText(src("home", f)) ?? "").trim();
  const gitSet = (k, v) => v && sh("git", ["config", "--global", k, v]);
  gitSet("user.name", process.env.GIT_NAME || readTxt("git-user.name"));
  gitSet("user.email", process.env.GIT_EMAIL || readTxt("git-user.email"));
  gitSet("core.excludesfile", path.join(home, ".gitignore_global").replaceAll("\\", "/"));
  gitSet("merge.conflictstyle", "diff3");
  sh("git", ["lfs", "install", "--skip-repo"]);
};

const only = process.argv.find(a => a.startsWith("--only="))?.slice(7).split(",");
for (const [name, fn] of Object.entries(sections)) if (!only || only.includes(name)) fn();

console.log(dry ? "apply-config: dry run complete" : "apply-config: done");
