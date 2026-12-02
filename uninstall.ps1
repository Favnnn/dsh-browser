# uninstall.ps1 - remove dsh-builtin-browser (the DSH sidebar browser plugin) from a DSH profile.
# ASCII-only source: Windows PowerShell 5.1 reads BOM-less files as ANSI.
#
# The primary step is the harness's own removal, run from the harness checkout:
#   pnpm dsh plugin --profile web remove dsh-builtin-browser
#
# After a successful remove this script also cleans up this package's packed
# tarballs in the profile's .artifacts directory (each deleted by its own
# literal path). It never touches other plugins' artifacts.
#
# Web-profile note: the web install does not modify DSH host files, so nothing
# else needs restoring. Desktop-profile note: if the Desktop host patch was
# applied from the plugin's own Settings -> Browser page, restore the host
# files there first (Restore action) so the Desktop host is left pristine.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File uninstall.ps1
#   powershell -ExecutionPolicy Bypass -File uninstall.ps1 -Profile desktop
#   powershell -ExecutionPolicy Bypass -File uninstall.ps1 -CheckOnly

param(
  # Harness source checkout. Probed automatically when omitted.
  [string]$HarnessRoot = '',
  # Profile the bundle was installed into.
  [string]$Profile = 'web',
  # Print what would happen and exit without removing anything.
  [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'

$PluginPackage = 'dsh-builtin-browser'

# --- Resolve the harness home ---------------------------------------------------
$DshHome = $env:DSH_HOME
if ([string]::IsNullOrEmpty($DshHome)) { $DshHome = Join-Path $env:USERPROFILE '.dsh' }

# --- Locate the harness checkout -------------------------------------------------
$HarnessCandidates = @(
  $HarnessRoot,
  $env:DSH_ROOT,
  'C:\Deepseek-Harness\deepseek-harness-v0.2.2-rc.5',
  'C:\Deepseek-Harness\deepseek-harness-v0.2.0-rc.2',
  'C:\Deepseek-Harness\deepseek-harness'
) | Where-Object { -not [string]::IsNullOrEmpty($_) }

$Harness = $null
foreach ($Root in $HarnessCandidates) {
  if (Test-Path (Join-Path $Root 'apps/cli/package.json')) { $Harness = $Root; break }
}

# --- Read the current profile row ---------------------------------------------------
$ProfileManifestPath = Join-Path $DshHome "profiles/$Profile/package.json"
$InstalledSpec = $null
if (Test-Path -LiteralPath $ProfileManifestPath) {
  try {
    $InstalledSpec = (Get-Content $ProfileManifestPath -Raw | ConvertFrom-Json).dependencies.($PluginPackage)
  } catch {
    $InstalledSpec = $null
  }
}

if ([string]::IsNullOrEmpty($InstalledSpec)) {
  Write-Host "$PluginPackage is not present in the '$Profile' profile manifest - nothing to remove."
  if ($CheckOnly) { exit 0 }
  exit 0
}

Write-Host "Profile          : $DshHome\profiles\$Profile"
Write-Host "Installed as     : $PluginPackage = $InstalledSpec"
Write-Host ''
Write-Host "Plan: pnpm dsh plugin --profile $Profile remove $PluginPackage"
if ($CheckOnly) {
  Write-Host 'CheckOnly: nothing was changed.' -ForegroundColor Green
  exit 0
}

# --- The official removal ---------------------------------------------------------
$Removed = $false
if ($null -ne $Harness) {
  Write-Host "Harness checkout : $Harness"
  Write-Host "Removing: pnpm dsh plugin --profile $Profile remove $PluginPackage"
  Push-Location $Harness
  try {
    & pnpm dsh plugin --profile $Profile remove $PluginPackage
    if ($LASTEXITCODE -eq 0) { $Removed = $true }
    else {
      Write-Host "dsh plugin remove reported exit code $LASTEXITCODE (not installed?)." -ForegroundColor Yellow
    }
  } finally {
    Pop-Location
  }
} else {
  Write-Host 'Harness checkout not found; pass -HarnessRoot to remove the bundle via the CLI.' -ForegroundColor Yellow
}

# --- Pointwise cleanup of this package's packed tarballs ----------------------------
# Only after a successful remove: the manifest no longer references them. Each
# deletion names one literal path, never a wildcard delete.
if ($Removed) {
  $ArtifactsDir = Join-Path $DshHome "profiles/$Profile/.artifacts"
  if (Test-Path -LiteralPath $ArtifactsDir) {
    foreach ($Stale in @(Get-ChildItem -LiteralPath $ArtifactsDir -Filter '*.tgz' -File)) {
      if ($Stale.Name -like ($PluginPackage + '-*.tgz')) {
        Remove-Item -Force -LiteralPath $Stale.FullName
        Write-Host "Removed the artifact: $($Stale.FullName)"
      }
    }
  }
}

Write-Host ''
if ($Removed) {
  Write-Host "$PluginPackage uninstalled from the '$Profile' profile. Restart the harness to apply." -ForegroundColor Green
} else {
  Write-Host "$PluginPackage was not removed (see the messages above)." -ForegroundColor Yellow
}
