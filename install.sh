#!/usr/bin/env bash
# Devbox setup for macOS or Linux (Debian/Ubuntu). Safe to re-run.
#   ./install.sh                         full: every item in catalog.txt
#   ./install.sh --profile base          T3 Code, Rex, Tailscale, git, agent access
#   ./install.sh --profile custom        pick items interactively (remembered for next time)
#   ./install.sh --profile custom --items node,bun,claude   pick non-interactively
#   ./install.sh --list                  show every item
#   ./install.sh --dry-run | --config-only | --desktop (Linux GUI apps without $DISPLAY)
#   ./install.sh --reset                 replace agent/T3 settings with config/ exactly (backups kept)
# Secrets (env or secrets.env): see secrets.env.example
set -euo pipefail
cd "$(dirname "$0")"

PROFILE=full DRY=0 RESET=0 CONFIG_ONLY=0 DESKTOP=0 ITEMS_ARG="" LIST=0
while [ $# -gt 0 ]; do case $1 in
  --profile) PROFILE=$2; shift ;;   --profile=*) PROFILE=${1#*=} ;;
  --items) ITEMS_ARG=$2; shift ;;   --items=*) ITEMS_ARG=${1#*=} ;;
  --dry-run) DRY=1 ;; --config-only) CONFIG_ONLY=1 ;; --desktop) DESKTOP=1 ;; --list) LIST=1 ;; --reset) RESET=1 ;;
  -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
  *) echo "unknown flag: $1" >&2; exit 2 ;;
esac; shift; done
[ -n "$ITEMS_ARG" ] && PROFILE=custom

OS=$(uname -s) ARCH=$(uname -m)
case $ARCH in x86_64|amd64) ARCH=x64 ;; aarch64|arm64) ARCH=arm64 ;; esac
[ -f secrets.env ] && { set -a; . ./secrets.env; set +a; }
export PATH="$HOME/.local/bin:$HOME/.bun/bin:$HOME/.cargo/bin:/usr/local/go/bin:$PATH"

step() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
run()  { echo "+ $*"; [ $DRY = 1 ] || "$@"; }
have() { command -v "$1" >/dev/null 2>&1; }
warn() { printf '\033[33m! %s\033[0m\n' "$*" >&2; }
trim() { local v=$1; v=${v#"${v%%[![:space:]]*}"}; printf %s "${v%"${v##*[![:space:]]}"}"; }
SUDO=""; [ "$(id -u)" != 0 ] && SUDO="sudo"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
GUI=$DESKTOP; { [ "$OS" = Darwin ] || [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; } && GUI=1

# ---------------------------------------------------------------- catalog ---
IDS=() GROUPS_=() DESCS=() BREWS=() APTS=() STEPSS=() NEEDS=()
while IFS='|' read -r id grp desc brew apt winget stp needs; do
  id=$(trim "$id"); case $id in ''|'#'*) continue ;; esac
  IDS+=("$id"); GROUPS_+=("$(trim "$grp")"); DESCS+=("$(trim "$desc")")
  BREWS+=("$(trim "$brew")"); APTS+=("$(trim "$apt")"); STEPSS+=("$(trim "$stp")"); NEEDS+=("$(trim "${needs:-}")")
done < catalog.txt
N=${#IDS[@]}
idx_of() { local i; for ((i=0; i<N; i++)); do [ "${IDS[$i]}" = "$1" ] && { echo $i; return; }; done; return 1; }

if [ $LIST = 1 ]; then
  g=""; for ((i=0; i<N; i++)); do
    [ "${GROUPS_[$i]}" != "$g" ] && g=${GROUPS_[$i]} && printf '\n%s\n' "$g"
    printf '  %-14s %s\n' "${IDS[$i]}" "${DESCS[$i]}"
  done; exit 0
fi

# ------------------------------------------------------------- selection ---
SEL=()  # SEL[i]=1 when item i is selected
for ((i=0; i<N; i++)); do SEL[$i]=0; done
select_ids() { local x i; for x in $(echo "$1" | tr ',' ' '); do
  i=$(idx_of "$x") && SEL[$i]=1 || warn "unknown item '$x' (see --list)"; done; }
SAVED=${XDG_CONFIG_HOME:-$HOME/.config}/devbox/custom.items

picker() {  # numbered toggle list on the terminal
  local i input tok a b g
  while :; do
    g=""; echo
    for ((i=0; i<N; i++)); do
      [ "${GROUPS_[$i]}" != "$g" ] && g=${GROUPS_[$i]} && printf '\033[1m%s\033[0m\n' "$g"
      printf '  %2d [%s] %-14s %s\n' $((i+1)) "$([ "${SEL[$i]}" = 1 ] && echo x || echo ' ')" "${IDS[$i]}" "${DESCS[$i]}"
    done
    printf '\nToggle numbers/ranges (e.g. 3 7-9), a=all, n=none, b=base, Enter=done: '
    read -r input </dev/tty || return 0
    [ -z "$input" ] && return 0
    for tok in $input; do case $tok in
      a) for ((i=0; i<N; i++)); do SEL[$i]=1; done ;;
      n) for ((i=0; i<N; i++)); do SEL[$i]=0; done ;;
      b) for ((i=0; i<N; i++)); do [ "${GROUPS_[$i]}" = base ] && SEL[$i]=1 || SEL[$i]=0; done ;;
      *-*) a=${tok%-*}; b=${tok#*-}; for ((i=a; i<=b && i<=N; i++)); do SEL[$((i-1))]=$((1-SEL[$((i-1))])); done ;;
      *) [ "$tok" -ge 1 ] 2>/dev/null && [ "$tok" -le $N ] && SEL[$((tok-1))]=$((1-SEL[$((tok-1))])) ;;
    esac; done
  done
}

case $PROFILE in
  full) for ((i=0; i<N; i++)); do SEL[$i]=1; done ;;
  base) for ((i=0; i<N; i++)); do [ "${GROUPS_[$i]}" = base ] && SEL[$i]=1; done ;;
  custom)
    if [ -n "$ITEMS_ARG" ]; then select_ids "$ITEMS_ARG"
    else
      [ -f "$SAVED" ] && select_ids "$(cat "$SAVED")" || for ((i=0; i<N; i++)); do [ "${GROUPS_[$i]}" = base ] && SEL[$i]=1; done
      if [ -t 0 ] || [ -r /dev/tty ]; then picker
      elif [ ! -f "$SAVED" ]; then echo "custom: no terminal to pick on; pass --items a,b,c" >&2; exit 2; fi
    fi ;;
  *) echo "unknown profile: $PROFILE (base, full, custom)" >&2; exit 2 ;;
esac
# Pull in dependencies until nothing changes.
changed=1; while [ $changed = 1 ]; do changed=0
  for ((i=0; i<N; i++)); do [ "${SEL[$i]}" = 1 ] || continue
    for d in ${NEEDS[$i]}; do j=$(idx_of "$d") && [ "${SEL[$j]}" = 0 ] && SEL[$j]=1 && changed=1 && echo "  + $d (needed by ${IDS[$i]})"; done
  done
done
CHOSEN=""; for ((i=0; i<N; i++)); do [ "${SEL[$i]}" = 1 ] && CHOSEN="$CHOSEN ${IDS[$i]}"; done
CHOSEN=${CHOSEN# }
[ -n "$CHOSEN" ] || { echo "nothing selected" >&2; exit 2; }
if [ $PROFILE = custom ] && [ $DRY = 0 ]; then mkdir -p "$(dirname "$SAVED")"; echo "$CHOSEN" | tr ' ' ',' > "$SAVED"; fi
echo "profile: $PROFILE"; echo "items:   $CHOSEN"

# ---------------------------------------------------------------- helpers ---
gh_latest_tag() {  # repo, grep pattern. Atom feed: not API-rate-limited.
  curl -fsSL "https://github.com/$1/releases.atom" | grep -o "releases/tag/[^\"]*" |
    sed 's#.*/##' | grep -E "${2:-.}" | head -1 | grep . ||
    { warn "Could not read releases of $1."; return 1; }
}
gh_dl() { echo "https://github.com/$1/releases/download/$2/$3"; }
fetch() { run curl -fL --progress-bar -o "$TMP/$2" "$1"; }

install_dmg() {  # url, app glob inside the dmg
  local mnt="$TMP/mnt"; fetch "$1" app.dmg; [ $DRY = 1 ] && return 0
  hdiutil attach -nobrowse -quiet -mountpoint "$mnt" "$TMP/app.dmg"
  # shellcheck disable=SC2086
  cp -R "$mnt"/$2 /Applications/
  hdiutil detach -quiet "$mnt"
}
apt_deb() { fetch "$1" pkg.deb; run $SUDO apt-get install -y "$TMP/pkg.deb"; }
npm_g() {
  local pfx=""; [ "$OS" = Linux ] && [ "$(npm config get prefix 2>/dev/null)" = /usr ] && pfx=$SUDO
  npm ls -g --depth=0 "$1" >/dev/null 2>&1 || run $pfx npm i -g "$1"
}
bun_g() { bun pm ls -g 2>/dev/null | grep -q "$1@" || run bun add -g "$1"; }

add_rc_block() {
  local rc=$1 shell=$2
  [ -f "$rc" ] || touch "$rc"
  grep -q '>>> devbox >>>' "$rc" && return 0
  echo "+ add devbox block to $rc"; [ $DRY = 1 ] && return 0
  cat >> "$rc" <<EOF

# >>> devbox >>>
export PATH="\$HOME/.local/bin:\$HOME/.bun/bin:\$HOME/.cargo/bin:\$HOME/go/bin:/usr/local/go/bin:\$PATH"
command -v direnv >/dev/null && eval "\$(direnv hook $shell)"
command -v zoxide >/dev/null && eval "\$(zoxide init $shell)"
# <<< devbox <<<
EOF
}

# ------------------------------------------------------ package managers ---
packages() {
  local i b
  case $OS in
    Darwin)
      : > "$TMP/Brewfile"
      for ((i=0; i<N; i++)); do [ "${SEL[$i]}" = 1 ] || continue
        for b in ${BREWS[$i]}; do case $b in cask:*) echo "cask \"${b#cask:}\"" ;; node@*) echo "brew \"$b\", link: true" ;; *) echo "brew \"$b\"" ;; esac; done
      done >> "$TMP/Brewfile"
      [ -s "$TMP/Brewfile" ] || return 0
      step Homebrew
      if ! have brew; then
        xcode-select -p >/dev/null 2>&1 || { run xcode-select --install; warn "Finish the Command Line Tools installer, then re-run."; exit 1; }
        run env NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
      fi
      for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do [ -x $b ] && eval "$($b shellenv)" && break; done
      grep -q 'brew shellenv' ~/.zprofile 2>/dev/null || { [ $DRY = 1 ] || echo "eval \"\$($(brew --prefix)/bin/brew shellenv)\"" >> ~/.zprofile; }
      sed 's/^/  /' "$TMP/Brewfile"
      run brew bundle --file "$TMP/Brewfile" ;;
    Linux)
      local pkgs=""; for ((i=0; i<N; i++)); do [ "${SEL[$i]}" = 1 ] && pkgs="$pkgs ${APTS[$i]}"; done
      pkgs=$(echo $pkgs); [ -n "$pkgs" ] || return 0
      have apt-get || { warn "Only apt is automated; install by hand: $pkgs"; return 0; }
      step apt
      run $SUDO apt-get update -y
      # Bulk first; if a name doesn't exist on this release, retry one by one.
      # shellcheck disable=SC2086
      run $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y $pkgs || for x in $pkgs; do
        run $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y "$x" || warn "apt: $x unavailable"; done ;;
  esac
}

# ------------------------------------------------------------------ steps ---
# One function per step name used in catalog.txt. Each is idempotent and
# handles macOS and Linux (no-op where the package manager already covers it).

step_agent-access() { bash scripts/agent-access.sh $([ $DRY = 1 ] && echo --dry-run); }

step_t3() {
  if [ "$OS" = Darwin ]; then
    ls -d /Applications/T3\ Code*.app >/dev/null 2>&1 && { echo "installed (self-updates)"; return; }
    local tag; tag=$(gh_latest_tag pingdotgg/t3code nightly)
    install_dmg "$(gh_dl pingdotgg/t3code "$tag" "T3-Code-${tag#v}-$ARCH.dmg")" "T3 Code*.app"
    return
  fi
  local tag; tag=$(gh_latest_tag pingdotgg/t3code nightly)
  if [ $GUI = 1 ] && ! ls /opt/T3* >/dev/null 2>&1; then
    local da=amd64; [ $ARCH = arm64 ] && da=arm64
    apt_deb "$(gh_dl pingdotgg/t3code "$tag" "T3-Code-${tag#v}-$da.deb")"
  fi
  # Headless server/CLI (`t3`, `t3 up`): useful on every Linux box.
  if [ ! -x ~/.t3/standalone/t3 ]; then
    fetch "$(gh_dl pingdotgg/t3code "$tag" "t3-${tag#v}-linux-$ARCH.tar.gz")" t3.tgz
    run mkdir -p ~/.t3/standalone ~/.local/bin
    run tar -xzf "$TMP/t3.tgz" -C ~/.t3/standalone --strip-components=1
    have t3 || run ln -sf ~/.t3/standalone/t3 ~/.local/bin/t3
  fi
}

step_rex() {
  if [ "$OS" = Darwin ]; then
    if [ ! -d /Applications/Rex.app ]; then
      [ $ARCH = arm64 ] || { warn "Rex for Mac is Apple Silicon only; skipped."; return; }
      install_dmg "$(curl -fsSL https://blob.superlogical.com/public/rex-app/preview-arm64/appcast.xml |
                     grep -o 'url="[^"]*\.dmg"' | head -1 | cut -d'"' -f2)" Rex.app
    fi
    # rex CLI on PATH so agent hooks/skills work outside Rex terminals too.
    local bin="/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
    [ -x "$bin" ] && run mkdir -p ~/.local/bin && run ln -sf "$bin" ~/.local/bin/rex
  else
    # Linux server (beta). Its install script is only shown to logged-in testers,
    # so the URL comes from secrets.env (see AGENT_SETUP.md). --user: ~/.local/bin, no root.
    if ! have rex; then
      [ -n "${REX_LINUX_INSTALL_URL:-}" ] || { warn "Rex: set REX_LINUX_INSTALL_URL (see AGENT_SETUP.md); skipped."; return; }
      run bash -c "curl -fsSL '$REX_LINUX_INSTALL_URL' | sh -s -- --user"
    fi
    # Personal server that starts at boot and survives logout (needs no sudo).
    have rex && { rex server status >/dev/null 2>&1 || run rex server install; }
  fi
  have rex && have claude && run rex skill setup || true
}

step_tailscale() {
  [ "$OS" = Linux ] && ! have tailscale && run bash -c "curl -fsSL https://tailscale.com/install.sh | sh"
  local ts=tailscale
  [ -x /Applications/Tailscale.app/Contents/MacOS/Tailscale ] && ts=/Applications/Tailscale.app/Contents/MacOS/Tailscale
  if "$ts" status >/dev/null 2>&1; then echo "connected"
  elif [ -n "${TS_AUTHKEY:-}" ]; then
    if [ "$OS" = Linux ]; then run $SUDO tailscale up --authkey "$TS_AUTHKEY" --ssh
    else run open -a Tailscale; warn "Approve Tailscale's VPN configuration (AGENT_SETUP.md), then: $ts up --authkey \$TS_AUTHKEY"; fi
  else warn "Tailscale not logged in: set TS_AUTHKEY or follow AGENT_SETUP.md."
  fi
}

step_helium() {
  [ "$OS" = Darwin ] && return 0   # brew cask
  [ $GUI = 1 ] || return 0
  have helium || dpkg -s helium-bin >/dev/null 2>&1 && { echo installed; return; }
  local tag da=amd64; [ $ARCH = arm64 ] && da=arm64
  tag=$(gh_latest_tag imputnet/helium-linux)
  apt_deb "$(gh_dl imputnet/helium-linux "$tag" "helium-bin_${tag}-1_$da.deb")"
}

step_node() {  # Linux: Node 24 (macOS: brew)
  [ "$OS" = Linux ] || return 0
  node -v 2>/dev/null | grep -q '^v24' && return 0
  run bash -c "curl -fsSL https://deb.nodesource.com/setup_24.x | ${SUDO:+$SUDO -E} bash -"
  run $SUDO apt-get install -y nodejs
}

step_gh() {
  [ "$OS" = Linux ] && ! have gh || return 0
  run $SUDO mkdir -p -m 755 /etc/apt/keyrings
  run bash -c "curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg | $SUDO tee /etc/apt/keyrings/githubcli-archive-keyring.gpg >/dev/null"
  run bash -c "echo 'deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main' | $SUDO tee /etc/apt/sources.list.d/github-cli.list >/dev/null"
  run $SUDO apt-get update -y; run $SUDO apt-get install -y gh
}

step_go() {
  [ "$OS" = Linux ] && ! have go || return 0
  local v ga=amd64; [ $ARCH = arm64 ] && ga=arm64
  v=$(curl -fsSL 'https://go.dev/VERSION?m=text' | head -1)
  run bash -c "curl -fsSL https://go.dev/dl/$v.linux-$ga.tar.gz | $SUDO tar -C /usr/local -xz"
}

step_rust() {
  have rustup || run bash -c "curl -fsSL https://sh.rustup.rs | sh -s -- -y --no-modify-path"
  have rustup && { rustup toolchain list 2>/dev/null | grep -q . || run rustup default stable; }
}

# Windows-only items (see install.ps1).
step_windows-build() { :; }

step_uv() { [ "$OS" = Linux ] && ! have uv && run bash -c "curl -LsSf https://astral.sh/uv/install.sh | sh" || true; }
step_devin() { have devin || run bash -c "curl -fsSL https://cli.devin.ai/install.sh | bash"; }

step_bun()      { have bun || run bash -c "curl -fsSL https://bun.sh/install | bash"; }
step_claude()   { have claude || run bash -c "curl -fsSL https://claude.ai/install.sh | bash"; }
step_opencode() { have opencode || run bash -c "curl -fsSL https://opencode.ai/install | bash"; }
step_shell() {
  if [ "$OS" = Darwin ]; then add_rc_block ~/.zshrc zsh
  else add_rc_block ~/.bashrc bash; [ -f ~/.zshrc ] && add_rc_block ~/.zshrc zsh; fi
}
step_gh-auth() {
  have gh || return 0
  gh auth status >/dev/null 2>&1 && { echo "logged in"; return; }
  [ -n "${GH_TOKEN:-}" ] || { warn "gh not logged in: set GH_TOKEN or run gh auth login."; return; }
  # gh uses GH_TOKEN from the env directly; persist it and wire git to it.
  run bash -c 'printf %s "$GH_TOKEN" | env -u GH_TOKEN gh auth login --with-token'
  run gh auth setup-git
}

# ------------------------------------------------------------------- main ---
CONFIG=""
if [ $CONFIG_ONLY = 0 ]; then packages; fi
for ((i=0; i<N; i++)); do
  [ "${SEL[$i]}" = 1 ] || continue
  for s in ${STEPSS[$i]}; do
    case $s in
      config:*) CONFIG="$CONFIG ${s#config:}"; continue ;;
    esac
    [ $CONFIG_ONLY = 1 ] && continue
    case $s in
      npm:*) step "$s"; have npm && npm_g "${s#npm:}" || warn "npm missing; skipped ${s#npm:}" ;;
      bun:*) step "$s"; have bun && bun_g "${s#bun:}" || warn "bun missing; skipped ${s#bun:}" ;;
      *) step "$s"; if declare -F "step_$s" >/dev/null; then "step_$s"; else warn "unknown step '$s'"; fi ;;
    esac
  done
done
[ $CONFIG_ONLY = 0 ] && step shell && step_shell

if [ -n "$CONFIG" ]; then
  CONFIG=$(echo $CONFIG | tr ' ' ',')
  step "Config ($CONFIG)"
  NODE=node
  if ! have node; then  # no Node selected: borrow T3 Code's bundled runtime
    for n in /Applications/T3\ Code*.app/Contents/MacOS/T3\ Code* /opt/T3*/t3-code; do
      [ -x "$n" ] && NODE=$n && export ELECTRON_RUN_AS_NODE=1 && break
    done
  fi
  if have "$NODE" || [ -x "$NODE" ]; then
    args=(--only="$CONFIG"); [ $DRY = 1 ] && args+=(--dry-run); [ $RESET = 1 ] && args+=(--reset)
    "$NODE" scripts/apply-config.mjs "${args[@]}"
  else warn "No Node runtime found; config not applied."
  fi
fi

step "Check"
for c in t3 rex tailscale git gh node bun claude codex devin opencode cafe go cargo uv rg; do
  printf '  %-10s %s\n' "$c" "$(command -v $c || echo '-')"
done
echo; echo "Next: have an agent finish anything flagged above with AGENT_SETUP.md. Open a new shell for PATH changes."
