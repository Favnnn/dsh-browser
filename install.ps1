# install.ps1 - BUILD dsh-builtin-browser FROM THIS FOLDER and install it into a DSH profile.
# ASCII-only source: Windows PowerShell 5.1 reads BOM-less files as ANSI.
#
# Nothing plugin-related is downloaded from npm: the tarball is packed from THIS
# folder's sources, so the installed version is always this exact local build.
# Only the build toolchain (typescript/tsdown/lightningcss/katex/tldts) may be
# fetched once from the registry if the harness checkout does not already carry
# it - the same as the pnpm install step every other local plugin build needs.
#
# HOW IT WORKS
#   1. Copy this folder into a staging directory inside the harness checkout
#      (excluding node_modules/.git/dist). The copy is needed because the build
#      tools resolve imports by walking up node_modules, and this checkout has
#      none of its own; from the staging copy the walk-up reaches the harness's
#      node_modules.
#   2. Install the missing build tools into the staging copy (only what the
#      harness root does not already provide).
#   3. Run the package's own build (scripts/build.mjs): lib/ + lib/client.js.
#   4. Rewrite package.json into the consumer form (publishConfig.exports,
#      workspace:^ peers -> real ranges) exactly like the author's pack.mjs.
#   5. SMART UPDATE CHECK: hash the built result and the profile's installed
#      copy. When they are identical the script exits without touching pnpm -
#      re-running install.bat after NO source change costs nothing and keeps
#      the plugin's Plugins-page settings. When the build differs, the profile
#      copy is refreshed with the harness's own manager (remove + add; pnpm
#      does not re-materialize an unchanged file: spec, so the remove is what
#      makes an update land), and the settings note is printed.
#   6. Pointwise cleanup of superseded tarballs of this package only.
#
# The profile holds its own copy, so this folder can be moved or deleted after
# installing. Re-running this script after editing the sources IS the update
# path: rebuild, repack, re-add.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File install.ps1                # web profile
#   powershell -ExecutionPolicy Bypass -File install.ps1 -Profile desktop
#   powershell -ExecutionPolicy Bypass -File install.ps1 -CheckOnly     # plan only

param(
  # Harness source checkout (provides the dsh CLI). Probed automatically when omitted.
  [string]$HarnessRoot = '',
  # Profile to install into. The web app (dsh web) is this plugin's default target.
  [string]$Profile = 'web',
  # Print what would happen and exit without building or installing.
  [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'

$PluginPackage = 'dsh-builtin-browser'
$PluginDir = Split-Path -Parent $MyInvocation.MyCommand.Path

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
if ($null -eq $Harness) {
  throw ("Harness checkout not found. Pass it explicitly: install.ps1 -HarnessRoot <path> " +
         "(looked in: $($HarnessCandidates -join '; ')).")
}
Write-Host "Plugin sources   : $PluginDir"
Write-Host "Harness checkout : $Harness"

# --- Read the local version -------------------------------------------------------
$ManifestPath = Join-Path $PluginDir 'package.json'
$Manifest = Get-Content $ManifestPath -Raw | ConvertFrom-Json
if ($Manifest.name -ne $PluginPackage) {
  throw "Unexpected package name '$($Manifest.name)' in $ManifestPath (expected $PluginPackage)."
}
$Version = $Manifest.version
Write-Host "Local version    : $Version (the tarball is packed from these sources)"
Write-Host "Profile          : $DshHome\profiles\$Profile"

# --- Sanity checks ----------------------------------------------------------------
if (-not (Get-Command pnpm -ErrorAction SilentlyContinue)) {
  throw 'pnpm was not found on PATH. Install it first: npm install -g pnpm'
}
if (-not (Get-Command npm -ErrorAction SilentlyContinue)) {
  throw 'npm was not found on PATH. It ships with Node.js.'
}

$ArtifactsDir = Join-Path $DshHome "profiles/$Profile/.artifacts"
$ArtifactName = '{0}-{1}.tgz' -f $PluginPackage, $Version
$ArtifactPath = Join-Path $ArtifactsDir $ArtifactName
$ProfileManifestPath = Join-Path $DshHome "profiles/$Profile/package.json"
$InstalledDir = Join-Path $DshHome "profiles/$Profile/node_modules/$PluginPackage"

if ($CheckOnly) {
  Write-Host ''
  Write-Host "Plan: build this folder, pack $ArtifactName and register it with"
  Write-Host "      pnpm dsh plugin --profile $Profile add (a profile copy that is already"
  Write-Host "      byte-identical to the new build is left untouched, settings kept)."
  Write-Host 'CheckOnly: nothing was changed.' -ForegroundColor Green
  exit 0
}

# --- Content signature --------------------------------------------------------------
# SHA-256 of every file of the build result that can change behavior: the whole
# lib/ tree, the bundle patch, the (consumer-form) manifest, and the runtime
# asset trees. node_modules subtrees are skipped on both sides (the installed
# copy carries its own dependency links; the staging copy carries build tools).
# The walk is manual (System.IO enumeration) because the profile's installed
# copy is a pnpm junction and Get-ChildItem -Recurse on Windows PowerShell 5.1
# does not descend past a reparse point.
function Get-ContentSignature {
  param([string]$Root)
  $map = @{}
  foreach ($rel in @('cordis.patch.yml', 'package.json')) {
    $path = Join-Path $Root ($rel -replace '/', '\')
    if (Test-Path -LiteralPath $path) {
      $map[$rel] = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    }
  }
  foreach ($dir in @('lib', 'browser-extension', 'native-host', 'desktop-bridge', 'assets')) {
    $dirPath = Join-Path $Root ($dir -replace '/', '\')
    if (-not (Test-Path -LiteralPath $dirPath)) { continue }
    $stack = New-Object System.Collections.Stack
    $stack.Push((Get-Item -LiteralPath $dirPath).FullName)
    while ($stack.Count -gt 0) {
      $current = $stack.Pop()
      foreach ($file in [System.IO.Directory]::EnumerateFiles($current)) {
        $rel = $file.Substring($Root.Length).TrimStart('\', '/').Replace('\', '/')
        # Relative path only: the installed copy itself lives under the profile's
        # node_modules, so the absolute path always matches and would hide it.
        if ($rel -match '(^|/)node_modules(/|$)') { continue }
        $map[$rel] = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
      }
      foreach ($sub in [System.IO.Directory]::EnumerateDirectories($current)) {
        $relSub = $sub.Substring($Root.Length).TrimStart('\', '/').Replace('\', '/')
        if ($relSub -match '(^|/)node_modules(/|$)') { continue }
        $stack.Push($sub)
      }
    }
  }
  return $map
}

function Test-SignatureEqual {
  param($Left, $Right)
  if ($Left.Count -ne $Right.Count) { return $false }
  foreach ($entry in $Left.GetEnumerator()) {
    if (-not $Right.ContainsKey($entry.Key)) { return $false }
    if ($Right[$entry.Key] -ne $entry.Value) { return $false }
  }
  return $true
}

# --- 1. Staging copy inside the harness checkout -----------------------------------
# The build tools resolve their own imports by walking up node_modules from the
# scripts; a staging copy under the harness checkout reaches the harness's
# node_modules, so only the tools the harness lacks must be downloaded.
$Staging = Join-Path $Harness '.dsh-browser-build'
Write-Host ''
Write-Host "Staging copy     : $Staging"
New-Item -ItemType Directory -Force -Path $Staging | Out-Null
robocopy $PluginDir $Staging /MIR /NFL /NDL /NJH /NJS /NP `
  /XD node_modules .git .dsh-sdk-types dist .acl-recovery | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy failed with exit code $LASTEXITCODE." }
if (Test-Path (Join-Path $Staging 'lib')) {
  Remove-Item -Recurse -Force (Join-Path $Staging 'lib')
}

# --- 2. Install the missing build tools --------------------------------------------
# The package's own manifest declares workspace:^ devDependencies (it lives in
# the author's monorepo), so the tools are installed against a minimal manifest;
# the real manifest is restored before building.
$Tools = @(
  @{ Name = 'typescript';   Spec = 'typescript@^5.5.0' }
  @{ Name = 'tsdown';       Spec = 'tsdown@^0.22.2' }
  @{ Name = 'lightningcss'; Spec = 'lightningcss@^1.32.0' }
  @{ Name = 'katex';        Spec = 'katex@0.16.25' }
  @{ Name = 'tldts';        Spec = 'tldts@6.1.86' }
  @{ Name = '@types/node';  Spec = '@types/node@^22' }
)
$Missing = @()
foreach ($Tool in $Tools) {
  $InStaging = Test-Path (Join-Path $Staging "node_modules/$($Tool.Name)/package.json")
  $InHarness = Test-Path (Join-Path $Harness "node_modules/$($Tool.Name)/package.json")
  if (-not ($InStaging -or $InHarness)) { $Missing += $Tool.Spec }
}

$RealManifest = Join-Path $Staging 'package.json'
$HiddenManifest = Join-Path $Staging 'package.json.install-tools'
Move-Item -Force -LiteralPath $RealManifest -Destination $HiddenManifest
try {
  if ($Missing.Count -gt 0) {
    Write-Host "Installing build tools (not provided by the harness checkout): $($Missing -join ', ')"
    @{ name = "$PluginPackage-build-tools"; version = '0.0.0'; private = $true } |
      ConvertTo-Json | Set-Content -LiteralPath $RealManifest -Encoding Ascii
    Push-Location $Staging
    try {
      & npm install --no-save --ignore-scripts --no-audit --no-fund --no-package-lock @Missing
      if ($LASTEXITCODE -ne 0) { throw "npm install failed (exit code $LASTEXITCODE)." }
    } finally {
      Pop-Location
    }
  } else {
    Write-Host 'Build tools: all provided by the harness checkout, nothing to download.'
  }
} finally {
  Move-Item -Force -LiteralPath $HiddenManifest -Destination $RealManifest
}

# --- 3. Build lib/ from the staged sources ------------------------------------------
Write-Host ''
Write-Host 'Building (node scripts/build.mjs)...'
Push-Location $Staging
try {
  & node scripts/build.mjs
  if ($LASTEXITCODE -ne 0) { throw "build failed (exit code $LASTEXITCODE)." }
} finally {
  Pop-Location
}
foreach ($Built in @('lib/index.js', 'lib/client.js', 'lib/browser/runtime.js',
                     'lib/tool-browser/index.js', 'lib/startpage.js',
                     'browser-extension/constants.mjs', 'native-host/install.mjs',
                     'desktop-bridge/install.mjs', 'cordis.patch.yml')) {
  if (-not (Test-Path (Join-Path $Staging ($Built -replace '/', '\')))) {
    throw "Build output missing: $Built"
  }
}

# --- 4. Consumer manifest (same rewrite the author's pack.mjs does) ------------------
Write-Host 'Rewriting package.json into the consumer form (publish exports, real peer ranges)...'
Push-Location $Staging
try {
  & node -e "const { pathToFileURL } = require('url'); const fs = require('fs'); const pkg = process.argv[1]; import(pathToFileURL(process.argv[2]).href).then(m => { const manifest = JSON.parse(fs.readFileSync(pkg, 'utf8')); const { manifest: staged, rewrittenPeers } = m.stagePublishManifest(manifest); fs.writeFileSync(pkg, JSON.stringify(staged, null, 2) + '\n'); console.log('consumer manifest written; peers rewritten: ' + rewrittenPeers); }).catch(e => { console.error(e); process.exit(1); })" "$RealManifest" (Join-Path $Staging 'scripts\publish-manifest.mjs')
  if ($LASTEXITCODE -ne 0) { throw "staging the consumer manifest failed (exit code $LASTEXITCODE)." }
} finally {
  Pop-Location
}

# --- 5. Smart update check -----------------------------------------------------------
# What does the profile currently reference for this package?
$OldArtifact = $null
$RowPresent = $false
if (Test-Path -LiteralPath $ProfileManifestPath) {
  try {
    $OldDep = (Get-Content $ProfileManifestPath -Raw | ConvertFrom-Json).dependencies.($PluginPackage)
  } catch {
    $OldDep = $null
  }
  $RowPresent = -not [string]::IsNullOrEmpty($OldDep)
  if ($OldDep -match '^file:(.+\.tgz)$') {
    $OldArtifact = [System.IO.Path]::GetFullPath($Matches[1])
  }
}

# A referenced-but-missing tarball would break the add's dependency resolution:
# clear the stale bundle first (official CLI, no manual edits). The row's
# Plugins-page settings die with that remove; the re-add restores defaults.
if ($RowPresent -and $null -ne $OldArtifact -and -not (Test-Path -LiteralPath $OldArtifact)) {
  Write-Host "The profile references a missing tarball ($([System.IO.Path]::GetFileName($OldArtifact))); clearing the stale bundle first."
  Write-Host 'This reset reverts the plugin''s settings on the Plugins page.' -ForegroundColor Yellow
  Push-Location $Harness
  try {
    & pnpm dsh plugin --profile $Profile remove $PluginPackage
    if ($LASTEXITCODE -ne 0) {
      Write-Host "dsh plugin remove reported exit code $LASTEXITCODE (continuing)." -ForegroundColor Yellow
    }
  } finally {
    Pop-Location
  }
  $RowPresent = $false
  $OldArtifact = $null
}

# Up-to-date path: the installed copy is byte-identical to the fresh build, so
# pnpm is left alone - its file: spec would not re-materialize anyway, and the
# plugin's settings survive untouched.
if ($RowPresent -and (Test-Path -LiteralPath $InstalledDir)) {
  Write-Host 'Comparing the fresh build with the installed profile copy...'
  $StagingSignature = Get-ContentSignature -Root $Staging
  $InstalledSignature = Get-ContentSignature -Root $InstalledDir
  if (Test-SignatureEqual -Left $StagingSignature -Right $InstalledSignature) {
    Write-Host ''
    Write-Host "$PluginPackage is already up to date - the installed copy matches this build." -ForegroundColor Green
    Write-Host "  profile copy : $InstalledDir (unchanged)"
    Write-Host "  artifact     : $OldArtifact (referenced by the profile manifest)"
    Write-Host 'No reinstall was needed; the plugin settings were kept.'
    Write-Host 'Edit the sources in this folder and run install.bat again to ship changes.'
    exit 0
  }
  Write-Host 'The installed copy differs from the fresh build - updating it.'
}

# --- 6. Pack and install via the harness's own plugin manager -------------------------
# Pointwise pre-clean of the same-named artifact left by an earlier run: one
# exact path, recreated by the pack below before the add resolves dependencies.
if (Test-Path -LiteralPath $ArtifactPath) {
  Remove-Item -Force -LiteralPath $ArtifactPath
  Write-Host "Removed the stale same-version artifact: $ArtifactName"
}
New-Item -ItemType Directory -Force -Path $ArtifactsDir | Out-Null

Write-Host "Packing: npm pack -> $ArtifactsDir"
Push-Location $Staging
try {
  & npm pack --pack-destination $ArtifactsDir
  if ($LASTEXITCODE -ne 0) { throw "npm pack failed (exit code $LASTEXITCODE)." }
} finally {
  Pop-Location
}
if (-not (Test-Path -LiteralPath $ArtifactPath)) { throw "npm pack produced no $ArtifactName." }
Write-Host "Packed the bundle: $ArtifactPath"

# pnpm does not re-materialize a package whose file: spec is unchanged, so an
# existing bundle is removed first; that also resets the Plugins-page settings,
# which the re-add restores to defaults. A fresh install skips this.
if ($RowPresent) {
  Write-Host ''
  Write-Host "Refreshing the bundle: pnpm dsh plugin --profile $Profile remove $PluginPackage"
  Write-Host 'This reset reverts the plugin''s settings on the Plugins page.' -ForegroundColor Yellow
  Push-Location $Harness
  try {
    & pnpm dsh plugin --profile $Profile remove $PluginPackage
    if ($LASTEXITCODE -ne 0) {
      Write-Host "dsh plugin remove reported exit code $LASTEXITCODE (continuing)." -ForegroundColor Yellow
    }
  } finally {
    Pop-Location
  }
}

Write-Host ''
Write-Host "Installing: pnpm dsh plugin --profile $Profile add `"$ArtifactPath`""
Push-Location $Harness
try {
  & pnpm dsh plugin --profile $Profile add $ArtifactPath
  if ($LASTEXITCODE -ne 0) {
    throw "dsh plugin add failed (exit code $LASTEXITCODE)."
  }
} finally {
  Pop-Location
}

# --- 7. Pointwise cleanup of superseded artifacts -------------------------------------
# The add succeeded and the manifest points at the current artifact, which
# STAYS. Everything superseded goes one exact path at a time: this package's
# other tarballs in .artifacts (each by its own literal FullName, never a
# wildcard delete).
$KeptArtifact = [System.IO.Path]::GetFullPath($ArtifactPath)
foreach ($Stale in @(Get-ChildItem -LiteralPath $ArtifactsDir -Filter '*.tgz' -File)) {
  if ($Stale.Name -like ($PluginPackage + '-*.tgz') -and $Stale.FullName -ne $KeptArtifact) {
    Remove-Item -Force -LiteralPath $Stale.FullName
    Write-Host "Removed the superseded artifact: $($Stale.FullName)"
  }
}
Write-Host "Kept the referenced artifact: $KeptArtifact"

Write-Host ''
Write-Host "$PluginPackage installed as a profile bundle (local build $ArtifactName)." -ForegroundColor Green
Write-Host "  master folder : $PluginDir (re-run install.ps1 after editing the sources to update)"
Write-Host "  profile copy  : $DshHome\profiles\$Profile\node_modules\$PluginPackage"
Write-Host "  artifact      : $KeptArtifact (referenced by the profile manifest; kept)"
Write-Host ''
Write-Host 'Restart "dsh web" (or "pnpm dsh web") if the harness was running.'
Write-Host 'To uninstall, run uninstall.bat next to this script.'
