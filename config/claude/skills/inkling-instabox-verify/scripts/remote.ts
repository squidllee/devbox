// Runs instance.ts on an instabox Linux box instead of this machine: syncs the worktree's
// files there, runs the command against the box's desktop, and copies evidence back into
// this worktree's `.artifacts/`. Run from inside an inkling worktree:
// `bun ~/.claude/skills/inkling-instabox-verify/scripts/remote.ts <command>`.

import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdirSync, readFileSync } from "node:fs";
import { basename, join } from "node:path";

const toplevel = spawnSync("git", ["rev-parse", "--show-toplevel"], { encoding: "utf8" });
const root = toplevel.stdout.trim();
if (toplevel.status !== 0 || !root) fail("run this from inside an inkling worktree");
const instance = ".claude/skills/verify-inkling/scripts/instance.ts";
// The repo's launcher is Windows-proven; this patch adds what Linux needs (see SKILL.md).
const linuxPatch = readFileSync(join(import.meta.dir, "instance.linux.patch"), "utf8");

const box = process.env.INKLING_VERIFY_BOX ?? "inkling-verify";
const boxRoot = `/data/workspace/${basename(root)}`;
const bunVersion = readFileSync(join(root, ".bun-version"), "utf8").trim();
const AGENT_DESKTOP = "1.1.0";

function fail(message: string): never {
  console.error(`verify-inkling remote: ${message}`);
  process.exit(1);
}

const quote = (value: string) => `'${value.replaceAll("'", `'\\''`)}'`;

// On Windows `instabox` is a .cmd shim, which refuses arguments holding cmd.exe metacharacters,
// so every box-side command travels on stdin and the argv stays plain words.
const instabox = (args: string[], input?: string | Uint8Array, inherit = false) => {
  const result = spawnSync("instabox", args, {
    input,
    stdio: [input === undefined ? "ignore" : "pipe", inherit ? "inherit" : "pipe", "inherit"],
    maxBuffer: 1024 * 1024 * 1024,
    shell: false,
  });
  if (result.error) fail(`instabox ${args[0]}: ${result.error.message}`);
  return result;
};

// The desktop's session variables: agent-desktop and Electron reach AT-SPI and display :1 through them.
const prelude = `set -e
export PATH="$HOME/.bun/bin:$PATH" DISPLAY=:1 XDG_RUNTIME_DIR=/run/user/$(id -u)
export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus" GDK_BACKEND=x11 NO_AT_BRIDGE=0 ATSPI_DISABLE_P2P=1
mkdir -p ${quote(boxRoot)} && cd ${quote(boxRoot)}
`;

const onBox = (script: string, inherit = true) =>
  instabox(["ssh", box, "--", "bash", "-l", "-s"], prelude + script, inherit);

const ensureBox = () => {
  if (instabox(["get", box, "--json"]).status === 0) return;
  console.log(`remote: creating instabox ${box}`);
  if (instabox(["create", "--name", box], undefined, true).status !== 0)
    fail(`could not create ${box}`);
};

// Idempotent: pins agent-desktop and Bun, and starts the box's X11 desktop if it is not up.
// instabox-desktop reads its action, geometry and caller from stdin, one per line.
const provision = () => {
  const done = onBox(`
if [ "$(agent-desktop --version 2>/dev/null)" != "agent-desktop ${AGENT_DESKTOP}" ]; then
  sudo -n npm i -g agent-desktop@${AGENT_DESKTOP} >/dev/null
fi
if [ "$(bun --version)" != ${quote(bunVersion)} ]; then
  curl -fsSL https://bun.sh/install | bash -s bun-v${bunVersion} >/dev/null
fi
printf 'start\\n1600x1000\\n\\n' | instabox-desktop | grep -qx running || { echo "desktop did not start" >&2; exit 1; }
[ -d .git ] || git init -q
echo "remote: ${box} ready (bun $(bun --version), $(agent-desktop --version))"
`);
  if (done.status !== 0) fail("provisioning failed");
};

// Tracked and untracked-but-not-ignored files, as the worktree has them now (uncommitted edits included).
const sync = () => {
  const listed = spawnSync("git", ["ls-files", "-co", "--exclude-standard", "-z"], {
    cwd: root,
    encoding: "utf8",
  });
  if (listed.status !== 0) fail(`git ls-files: ${listed.stderr}`);
  const files = listed.stdout.split("\0").filter(Boolean);
  const tar = spawnSync("tar", ["--null", "-T", "-", "-czf", "-"], {
    cwd: root,
    input: listed.stdout,
    maxBuffer: 1024 * 1024 * 1024,
  });
  if (tar.status !== 0) fail(`tar: ${tar.stderr}`);
  const upload = instabox(
    ["ssh", box, "--", "dd", `of=${boxRoot}.sync.tgz`, "bs=1M", "status=none"],
    tar.stdout,
  );
  if (upload.status !== 0) fail("upload failed");
  const lockHash = createHash("sha256")
    .update(readFileSync(join(root, "bun.lock")))
    .digest("hex");
  // Files the last sync wrote but this one does not carry are deleted, so a removed file is gone on the box too.
  const done = onBox(`
tar -xzf ${quote(`${boxRoot}.sync.tgz`)} && rm -f ${quote(`${boxRoot}.sync.tgz`)}
printf '%s\\0' ${files.map(quote).join(" ")} | sort -z > .sync-manifest.new
if [ -f .sync-manifest ]; then comm -z -23 .sync-manifest .sync-manifest.new | xargs -0 -r rm -f --; fi
mv .sync-manifest.new .sync-manifest
if [ "$(cat .sync-lock 2>/dev/null)" != ${quote(lockHash)} ] || [ ! -d node_modules/electron/dist ]; then
  bun install --frozen-lockfile --ignore-scripts >/dev/null && bun node_modules/electron/install.js >/dev/null
  echo ${quote(lockHash)} > .sync-lock
fi
if grep -q force-renderer-accessibility ${instance}; then :
elif ! git apply --whitespace=nowarn - <<'INKLING_LINUX_PATCH'
${linuxPatch}INKLING_LINUX_PATCH
then echo "remote: the Linux patch no longer applies to ${instance}; refresh instance.linux.patch" >&2; exit 1
fi
echo "remote: synced ${files.length} files to ${box}:${boxRoot}"
`);
  if (done.status !== 0) fail("sync failed");
};

// Evidence comes back to the same relative path, so `.artifacts/verify-inkling/<run>/` means the same thing on both machines.
const pull = () => {
  const packed = instabox([
    "ssh",
    box,
    "--",
    "tar",
    "-C",
    boxRoot,
    "--ignore-failed-read",
    "-czf",
    "-",
    ".artifacts/verify-inkling",
  ]);
  if (packed.status !== 0 || packed.stdout.length === 0) return;
  mkdirSync(join(root, ".artifacts"), { recursive: true });
  const unpacked = spawnSync("tar", ["-xzf", "-"], { cwd: root, input: packed.stdout });
  if (unpacked.status !== 0) fail(`could not unpack evidence: ${unpacked.stderr}`);
};

const run = (args: string[]) => {
  // A launch always runs the worktree as it is now, never a stale copy on the box.
  if (args[0] === "launch") sync();
  const result = onBox(`bun ${instance} ${args.map(quote).join(" ")}`, false);
  // Evidence paths are rewritten to where pull() puts them; `.dev` paths stay box paths.
  const local = join(root, ".artifacts").replaceAll("\\", "/");
  process.stdout.write(String(result.stdout).replaceAll(`${boxRoot}/.artifacts`, local));
  if (["shot", "dialog", "cleanup", "launch"].includes(args[0])) pull();
  return result.status ?? 1;
};

const [command, ...rest] = process.argv.slice(2);
switch (command) {
  case "up":
    ensureBox();
    provision();
    sync();
    break;
  case "sync":
    sync();
    break;
  case "pull":
    pull();
    console.log(`remote: evidence in ${join(root, ".artifacts", "verify-inkling")}`);
    break;
  case "run":
    if (rest.length === 0) fail("usage: run <instance.ts command> [args]");
    process.exit(run(rest));
    break;
  case "down": {
    const status = run(["cleanup"]);
    if (rest.includes("--rm")) onBox(`cd / && rm -rf ${quote(boxRoot)}`);
    process.exit(status);
    break;
  }
  default:
    console.error(
      "usage: remote.ts up | sync | run <instance.ts command> [args] | pull | down [--rm]\n" +
        `box: ${box} (set INKLING_VERIFY_BOX to use another), dir: ${boxRoot}`,
    );
    process.exit(64);
}
