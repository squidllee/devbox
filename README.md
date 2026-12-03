# devbox

Turns a fresh macOS, Linux (Debian/Ubuntu) or Windows cloud VM into my dev machine, in one
command, with profiles. Built to be run by an agent: see [AGENT_SETUP.md](AGENT_SETUP.md).

| Profile | What you get |
|---|---|
| `base` | T3 Code Nightly, Rex, Tailscale, T3 + git config, and **agent access** (passwordless sudo / silent UAC, no sleep, SSH on, dev mode, macOS privacy checklist) |
| `full` (default) | every item in [catalog.txt](catalog.txt): `base` + everything my active projects need + agent CLIs + Helium |
| `custom` | exactly the items you pick. Pick from a checklist, or pass `--items codex,bun,helium`. Whatever an item needs (e.g. codex → node) is added for you, and your selection is remembered for next time |

```text
$ ./install.sh --profile custom
base
   1 [x] agent-access   Agent access: passwordless sudo/UAC, no sleep, SSH, dev mode
   2 [x] git            git + git-lfs, identity and global ignore
   ...
Toggle numbers/ranges (e.g. 3 7-9), a=all, n=none, b=base, Enter=done:
```

`full` was derived from my main machine (projects + thread activity + installed tools):

| Area | Tools | For |
|---|---|---|
| JS | Node 24, Bun, pnpm | inkling, cliproxy panel, punch-in, Col (Node 24 exactly) |
| Rust | rustup (stable; repos pin their own toolchains) | topsy, fframes |
| Windows native | VS Build Tools (MSVC), MinGW gcc, Windows SDK `fxc`, LLVM | topsy (GPUI), inkling native modules |
| Go | Go | cliproxy |
| Media | ffmpeg (shared + dev libs), ImageMagick, libclang | fframes, inkling |
| CLIs | gh, ripgrep, fzf, jq, zoxide, neovim, uv, sccache, actionlint | everyday |
| Agents | Claude Code, Codex, Devin, OpenCode, cafe | |
| Apps | Helium | browser (Chromium-based, lighter than Chrome) |

## New machine

```sh
git clone https://github.com/squidllee/devbox ~/devbox && cd ~/devbox
cp secrets.env.example secrets.env     # fill what you have
./install.sh                           # or: --profile base | --profile custom | --items a,b,c
```
```powershell
git clone https://github.com/squidllee/devbox $HOME\devbox; cd $HOME\devbox
copy secrets.env.example secrets.env
powershell -ExecutionPolicy Bypass -File install.ps1           # or: -Profile base|custom, -Items a,b,c
```

Or tell an agent on the VM: *"Set this machine up with ~/devbox, profile full, following AGENT_SETUP.md."*
It collects secrets through private prompts, runs the installer, and clicks through what
can't be scripted (macOS privacy permissions, Tailscale VPN approval, T3 sign-in).

Flags: `--list` (all items), `--profile`, `--items`, `--dry-run`, `--config-only`, `--reset`,
`--desktop` (Linux GUI apps without `$DISPLAY`). PowerShell: `-List -Profile -Items -DryRun
-ConfigOnly -Reset`. Everything is idempotent.

Config is merged by default: synced settings win, but anything a machine added itself (extra
MCP servers, a model proxy) stays. `--reset` replaces the Claude, Codex, OpenCode and T3
settings files with the synced ones exactly, keeping each old file as `*.bak-devbox`.
On a new machine both give the same result.

## Model proxy

No model proxy is configured by devbox. Once a machine is on the tailnet, point any program
at the proxy's tailnet address yourself. Machines that already route through a proxy keep it,
because config is merged, never replaced.

## Adding a tool

Add a line to [catalog.txt](catalog.txt):
`id | group | description | brew | apt | winget | steps | needs`. Plain packages only need
the package columns. Global npm/bun packages use the steps `npm:<pkg>` / `bun:<pkg>`. Anything
with a custom installer is a step, written as `step_<name>` in `install.sh` and `'<name>'` in
`install.ps1`. Group `base` puts the item in the base profile.

## Updating the config snapshot

```sh
./capture.sh && git diff --stat && git commit -am "capture" && git push
```

`capture.sh` copies agent/T3 config into `config/`, strips model-proxy routing, keys and
machine paths, and refuses to finish if anything secret-looking is left. It also lists
Homebrew packages installed here that aren't in `catalog.txt`.
`scripts/apply-config.mjs` applies it (merging, never clobbering; backups as `*.bak-devbox`).

Not captured: logins/tokens, agent history, OpenCode `service.json`, Devin-image git proxy settings.

## Known gaps

- Rex on Linux/Windows needs the beta download URLs in `secrets.env` (see AGENT_SETUP.md).
- T3 Code `settings.json` is only merged while T3 Code isn't running.
- macOS privacy permissions can only be granted by clicking (or MDM); `scripts/agent-access.sh --check` lists them.
- topsy (GPUI) only builds on Windows.
