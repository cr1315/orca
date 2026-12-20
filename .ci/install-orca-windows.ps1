#Requires -Version 5.1
<#
Install an unsigned fork build (or the official release) of Orca for the current Windows user (x64).
The installed version and the profile are backed up first; -Rollback reinstalls the newest backed-up official version.
The Windows counterpart of install-orca-macos.zsh. See cr1315/orca#2.

  install-orca-windows.ps1 -Tag <tag>      fork Release asset orca-windows-setup.exe (public; no auth)
  install-orca-windows.ps1 -Run <run-id>   fork-build run artifact (needs an api.github.com entry in %USERPROFILE%\_netrc)
  install-orca-windows.ps1 -Exe <path>     an installer already on disk
  install-orca-windows.ps1 -Official       latest official release from stablyai/orca
  install-orca-windows.ps1 -Rollback       reinstall the official version recorded in the newest backup that has one
  -NoProfileBackup                         skip copying %APPDATA%\orca

Windows PowerShell 5.1 or PowerShell 7; the default execution policy refuses an unsigned script file:
  powershell -NoProfile -ExecutionPolicy Bypass -File .ci\install-orca-windows.ps1 -Tag <tag>
#>
[CmdletBinding(DefaultParameterSetName = 'None')]
param(
  [Parameter(ParameterSetName = 'Tag', Mandatory = $true)][string]$Tag,
  [Parameter(ParameterSetName = 'Run', Mandatory = $true)][string]$Run,
  [Parameter(ParameterSetName = 'Exe', Mandatory = $true)][string]$Exe,
  [Parameter(ParameterSetName = 'Official', Mandatory = $true)][switch]$Official,
  [Parameter(ParameterSetName = 'Rollback', Mandatory = $true)][switch]$Rollback,
  [switch]$NoProfileBackup
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ParameterSet = $PSCmdlet.ParameterSetName

$ForkRepo = 'cr1315/orca'
$OfficialRepo = 'stablyai/orca'
$ExeAsset = 'orca-windows-setup.exe'
$ProfileDir = Join-Path $env:APPDATA 'orca'
$Backups = Join-Path $env:USERPROFILE 'OrcaBackups'
$Netrc = Join-Path $env:USERPROFILE '_netrc'
# electron-builder's one-click installer registers here: HKCU for this user, HKLM for a per-machine install.
$UninstallKeys = @(
  'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
  'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
  'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
)

function Fail([string]$Message) { throw "error: $Message" }
function Info([string]$Message) { Write-Host "==> $Message" }

function Get-OrcaRegistrations {
  @(Get-ItemProperty -Path $UninstallKeys -ErrorAction SilentlyContinue |
      Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -eq 'Orca' })
}

# The one registration this script may replace: this user's, never a per-machine install.
function Get-CurrentInstall {
  $found = Get-OrcaRegistrations
  if ($found | Where-Object { $_.PSPath -like '*HKEY_LOCAL_MACHINE*' }) {
    Fail 'Orca is installed for all users (per-machine). Uninstall it first; this script installs per-user only.'
  }
  if ($found.Count -gt 1) { Fail "found $($found.Count) Orca registrations under HKCU; uninstall the extras first." }
  if ($found.Count -eq 0) { return $null }
  $reg = $found[0]
  # UninstallString is "<install dir>\Uninstall Orca.exe" /currentuser.
  if ($reg.UninstallString -notmatch '^"([^"]+)"') { Fail "cannot read the install folder from: $($reg.UninstallString)" }
  [pscustomobject]@{ Version = [string]$reg.DisplayVersion; Dir = (Split-Path -Parent $Matches[1]) }
}

# The installer stops whatever runs from the install folder without asking when silent; check first instead.
# Checked right before the install, so Orca can stay open while the download runs.
function Assert-OrcaQuit($install) {
  if (-not $install) { return }
  $prefix = (Join-Path $install.Dir '').ToLowerInvariant()
  $running = @(Get-Process | Where-Object { $_.Path -and $_.Path.ToLowerInvariant().StartsWith($prefix) })
  if ($running.Count -gt 0) {
    Fail 'Orca is running. Quit it (File > Quit, or Quit from the tray icon) and run this again.'
  }
}

function Backup-Current($install, [bool]$withProfile) {
  $dest = Join-Path $Backups (Get-Date -Format 'yyyyMMdd-HHmmss')
  New-Item -ItemType Directory -Force -Path $dest | Out-Null
  if ($install) {
    # The installed files are not copied: -Rollback reinstalls this version from its official release.
    Info "Recording the installed version $($install.Version) in $dest\version.txt"
    Set-Content -Path (Join-Path $dest 'version.txt') -Value $install.Version -Encoding Ascii
  }
  if ($withProfile -and (Test-Path -LiteralPath $ProfileDir)) {
    Info "Backing up the profile to $dest\profile"
    # robocopy reports each file it cannot copy and keeps going; exit codes 8 and up mean some failed.
    robocopy $ProfileDir (Join-Path $dest 'profile') /E /COPY:DAT /R:0 /W:0 /NFL /NDL /NJH /NJS /NP
    if ($LASTEXITCODE -ge 8) {
      Fail "profile backup failed (robocopy exit $LASTEXITCODE). A file may be in use; quit Orca, or pass -NoProfileBackup."
    }
  }
}

function Install-Exe([string]$exe, [bool]$withProfile) {
  if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { Fail "no such file: $exe" }
  $current = Get-CurrentInstall
  Assert-OrcaQuit $current
  Backup-Current $current $withProfile
  # A browser download carries the internet zone mark, which makes SmartScreen ask before an unsigned exe runs.
  Unblock-File -LiteralPath $exe
  Info "Installing $exe silently (/S)"
  $proc = Start-Process -FilePath $exe -ArgumentList '/S' -PassThru
  # Reading Handle keeps ExitCode available after the process exits.
  $null = $proc.Handle
  $proc.WaitForExit()
  if ($proc.ExitCode -ne 0) { Fail "the installer exited with code $($proc.ExitCode)" }
  $after = Get-CurrentInstall
  if (-not $after) { Fail 'the installer finished but registered no Orca install' }
  Info "Installed $($after.Version) in $($after.Dir)"
  $sig = Get-AuthenticodeSignature -LiteralPath (Join-Path $after.Dir 'Orca.exe')
  Info "Orca.exe signature: $($sig.Status)"
}

function Get-File([string]$url, [string]$out, [switch]$Auth) {
  # curl.exe ships with Windows 10 1803+; Invoke-WebRequest in Windows PowerShell is slow on large files.
  $authArgs = @()
  if ($Auth) {
    if (-not (Test-Path -LiteralPath $Netrc)) { Fail "no $Netrc; add an api.github.com entry to use -Run" }
    $authArgs = @('--netrc-file', $Netrc)
  }
  curl.exe -fL --progress-bar @authArgs -o $out $url
  if ($LASTEXITCODE -ne 0) { Fail "download failed (curl exit $LASTEXITCODE): $url" }
}

function Invoke-Main {
  if ($env:OS -ne 'Windows_NT') { Fail 'this runs on Windows only' }
  $arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
  if ($arch -ne 'AMD64') { Fail "this installs the x64 Windows build only (this machine is $arch)" }
  $withProfile = -not $NoProfileBackup

  switch ($ParameterSet) {
    'Tag' {
      Info "Downloading $ExeAsset from $ForkRepo release $Tag"
      Get-File "https://github.com/$ForkRepo/releases/download/$Tag/$ExeAsset" (Join-Path $work $ExeAsset)
      Install-Exe (Join-Path $work $ExeAsset) $withProfile
    }
    'Run' {
      Info "Looking up the Windows artifact of run $Run"
      $listing = Join-Path $work 'artifacts.json'
      Get-File "https://api.github.com/repos/$ForkRepo/actions/runs/$Run/artifacts?per_page=100" $listing -Auth
      $hit = @((Get-Content -Raw -LiteralPath $listing | ConvertFrom-Json).artifacts |
          Where-Object { $_.name -like 'orca-windows-x64-*' -and -not $_.expired }) | Select-Object -First 1
      if (-not $hit) { Fail "run $Run has no unexpired orca-windows-x64-* artifact" }
      Get-File $hit.archive_download_url (Join-Path $work 'artifact.zip') -Auth
      Expand-Archive -LiteralPath (Join-Path $work 'artifact.zip') -DestinationPath (Join-Path $work 'artifact')
      Install-Exe (Join-Path $work "artifact\$ExeAsset") $withProfile
    }
    'Exe' {
      Install-Exe (Resolve-Path -LiteralPath $Exe).Path $withProfile
    }
    'Official' {
      Info "Downloading the latest official $ExeAsset from $OfficialRepo"
      Get-File "https://github.com/$OfficialRepo/releases/latest/download/$ExeAsset" (Join-Path $work $ExeAsset)
      Install-Exe (Join-Path $work $ExeAsset) $withProfile
    }
    'Rollback' {
      # Newest backup whose recorded version is an official release (fork builds carry a -local suffix).
      $pick = $null
      if (Test-Path -LiteralPath $Backups) {
        foreach ($dir in (Get-ChildItem -LiteralPath $Backups -Directory | Sort-Object Name -Descending)) {
          $file = Join-Path $dir.FullName 'version.txt'
          if (Test-Path -LiteralPath $file) {
            $version = (Get-Content -Raw -LiteralPath $file).Trim()
            if ($version -and $version -notlike '*-local*') {
              $pick = [pscustomobject]@{ Dir = $dir.FullName; Version = $version }
              break
            }
          }
        }
      }
      if (-not $pick) { Fail "no backup under $Backups records an official version; use -Official instead" }
      Info "Downloading the official $ExeAsset for v$($pick.Version) (recorded in $($pick.Dir))"
      Get-File "https://github.com/$OfficialRepo/releases/download/v$($pick.Version)/$ExeAsset" (Join-Path $work $ExeAsset)
      Install-Exe (Join-Path $work $ExeAsset) $false
      Info "The profile is left as is; its backup from that install is $($pick.Dir)\profile"
    }
    default { Fail 'choose one of -Tag, -Run, -Exe, -Official, -Rollback' }
  }
  Info 'Done. Before connecting a host, set Settings > Updates to off while on a fork build, and back to on after rollback.'
}

$work = Join-Path ([IO.Path]::GetTempPath()) ("orca-install-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
$code = 0
try {
  Invoke-Main
} catch {
  [Console]::Error.WriteLine($_.Exception.Message)
  $code = 1
} finally {
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
exit $code
