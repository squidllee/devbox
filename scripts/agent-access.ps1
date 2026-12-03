# Make this Windows VM fully drivable by coding agents. Idempotent.
# Self-elevates once (one UAC prompt); afterwards admins elevate without prompting.
#   powershell -ExecutionPolicy Bypass -File scripts\agent-access.ps1 [-Check] [-DryRun]
param([switch]$Check, [switch]$DryRun)
$ErrorActionPreference = 'Continue'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
  [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin -and -not $Check -and -not $DryRun) {
  $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
  Start-Process powershell -Verb RunAs -Wait -ArgumentList $argList
  exit
}

function Ok($m)   { Write-Host "  [ok] $m" -ForegroundColor Green }
function Todo($m) { Write-Host "  [..] $m" -ForegroundColor Yellow }
function Reg($path, $name, $value, $label) {
  $cur = (Get-ItemProperty -Path $path -Name $name -ErrorAction SilentlyContinue).$name
  if ($cur -eq $value) { Ok $label; return }
  if ($Check) { Todo $label; return }
  Write-Host "+ $label ($path\$name = $value)"
  if (-not $DryRun) {
    if (-not (Test-Path $path)) { New-Item -Path $path -Force | Out-Null }
    Set-ItemProperty -Path $path -Name $name -Value $value -Type DWord
  }
}

$sys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
Reg $sys 'ConsentPromptBehaviorAdmin' 0 'UAC: admins elevate without a prompt'
Reg $sys 'PromptOnSecureDesktop' 0 'UAC: no secure-desktop dimming'
Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock' 'AllowDevelopmentWithoutDevLicense' 1 'Developer Mode (symlinks without admin)'
Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'LongPathsEnabled' 1 'long paths'

# Built-in sudo (Windows 11 24H2+): run elevated commands inline from agent shells.
if (Get-Command sudo.exe -ErrorAction SilentlyContinue) {
  Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Sudo' 'Enabled' 3 'sudo (inline mode)'
}

if ((Get-ExecutionPolicy -Scope CurrentUser) -in 'RemoteSigned', 'Unrestricted', 'Bypass') { Ok 'execution policy' }
elseif ($Check) { Todo 'execution policy' }
elseif (-not $DryRun) { Set-ExecutionPolicy RemoteSigned -Scope CurrentUser -Force; Write-Host '+ execution policy RemoteSigned' }

# Never sleep / hibernate (agents and remote sessions stay alive).
if (-not $Check) {
  foreach ($c in 'standby-timeout-ac', 'monitor-timeout-ac', 'hibernate-timeout-ac') {
    Write-Host "+ powercfg /change $c 0"; if (-not $DryRun) { powercfg /change $c 0 }
  }
  if (-not $DryRun) { powercfg /hibernate off 2>$null }
}

# SSH in (Rex remote hosts, agents on other machines).
$ssh = Get-WindowsCapability -Online -Name 'OpenSSH.Server*' -ErrorAction SilentlyContinue
if ($ssh.State -eq 'Installed' -and (Get-Service sshd -ErrorAction SilentlyContinue).Status -eq 'Running') { Ok 'OpenSSH server' }
elseif ($Check) { Todo 'OpenSSH server' }
elseif (-not $DryRun) {
  Write-Host '+ OpenSSH server'
  Add-WindowsCapability -Online -Name $ssh.Name | Out-Null
  Set-Service sshd -StartupType Automatic; Start-Service sshd
}

if (Get-Command git -ErrorAction SilentlyContinue) {
  if (-not $Check -and -not $DryRun) { git config --global core.longpaths true }
}
Write-Host 'agent-access: done'
