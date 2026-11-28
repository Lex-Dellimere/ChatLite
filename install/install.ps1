<#
  Installs the chat client on Windows, for the current user. No administrator rights are needed.

    .\install.ps1
    .\install.ps1 -Invite "chat.example.com:7070/key/code" -Name ada
    .\install.ps1 -Desktop
    .\install.ps1 -Remove

  chat.exe is looked for next to this script, then in ..\build.
  If Windows refuses to run the script, start it with:
    powershell -ExecutionPolicy Bypass -File .\install.ps1
#>
param(
  [string]$Invite = "",
  [string]$Name = "",
  [switch]$Desktop,
  [switch]$Remove
)

$ErrorActionPreference = "Stop"

$dest = Join-Path $env:LOCALAPPDATA "Programs\Chat"

function Shortcut-Paths([bool]$withDesktop) {
  $paths = @()
  $programs = [Environment]::GetFolderPath("Programs")
  $desktop = [Environment]::GetFolderPath("Desktop")
  if ($programs) { $paths += (Join-Path $programs "Chat.lnk") }
  if ($withDesktop -and $desktop) { $paths += (Join-Path $desktop "Chat.lnk") }
  return $paths
}
$conf = Join-Path $env:APPDATA "chat"

if ($Remove) {
  Get-Process -Name chat -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$dest*" } | Stop-Process
  Remove-Item -Recurse -Force -ErrorAction SilentlyContinue (@($dest) + (Shortcut-Paths $true))
  Write-Host "Removed the client. Your key and settings stay in $conf"
  exit 0
}

if (-not [Environment]::Is64BitOperatingSystem) {
  throw "The client is built for 64-bit Windows."
}

$exe = $null
foreach ($candidate in @((Join-Path $PSScriptRoot "chat.exe"), (Join-Path $PSScriptRoot "..\build\chat.exe"))) {
  if (Test-Path $candidate) { $exe = (Resolve-Path $candidate).Path; break }
}
if (-not $exe) { throw "Cannot find chat.exe next to this script or in ..\build." }

New-Item -ItemType Directory -Force -Path $dest | Out-Null
Get-Process -Name chat -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$dest*" } | Stop-Process
Copy-Item -Force $exe (Join-Path $dest "chat.exe")
# a file that came from the internet is marked; the copy should start without a warning
try { Unblock-File -Path (Join-Path $dest "chat.exe") } catch { }

Write-Host "Installed $dest\chat.exe"

if ($Invite -ne "" -or $Name -ne "") {
  if ($Invite -eq "" -or $Name -eq "") { throw "Give -Invite and -Name together." }
  New-Item -ItemType Directory -Force -Path $conf | Out-Null
  $settings = Join-Path $conf "settings"
  $dark = (Test-Path $settings) -and ((Get-Content $settings) -contains "theme=dark")
  $text = "invite=$($Invite.Trim())`nname=$($Name.Trim())`n"
  if ($dark) { $text += "theme=dark`n" }
  # plain bytes with \n line ends, as the client writes it
  [IO.File]::WriteAllBytes($settings, [Text.Encoding]::ASCII.GetBytes($text))
  Write-Host "The client will join with that invite as $($Name.Trim())"
}

$shell = New-Object -ComObject WScript.Shell
foreach ($path in (Shortcut-Paths $Desktop.IsPresent)) {
  $link = $shell.CreateShortcut($path)
  $link.TargetPath = Join-Path $dest "chat.exe"
  $link.WorkingDirectory = $dest
  $link.Description = "Talk with your team"
  $link.Save()
}
Write-Host "Added Chat to the Start menu"
