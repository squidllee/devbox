# Devbox setup for Windows. Safe to re-run. Items and profiles come from catalog.txt.
#   powershell -ExecutionPolicy Bypass -File install.ps1                        "full" profile
#   ... -Profile base                    T3 Code, Rex, Tailscale, git, agent access
#   ... -Profile custom                  pick items (remembered for next time)
#   ... -Items codex,bun,helium          custom profile with these items (+ what they need)
#   ... -List | -ConfigOnly | -DryRun
# Secrets (env or secrets.env): see secrets.env.example
param([Alias('Profile')][string]$ProfileName = 'full', [string]$Items, [switch]$List, [switch]$ConfigOnly, [switch]$DryRun)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Set-Location $PSScriptRoot
if ($Items) { $ProfileName = 'custom' }

# ---- catalog -------------------------------------------------------------------
$Catalog = @(foreach ($line in Get-Content catalog.txt) {
  if ($line -match '^\s*(#|$)') { continue }
  $c = @($line -split '\|' | ForEach-Object { $_.Trim() }); while ($c.Count -lt 8) { $c += '' }
  [pscustomobject]@{ Id = $c[0]; Group = $c[1]; Desc = $c[2]; Winget = $c[5]; Steps = $c[6]; Needs = $c[7]; Sel = $false }
})
function Item($id) { $Catalog | Where-Object Id -eq $id | Select-Object -First 1 }

if ($List) {
  $g = ''
  foreach ($i in $Catalog) {
    if ($i.Group -ne $g) { $g = $i.Group; Write-Host $g -ForegroundColor Cyan }
    '  {0,-14} {1}' -f $i.Id, $i.Desc
  }
  "`nProfiles: base (group base), full (everything), custom (-Items a,b,c or pick)"
  exit
}

$cfgHome = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { "$HOME\.config" }
$Saved = "$cfgHome\devbox\custom.items"
function Select-Ids($list) {
  foreach ($id in ($list -split '[,\s]+' | Where-Object { $_ })) {
    $i = Item $id; if ($i) { $i.Sel = $true } else { throw "unknown item: $id (see -List)" }
  }
}
function Picker {
  while ($true) {
    $g = ''; $n = 0; Write-Host
    foreach ($i in $Catalog) {
      $n++
      if ($i.Group -ne $g) { $g = $i.Group; Write-Host $g -ForegroundColor Cyan }
      '  {0,2} [{1}] {2,-14} {3}' -f $n, $(if ($i.Sel) { 'x' } else { ' ' }), $i.Id, $i.Desc
    }
    $in = Read-Host "`nToggle numbers/ranges (e.g. 3 7-9), a=all, n=none, b=base, Enter=done"
    if (-not $in) { return }
    foreach ($t in ($in -split '\s+' | Where-Object { $_ })) {
      switch -regex ($t) {
        '^a$' { $Catalog | ForEach-Object { $_.Sel = $true } }
        '^n$' { $Catalog | ForEach-Object { $_.Sel = $false } }
        '^b$' { $Catalog | ForEach-Object { $_.Sel = ($_.Group -eq 'base') } }
        '^(\d+)-(\d+)$' { foreach ($k in [int]$Matches[1]..[int]$Matches[2]) { if ($k -ge 1 -and $k -le $Catalog.Count) { $Catalog[$k-1].Sel = -not $Catalog[$k-1].Sel } } }
        '^\d+$' { $k = [int]$t; if ($k -ge 1 -and $k -le $Catalog.Count) { $Catalog[$k-1].Sel = -not $Catalog[$k-1].Sel } }
      }
    }
  }
}

switch ($ProfileName) {
  'full' { $Catalog | ForEach-Object { $_.Sel = $true } }
  'base' { $Catalog | ForEach-Object { $_.Sel = ($_.Group -eq 'base') } }
  'custom' {
    if ($Items) { Select-Ids $Items }
    else {
      if (Test-Path $Saved) { Select-Ids (Get-Content $Saved -Raw) } else { $Catalog | ForEach-Object { $_.Sel = ($_.Group -eq 'base') } }
      if ([Environment]::UserInteractive -and -not [Console]::IsInputRedirected) { Picker }
      elseif (-not (Test-Path $Saved)) { throw 'custom: no terminal to pick on; pass -Items a,b,c' }
    }
  }
  default { throw "unknown profile: $ProfileName (base, full, custom)" }
}
# Pull in dependencies until nothing changes.
do {
  $changed = $false
  foreach ($i in @($Catalog | Where-Object Sel)) {
    foreach ($d in ($i.Needs -split '\s+' | Where-Object { $_ })) {
      $j = Item $d; if ($j -and -not $j.Sel) { $j.Sel = $true; $changed = $true; Write-Host "  + $d (needed by $($i.Id))" }
    }
  }
} while ($changed)
$Chosen = @($Catalog | Where-Object Sel)
if (-not $Chosen) { throw 'nothing selected' }
Write-Host "profile: $ProfileName ($(($Chosen | ForEach-Object Id) -join ' '))"
if ($ProfileName -eq 'custom' -and -not $DryRun) {
  New-Item -ItemType Directory -Force (Split-Path $Saved) | Out-Null
  Set-Content $Saved (($Chosen | ForEach-Object Id) -join ',')
}

function Step($m) { Write-Host "`n== $m" -ForegroundColor Cyan }
function Warn($m) { Write-Host "! $m" -ForegroundColor Yellow }
function Have($c) { [bool](Get-Command $c -ErrorAction SilentlyContinue) }
function Run([scriptblock]$b) { Write-Host "+ $b"; if (-not $DryRun) { & $b } }
function Refresh-Path {
  $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
              [Environment]::GetEnvironmentVariable('Path', 'User') +
              ";$HOME\.local\bin;$HOME\.bun\bin;$HOME\.cargo\bin;$HOME\.dotnet"
}
function Set-UserEnv($name, $value) {
  if ([Environment]::GetEnvironmentVariable($name, 'User') -eq $value) { return }
  Write-Host "+ setx $name $value"; if (-not $DryRun) { [Environment]::SetEnvironmentVariable($name, $value, 'User') }
}
function Set-UserPath($dir) {
  $cur = [Environment]::GetEnvironmentVariable('Path', 'User')
  if (($cur -split ';') -contains $dir) { return }
  Write-Host "+ add $dir to user PATH"; if (-not $DryRun) { [Environment]::SetEnvironmentVariable('Path', "$cur;$dir", 'User') }
}
function Latest-Tag($repo, $pattern = '.') {  # Atom feed: not API-rate-limited
  $atom = (Invoke-WebRequest "https://github.com/$repo/releases.atom" -UseBasicParsing).Content
  $tags = [regex]::Matches($atom, 'releases/tag/([^"]+)') | ForEach-Object { $_.Groups[1].Value }
  $t = $tags | Where-Object { $_ -match $pattern } | Select-Object -First 1
  if (-not $t) { throw "Could not read releases of $repo" }; $t
}
function Install-Exe($url, $silentArgs) {
  $exe = Join-Path $env:TEMP ([IO.Path]::GetFileName($url))
  Run { Invoke-WebRequest $url -OutFile $exe -UseBasicParsing; Start-Process $exe -ArgumentList $silentArgs -Wait }
}

if (Test-Path secrets.env) {
  foreach ($line in Get-Content secrets.env) {
    if ($line -match '^\s*([A-Z0-9_]+)\s*=\s*"?(.*?)"?\s*$' -and $Matches[2]) { Set-Item "env:$($Matches[1])" $Matches[2] }
  }
}
$arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
Refresh-Path

$StepImpl = @{
  'agent-access' = { $a = @(); if ($DryRun) { $a += '-DryRun' }
                     powershell -NoProfile -ExecutionPolicy Bypass -File scripts\agent-access.ps1 @a }
  't3' = {
    if ((Test-Path "$env:LOCALAPPDATA\Programs\T3 Code*") -or (Test-Path "$env:LOCALAPPDATA\Programs\t3-code*")) { 'installed (self-updates)'; return }
    $tag = Latest-Tag 'pingdotgg/t3code' 'nightly'
    Install-Exe "https://github.com/pingdotgg/t3code/releases/download/$tag/T3-Code-$($tag.TrimStart('v'))-$arch.exe" '/S'
  }
  'rex' = {
    if (-not (Have rex)) {
      # Rex for Windows is a per-user self-installer (%LOCALAPPDATA%\Superlogical\Rex); its download
      # link is only shown to logged-in beta testers, so it comes from secrets.env.
      if (-not $env:REX_WINDOWS_INSTALLER_URL) { Warn 'Rex: set REX_WINDOWS_INSTALLER_URL (see AGENT_SETUP.md); skipped.'; return }
      Install-Exe $env:REX_WINDOWS_INSTALLER_URL '--user'
      Refresh-Path
    }
    if (Have rex) {
      # --user: start at sign-in via a Run key; no service, no admin, no account password.
      rex server status *> $null; if ($LASTEXITCODE -ne 0) { Run { rex server install --user } }
      if (Have claude) { Run { rex skill setup } }
    }
  }
  'tailscale' = {
    Refresh-Path
    if (-not (Have tailscale)) { Warn 'tailscale not on PATH yet; open a new terminal and re-run.'; return }
    tailscale status *> $null
    if ($LASTEXITCODE -eq 0) { 'connected' }
    elseif ($env:TS_AUTHKEY) { Run { tailscale up --authkey $env:TS_AUTHKEY --unattended } }
    else { Warn 'Tailscale not logged in: set TS_AUTHKEY or follow AGENT_SETUP.md.' }
  }
  'rust' = { if ((Have rustup) -and -not (rustup toolchain list)) { Run { rustup default stable } } }
  'dotnet' = {  # .NET 8 SDK, user-local like the laptop (loop-w); WiX v4+ ships as a dotnet tool (zest)
    if (-not (Test-Path "$HOME\.dotnet\dotnet.exe")) {
      $ch = if ($env:DOTNET_CHANNEL) { $env:DOTNET_CHANNEL } else { '8.0' }
      Run { & ([scriptblock]::Create((Invoke-WebRequest 'https://dot.net/v1/dotnet-install.ps1' -UseBasicParsing).Content)) -Channel $ch }
      Set-UserPath "$HOME\.dotnet"; Set-UserPath "$HOME\.dotnet\tools"; Refresh-Path
    }
    if (-not (Have wix)) { Run { & "$HOME\.dotnet\dotnet.exe" tool install --global wix } }
  }
  'windows-build' = {
    # MSVC (hyperkey, inkling apps/setup): VS Build Tools 2022 with the C++ workload.
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $vc = if (Test-Path $vswhere) { & $vswhere -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath }
    if (-not $vc) {
      Run { winget install --exact --id Microsoft.VisualStudio.2022.BuildTools --silent --accept-package-agreements --accept-source-agreements `
              --override '--quiet --wait --norestart --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended' }
    }
    # GNU-pinned crates (topsy, orca, zest) fetch their toolchain from rust-toolchain.toml on first build.
    if (Have rustup) { Run { rustup toolchain install stable-x86_64-pc-windows-gnu --profile minimal -c clippy,rustfmt } }
    # Env vars the laptop has: GPUI shader compiler, libclang (fframes), shared FFmpeg (fframes).
    $fxc = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\fxc.exe" -ErrorAction SilentlyContinue |
           Sort-Object FullName -Descending | Select-Object -First 1
    if ($fxc) { Set-UserEnv GPUI_FXC_PATH $fxc.FullName }
    if (Test-Path "$env:ProgramFiles\LLVM\bin") { Set-UserEnv LIBCLANG_PATH "$env:ProgramFiles\LLVM\bin" }
    $ff = Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\Gyan.FFmpeg.Shared*\*" -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($ff) { Set-UserEnv FFMPEG_DIR $ff.FullName }
  }
  'bun' = { if (-not (Have bun)) { Run { Invoke-RestMethod https://bun.sh/install.ps1 | Invoke-Expression } } }
  'claude' = { if (-not (Have claude)) { Run { Invoke-RestMethod https://claude.ai/install.ps1 | Invoke-Expression } } }
  'opencode' = { if (-not (Have opencode)) { Run { npm i -g opencode-ai } } }
  'codex' = { if (-not (Have codex)) { Run { npm i -g @openai/codex } } }
  'devin' = { if (-not (Have devin)) { Run { Invoke-RestMethod https://cli.devin.ai/install.ps1 | Invoke-Expression } } }
  'shell' = {
    if (-not (Test-Path $PROFILE)) { New-Item -ItemType File -Force $PROFILE | Out-Null }
    if (Select-String -Quiet -Path $PROFILE -Pattern 'devbox') { return }
    $block = @'

# >>> devbox >>>
if (Get-Command zoxide -ErrorAction SilentlyContinue) { Invoke-Expression (& { (zoxide init powershell | Out-String) }) }
if (Get-Command direnv -ErrorAction SilentlyContinue) { Invoke-Expression "$(direnv hook pwsh)" }
# <<< devbox <<<
'@
    Run { Add-Content -Path $PROFILE -Value $block }
  }
  'gh-auth' = {
    if (-not (Have gh)) { return }
    gh auth status *> $null; if ($LASTEXITCODE -eq 0) { 'logged in'; return }
    if (-not $env:GH_TOKEN) { Warn 'gh not logged in: set GH_TOKEN or run gh auth login.'; return }
    Run { $t = $env:GH_TOKEN; Remove-Item env:GH_TOKEN; $t | gh auth login --with-token; $env:GH_TOKEN = $t; gh auth setup-git }
  }
  # Installed by their winget column on Windows:
  'node' = {}; 'gh' = {}; 'go' = {}; 'uv' = {}; 'helium' = {}
}


$config = @()
if (-not $ConfigOnly) {
  if (-not (Have winget)) { throw 'winget is missing. Install "App Installer" from the Microsoft Store, then re-run.' }
  Step 'winget'
  foreach ($id in ($Chosen | ForEach-Object { $_.Winget -split '\s+' } | Where-Object { $_ })) {
    winget list --exact --id $id --accept-source-agreements *> $null
    if ($LASTEXITCODE -eq 0) { Write-Host "  $id (installed)"; continue }
    Run { winget install --exact --id $id --silent --accept-package-agreements --accept-source-agreements }
  }
  Refresh-Path
}
foreach ($i in $Chosen) {
  foreach ($s in ($i.Steps -split '\s+' | Where-Object { $_ })) {
    if ($s -like 'config:*') { $config += $s.Substring(7); continue }
    if ($ConfigOnly) { continue }
    Step "$($i.Id): $s"
    try {
      if ($s -like 'npm:*') {
        $p = $s.Substring(4); if (-not (Have npm)) { Refresh-Path }
        npm ls -g --depth=0 $p *> $null; if ($LASTEXITCODE -ne 0) { Run { npm i -g $p } } else { 'installed' }
      } elseif ($s -like 'bun:*') {
        $p = $s.Substring(4); if (-not (Have bun)) { Refresh-Path }
        if (-not ((bun pm ls -g 2>$null) -match [regex]::Escape("$p@"))) { Run { bun add -g $p } } else { 'installed' }
      } elseif ($StepImpl.ContainsKey($s)) { & $StepImpl[$s] }
      else { Warn "unknown step '$s'" }
    } catch { Warn "$($i.Id) ($s) failed: $_" }
  }
}
if (-not $ConfigOnly) { Step 'shell'; & $StepImpl['shell'] }

if ($config) {
  Step "Config ($($config -join ','))"
  $node = (Get-Command node -ErrorAction SilentlyContinue).Source
  if (-not $node) {  # no Node selected: borrow T3 Code's bundled runtime
    $node = Get-ChildItem "$env:LOCALAPPDATA\Programs\*T3*\T3 Code*.exe" -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
    if ($node) { $env:ELECTRON_RUN_AS_NODE = '1' }
  }
  if ($node) {
    $a = @("--only=$($config -join ',')"); if ($DryRun) { $a += '--dry-run' }
    & $node scripts/apply-config.mjs @a
    Remove-Item env:ELECTRON_RUN_AS_NODE -ErrorAction SilentlyContinue
  } else { Warn 'No Node runtime found; config not applied (select "node" or install T3 Code).' }
}

Step 'Check'
foreach ($c in 't3', 'rex', 'tailscale', 'git', 'gh', 'node', 'pnpm', 'bun', 'claude', 'codex', 'devin', 'opencode', 'cafe', 'go', 'cargo', 'uv', 'rg', 'dotnet', 'wix') {
  $p = (Get-Command $c -ErrorAction SilentlyContinue).Source
  '  {0,-10} {1}' -f $c, $(if ($p) { $p } else { '-' })
}
Write-Host "`nNext: have an agent finish anything flagged above with AGENT_SETUP.md. Open a new terminal for PATH changes."
