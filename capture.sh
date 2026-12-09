#!/usr/bin/env bash
# Snapshot this machine's agent/editor config into ./config, with secrets and
# machine paths replaced by {{PLACEHOLDERS}}. Run on the "golden" machine, review
# `git diff`, commit. Safe to re-run.
set -euo pipefail
cd "$(dirname "$0")"
C=config
CLAUDE="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
CODEX="${CODEX_HOME:-$HOME/.codex}"
T3U="${T3CODE_HOME:-$HOME/.t3}/userdata"

rm -rf "$C"; mkdir -p "$C"/{claude,agents,codex,opencode,t3,home}

cp_if() { [ -e "$1" ] && cp -R "$1" "$2" || echo "skip (missing): $1"; }

# Claude Code. The rex skill stub is installed by `rex skill setup`, so leave it out.
cp_if "$CLAUDE/CLAUDE.md"        "$C/claude/"
cp_if "$CLAUDE/settings.json"    "$C/claude/"
cp_if "$CLAUDE/keybindings.json" "$C/claude/"
cp_if "$CLAUDE/skills"           "$C/claude/"
rm -rf "$C/claude/skills/rex"
# Shared skills/commands read by Codex, OpenCode, etc.
# ~/.agents/skills is its own repo (github.com/squidllee/skills); install clones it.
cp_if "$HOME/.agents/commands" "$C/agents/"
# Codex
cp_if "$CODEX/config.toml" "$C/codex/"
cp_if "$CODEX/hooks.json"  "$C/codex/"
# OpenCode (service.json holds a generated password: not captured)
cp_if "$HOME/.config/opencode/opencode.json" "$C/opencode/"
cp_if "$HOME/.config/opencode/package.json"  "$C/opencode/"
# T3 Code
cp_if "$T3U/settings.json"        "$C/t3/"
cp_if "$T3U/client-settings.json" "$C/t3/"
cp_if "$T3U/keybindings.json"     "$C/t3/"
cp_if "$T3U/themes"               "$C/t3/"
# Misc
cp_if "$HOME/.gitignore_global" "$C/home/gitignore_global"
git config --global user.name  > "$C/home/git-user.name"  || true
git config --global user.email > "$C/home/git-user.email" || true

# Machine-specific bits stay out of the repo: model-proxy routing (point a program at
# a tailnet address instead), absolute binary paths, and masked keys.
node - "$C" <<'EOF'
const fs = require("fs"), path = require("path");
const root = process.argv[2];
const rd = p => (fs.existsSync(p) ? fs.readFileSync(p, "utf8") : null);
const editJson = (rel, fn) => { const p = path.join(root, rel), t = rd(p); if (t === null) return;
  const o = JSON.parse(t); fn(o); fs.writeFileSync(p, JSON.stringify(o, null, 2) + "\n"); };

editJson("claude/settings.json", o => {
  if (!o.env) return;
  for (const k of Object.keys(o.env)) if (/^ANTHROPIC_(BASE_URL|AUTH_TOKEN|API_KEY)$/.test(k)) delete o.env[k];
  if (!Object.keys(o.env).length) delete o.env;
});
editJson("opencode/opencode.json", o => {
  for (const [k, v] of Object.entries(o.provider ?? {})) if (v?.options?.apiKey || v?.options?.baseURL) delete o.provider[k];
  if (o.provider && !Object.keys(o.provider).length) delete o.provider;
});
// Codex: drop custom model providers and the selection of one.
const cp = path.join(root, "codex/config.toml"), ct = rd(cp);
if (ct !== null) {
  const out = []; let skip = false;
  for (const line of ct.split(/\r?\n/)) {
    const h = line.match(/^\s*\[([^\]]+)\]/);
    if (h) skip = h[1].startsWith("model_providers");
    if (skip || /^\s*model_provider\s*=/.test(line)) continue;
    out.push(line);
  }
  fs.writeFileSync(cp, out.join("\n").replace(/\n{3,}/g, "\n\n"));
}
editJson("t3/settings.json", t3 => {
  delete t3.usageLimitSources;
  const scrub = o => {
    if (!o || typeof o !== "object") return;
    for (const k of Object.keys(o)) {
      if (k === "binaryPath" && typeof o[k] === "string" && /^([A-Za-z]:)?[\\/]/.test(o[k])) delete o[k];
      else if (/^(managementKey|apiKey|serverPassword)$/.test(k)) delete o[k];
      else scrub(o[k]);
    }
  };
  scrub(t3);
});
EOF

# Fail loudly if anything secret-looking survived.
if grep -rnE 'sk-(local|ant|proj)-[A-Za-z0-9]{8,}|"password": *"[^"]+|\.ts\.net' "$C"; then
  echo "capture: secret-looking value left in $C; fix capture.sh before committing" >&2
  exit 1
fi

# Report Homebrew packages installed here but not in catalog.txt, so it can be updated by hand.
if command -v brew >/dev/null; then
  want=$(cut -d'|' -f4 catalog.txt | tr ' ' '\n' | sed 's/^cask://' | grep -v '^#' | grep . | sort -u)
  have=$( (brew leaves; brew list --cask) | sed 's#.*/##' | sort)
  extra=$(comm -13 <(echo "$want") <(echo "$have"))
  [ -n "$extra" ] && echo "Installed here but not in catalog.txt (add or ignore):" && echo "$extra"
fi
echo "capture: done. Review with: git -C $(pwd) diff --stat"
