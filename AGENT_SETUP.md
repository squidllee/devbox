# Devbox setup runbook (for agents)

You are setting up a fresh cloud VM as the user's devbox. Work through this top to
bottom. Every script is idempotent: re-run it after fixing anything. Don't ask the user
for things you can do yourself; ask only for secrets and approvals that are genuinely theirs.

## 0. Get the repo

```sh
git clone https://github.com/squidllee/devbox ~/devbox && cd ~/devbox      # macOS/Linux
git clone https://github.com/squidllee/devbox $HOME\devbox; cd $HOME\devbox # Windows
```

## 1. Secrets → `secrets.env`

Copy `secrets.env.example` to `secrets.env` (gitignored). Get each value from the user
through a private secret prompt (in T3 Code: `request_secret`), never in chat, and never
echo them. All are optional; skip what the user doesn't have.

| Name | Used for |
|---|---|
| `TS_AUTHKEY` | joining the tailnet unattended (tailscale.com → Settings → Keys) |
| `GH_TOKEN` | `gh` + git over HTTPS without a browser login |
| `REX_LINUX_INSTALL_URL`, `REX_WINDOWS_INSTALLER_URL` | Rex on Linux / Windows (see step 4) |
| `GIT_NAME`, `GIT_EMAIL` | only to override the default git identity |

## 2. Run the installer

Use the profile the user asked for: `base`, `full` (default) or `custom`. For `custom`, take
the items from the user's words; `--list` shows the item ids. Pass them with `--items`,
because the interactive picker needs a person at the terminal. Needed items are added for you.

```sh
./install.sh --profile full          # or: --profile base | --items t3,rex,tailscale,codex
```
```powershell
powershell -ExecutionPolicy Bypass -File install.ps1 -Profile full   # or: -Items t3,rex,codex
```

The first step (`agent-access`) asks for the sudo password once (macOS/Linux) or a UAC
prompt (Windows). If you don't have it, ask the user with a secret prompt and feed it via
`sudo -S`. After that, sudo is passwordless.

Read the `!` warnings at the end and resolve each with the sections below. Then re-run.

## 3. Things that need clicks (use computer use / screenshots)

**macOS privacy permissions.** Run `bash scripts/agent-access.sh --check`. For each `•`
line, open the printed `x-apple.systempreferences:` URL, click **+** or flip the toggle, and
grant it to **T3 Code**, **Rex** and **Terminal** (Screen Recording: also **Helium**).
macOS asks for the user's password on each toggle; on this VM sudo password = login password.
Some permissions only take effect after the app restarts. Quit and reopen T3 Code last,
because quitting it may end your own session.

**Tailscale (macOS).** Open Tailscale.app, click *Allow* on the VPN configuration prompt
(System Settings → General → Login Items & Extensions → Network Extensions if it doesn't
appear), then `"/Applications/Tailscale.app/Contents/MacOS/Tailscale" up --authkey "$TS_AUTHKEY"`.
Without an auth key, click *Log in* and send the user the login URL.

**T3 Code sign-in.** Open T3 Code and sign in; if it shows a device-approval code, send
the code to the user and wait for them to approve on another device.

## 4. Rex on Linux / Windows

Rex for Mac installs automatically. On Linux (server) and Windows (app + server) Rex is in
beta and the download links are only shown to logged-in testers at
https://www.superlogical.com/rex/docs/linux/installation and `/windows/installation`.
Ask the user for the Linux install-script URL / Windows installer URL, put them in
`secrets.env` (`REX_LINUX_INSTALL_URL`, `REX_WINDOWS_INSTALLER_URL`), and re-run.

- Linux: installs with `--user` into `~/.local/bin`, then `rex server install` (personal
  server, starts at boot, survives logout, no sudo).
- Windows: per-user install into `%LOCALAPPDATA%\Superlogical\Rex`, then
  `rex server install --user` (starts at sign-in; no service, no admin, no password).
- Connect from the Mac app: *Add Remote Host…* → `ssh://user@<tailscale-name>`.

## 5. Logins

- `gh`: `GH_TOKEN` in secrets.env is enough (the installer runs `gh auth login --with-token`
  and `gh auth setup-git`). Otherwise `gh auth login --web` and send the user the code.
- Claude Code / Codex: `claude` → `/login`, `codex login`; send the user the URL/code.
  devbox sets up no model proxy. If the user wants one, they will give you a tailnet address
  to point the program at.

## 6. Verify

```sh
./install.sh --profile <p> --dry-run       # (or --items …) should print almost nothing to do
bash scripts/agent-access.sh --check       # all ✓ except clicks you couldn't make
tailscale status && gh auth status && claude -p "say ok"
```

Report to the user: profile installed, what's verified, and anything still pending
(with the exact action they need to take).
