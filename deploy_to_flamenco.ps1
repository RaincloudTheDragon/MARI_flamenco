# SPDX-License-Identifier: GPL-3.0-or-later
# Deploy HoloMARI.js to the Flamenco Manager scripts directory.
# Persists last-used settings in cfg.json (beside this script) for non-interactive reruns.
# Optional: -ScriptsPath <absolute> deploy target (skips prompt). Use with deploy_to_flamenco.bat --path ...

param(
    [Parameter(Mandatory = $true)]
    [string] $ScriptRoot,
    [Parameter(Mandatory = $false)]
    [string] $ScriptsPath = '',
    [switch] $Interactive
)
# -Interactive: always prompt for scripts dir (still updates cfg.json at end).
# Without -Interactive: use cfg.json scriptsDir when present, else prompt.

$ErrorActionPreference = 'Stop'

# Strip stray quotes / slashes (e.g. if -ScriptRoot was passed through a broken CMD quote).
$ScriptRoot = $ScriptRoot.Trim().Trim('"').TrimEnd([char[]]@('\', '/'))

$source = Join-Path $ScriptRoot 'HoloMARI.js'
if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
    Write-Error "Source not found: $source"
}

$cfgPath = Join-Path $ScriptRoot 'cfg.json'

function Write-DeployRunLog([string]$Line) {
    $dir = Join-Path $ScriptRoot 'logs'
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $path = Join-Path $dir 'deploy_to_flamenco.log'
    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    Add-Content -LiteralPath $path -Value "$ts $Line" -Encoding UTF8
}

function Get-DeployCfg([string] $Path) {
    $defaults = [ordered]@{
        scriptsDir    = ''
        autoOverwrite = $false
    }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return [pscustomobject]$defaults
    }
    try {
        $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
        $j = $raw | ConvertFrom-Json
        $out = [ordered]@{}
        foreach ($k in $defaults.Keys) {
            $v = $j.$k
            if ($null -ne $v) { $out[$k] = $v } else { $out[$k] = $defaults[$k] }
        }
        return [pscustomobject]$out
    }
    catch {
        Write-Warning "Could not read $Path : $_ - using defaults."
        return [pscustomobject]$defaults
    }
}

function Save-DeployCfg([pscustomobject] $Cfg, [string] $Path) {
    $json = $Cfg | ConvertTo-Json -Depth 6
    [System.IO.File]::WriteAllText($Path, $json, [System.Text.UTF8Encoding]::new($false))
    Write-Host "Saved settings: $Path"
}

# Flamenco maps filename stem to job type id with underscores -> hyphens (e.g. holo_mari.js -> holo-mari).
function Get-JobTypeIdFromScriptPath([string] $scriptPath) {
    $stem = [System.IO.Path]::GetFileNameWithoutExtension($scriptPath)
    return $stem -replace '_', '-'
}

function Copy-JobScriptUtf8NoBom([string] $from, [string] $to) {
    $bytes = [System.IO.File]::ReadAllBytes($from)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        if ($bytes.Length -eq 3) { $bytes = [byte[]]@() }
        else { $bytes = $bytes[3..($bytes.Length - 1)] }
    }
    $text = [System.Text.Encoding]::UTF8.GetString($bytes)
    $enc = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($to, $text, $enc)
}

# --- main ---

$cfg = Get-DeployCfg $cfgPath

if ($Interactive) {
    Write-Host 'Interactive mode: prompt for scripts dir; cfg.json is still updated at the end.'
}

$resolvedFromCfg = $false
$scriptsDir = $null
if (-not [string]::IsNullOrWhiteSpace($ScriptsPath)) {
    $scriptsDir = $ScriptsPath.Trim().Trim('"').TrimEnd([char[]]@('\', '/'))
    if (-not [System.IO.Path]::IsPathRooted($scriptsDir)) {
        Write-Error "-ScriptsPath must be an absolute path (e.g. R:\Flamenco\software\Flamenco\scripts). Got: $ScriptsPath"
    }
    Write-Host "Using scripts directory from -ScriptsPath: $scriptsDir"
}
elseif (-not $Interactive -and -not [string]::IsNullOrWhiteSpace($cfg.scriptsDir)) {
    $sd = $cfg.scriptsDir.Trim().Trim('"')
    if ([System.IO.Path]::IsPathRooted($sd)) {
        Write-Host "Using saved scripts directory from cfg.json: $sd"
        $scriptsDir = $sd
        $resolvedFromCfg = $true
    }
    else {
        Write-Warning "Ignoring saved cfg.json scriptsDir (relative path is unsafe): $sd"
    }
}

if ([string]::IsNullOrWhiteSpace($scriptsDir)) {
    do {
        $scriptsDir = Read-Host "Enter Flamenco scripts directory (absolute path to the folder with job-type .js files). Example: R:\Flamenco\software\Flamenco\scripts"
        $scriptsDir = $scriptsDir.Trim('"').TrimEnd([char[]]@('\', '/'))
        if ([string]::IsNullOrWhiteSpace($scriptsDir)) {
            Write-Host 'Empty input; try again.'
        }
        elseif (-not [System.IO.Path]::IsPathRooted($scriptsDir)) {
            Write-Host 'Path must be absolute (e.g. R:\... or \\server\share\...).'
            $scriptsDir = $null
        }
    } while ([string]::IsNullOrWhiteSpace($scriptsDir))
}

$cfg.scriptsDir = $scriptsDir

if (-not (Test-Path -LiteralPath $scriptsDir -PathType Container)) {
    if (-not $Interactive -and $resolvedFromCfg) {
        Write-Host "Creating scripts directory (from cfg): $scriptsDir"
        New-Item -ItemType Directory -Path $scriptsDir -Force | Out-Null
    }
    else {
        $create = Read-Host "Directory does not exist: $scriptsDir`nCreate it? [y/N]"
        if ($create -match '^[yY]') {
            New-Item -ItemType Directory -Path $scriptsDir -Force | Out-Null
        }
        else {
            Write-Error 'Aborted.'
        }
    }
}

$dest = Join-Path $scriptsDir 'HoloMARI.js'
$doOverwrite = $cfg.autoOverwrite
if (-not $doOverwrite) {
    if (Test-Path -LiteralPath $dest -PathType Leaf) {
        $ow = Read-Host "Overwrite existing file?`n  $dest`n[y/N]"
        if ($ow -notmatch '^[yY]') {
            Write-Host 'Cancelled.'
            exit 0
        }
        $mem = Read-Host 'Remember: skip overwrite prompt next time? [y/N]'
        if ($mem -match '^[yY]') {
            $cfg.autoOverwrite = $true
        }
    }
}

Copy-JobScriptUtf8NoBom -from $source -to $dest
Write-Host "Deployed (UTF-8, no BOM): $dest"

$jobTypeId = Get-JobTypeIdFromScriptPath $source
Write-Host @"
Next: restart Flamenco Manager on the machine that hosts that folder, then in Blender use Refresh from Manager.
Third-party job types: https://flamenco.blender.org/third-party-jobs/ (job type id from filename stem, hyphenated: $jobTypeId).
"@

Write-DeployRunLog "dest=$dest jobTypeId=$jobTypeId"

Save-DeployCfg -Cfg $cfg -Path $cfgPath
