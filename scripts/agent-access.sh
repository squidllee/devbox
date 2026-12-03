#!/usr/bin/env bash
# Make this machine fully drivable by coding agents (it's a disposable dev VM).
# Idempotent. Needs sudo once; afterwards sudo is passwordless.
#   bash scripts/agent-access.sh [--dry-run] [--check]
# What can't be scripted (macOS privacy permissions) is printed as a checklist
# that an agent with computer use can click through; see AGENT_SETUP.md.
set -uo pipefail
DRY=0 CHECK=0
for a in "$@"; do case $a in --dry-run) DRY=1 ;; --check) CHECK=1 ;; esac; done
run()  { echo "+ $*"; [ $DRY = 1 ] || "$@"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$*"; }
todo() { printf '  \033[33m•\033[0m %s\n' "$*"; }
USER_NAME=$(id -un)
OS=$(uname -s)

# --- passwordless sudo -------------------------------------------------------
if sudo -n true 2>/dev/null; then ok "passwordless sudo"
elif [ $CHECK = 1 ]; then todo "passwordless sudo (run without --check; asks for the password once)"
else
  f=/etc/sudoers.d/devbox-$USER_NAME
  echo "+ sudo: allow $USER_NAME without a password ($f)"
  if [ $DRY = 0 ]; then
    echo "$USER_NAME ALL=(ALL) NOPASSWD: ALL" | sudo tee "$f.tmp" >/dev/null &&
      sudo chmod 440 "$f.tmp" && sudo visudo -cf "$f.tmp" >/dev/null && sudo mv "$f.tmp" "$f" ||
      { sudo rm -f "$f.tmp"; echo "  sudoers change failed; left unchanged" >&2; }
  fi
fi
[ $CHECK = 1 ] && S=: || S=run   # in --check mode only report

if [ "$OS" = Darwin ]; then
  # --- never sleep, no screen lock (agents and remote sessions stay alive) ---
  if pmset -g | grep -qE '^ *sleep +0'; then ok "sleep disabled"
  else $S sudo pmset -a sleep 0 displaysleep 0 disksleep 0 powernap 0; fi
  $S defaults -currentHost write com.apple.screensaver idleTime -int 0
  $S sudo defaults write /Library/Preferences/com.apple.screensaver loginWindowIdleTime -int 0
  # --- SSH in (Rex remote hosts, rsync, agents on other machines) ---
  if sudo -n launchctl print system/com.openssh.sshd >/dev/null 2>&1; then ok "SSH (Remote Login) on"
  else $S sudo launchctl enable system/com.openssh.sshd; $S sudo launchctl bootstrap system /System/Library/LaunchDaemons/ssh.plist 2>/dev/null; fi
  # --- developer tools without auth prompts (lldb, Instruments, simulators) ---
  DevToolsSecurity -status 2>/dev/null | grep -q enabled && ok "developer mode" || $S sudo DevToolsSecurity -enable
  # --- apps installed by script: no "downloaded from the internet" dialogs ---
  for app in /Applications/Rex.app /Applications/T3\ Code*.app /Applications/Helium.app; do
    [ -d "$app" ] && xattr -p com.apple.quarantine "$app" >/dev/null 2>&1 && $S sudo xattr -dr com.apple.quarantine "$app"
  done
  # --- privacy (TCC) permissions: Apple only allows these by clicking or MDM ---
  echo
  echo "  macOS privacy permissions (System Settings → Privacy & Security), grant each to"
  echo "  T3 Code, Rex and Terminal (plus Helium for Screen Recording):"
  for pane in Accessibility:Privacy_Accessibility "Screen & System Audio Recording:Privacy_ScreenCapture" \
              "Full Disk Access:Privacy_AllFiles" "Automation:Privacy_Automation" \
              "App Management:Privacy_AppBundles" "Developer Tools:Privacy_DevTools"; do
    todo "${pane%%:*}   open 'x-apple.systempreferences:com.apple.preference.security?${pane##*:}'"
  done
  todo "Tailscale: allow its VPN configuration / system extension on first launch"

elif [ "$OS" = Linux ]; then
  # --- keep user services (rex server, t3 up) running when logged out ---
  if have_linger=$(loginctl show-user "$USER_NAME" -p Linger 2>/dev/null) && [ "$have_linger" = Linger=yes ]; then ok "lingering user services"
  elif command -v loginctl >/dev/null; then $S sudo loginctl enable-linger "$USER_NAME"; fi
  # --- docker without sudo, if docker is present ---
  if getent group docker >/dev/null; then
    id -nG | grep -qw docker && ok "docker group" || $S sudo usermod -aG docker "$USER_NAME"
  fi
  # --- lots of file watchers (bun/vite/electron/cargo watch) ---
  [ "$(cat /proc/sys/fs/inotify/max_user_watches 2>/dev/null)" -ge 524288 ] 2>/dev/null && ok "inotify watches" || {
    $S bash -c "echo fs.inotify.max_user_watches=524288 | sudo tee /etc/sysctl.d/90-devbox.conf >/dev/null"
    $S sudo sysctl -q --system; }
fi
echo
echo "agent-access: done"
