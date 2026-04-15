# SPDX-License-Identifier: GPL-3.0-or-later
# Deploy HoloMARI.js to the Flamenco Manager scripts directory.
# Persists last-used settings in cfg.json (beside this script) for non-interactive reruns.
# Optional: -ScriptsPath <absolute> deploy target (skips API inference and scripts prompt). Use with deploy_to_flamenco.bat --path ...

param(
    [Parameter(Mandatory = $true)]
    [string] $ScriptRoot,
    [Parameter(Mandatory = $false)]
    [string] $ScriptsPath = '',
    [switch] $SkipSsdp,
    [switch] $Interactive
)
# -Interactive: always prompt for URL and scripts dir (still updates cfg.json at end).
# Without -Interactive: use cfg.json first, then SSDP (unless skipSsdp), then prompts only if needed.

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
        managerUrl    = ''
        scriptsDir    = ''
        skipSsdp      = $false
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

function Normalize-ManagerUrl([string] $s) {
    $s = $s.Trim()
    if ([string]::IsNullOrWhiteSpace($s)) { return $null }
    if ($s -notmatch '^\w+://') { $s = 'http://' + $s }
    return $s.TrimEnd('/')
}

function Test-FlamencoManager([string] $baseUrl) {
    try {
        $v = Invoke-RestMethod -Uri "$baseUrl/api/v3/version" -TimeoutSec 5 -Headers @{ Accept = 'application/json' }
        return ($null -ne $v -and ($v.name -match '(?i)flamenco'))
    }
    catch {
        return $false
    }
}

# Flamenco maps filename stem to job type id with underscores -> hyphens (e.g. holo_mari.js -> holo-mari).
function Get-JobTypeIdFromScriptPath([string] $scriptPath) {
    $stem = [System.IO.Path]::GetFileNameWithoutExtension($scriptPath)
    return $stem -replace '_', '-'
}

# Returns: Ok, Names (string[]), MatchExact, MatchIgnoreCase, Error
function Get-ManagerJobTypesStatus([string] $baseUrl, [string] $expectedJobTypeName) {
    try {
        $typesR = Invoke-RestMethod -Uri "$baseUrl/api/v3/jobs/types" -TimeoutSec 15 -Headers @{ Accept = 'application/json' }
        $names = @($typesR.job_types | ForEach-Object { $_.name })
        $exact = $false
        $ign = $false
        foreach ($n in $names) {
            if ($n -ceq $expectedJobTypeName) { $exact = $true }
            if ($n -ieq $expectedJobTypeName) { $ign = $true }
        }
        return [pscustomobject]@{
            Ok               = $true
            Names            = $names
            MatchExact       = $exact
            MatchIgnoreCase  = $ign
            Error            = $null
        }
    }
    catch {
        return [pscustomobject]@{
            Ok               = $false
            Names            = @()
            MatchExact       = $false
            MatchIgnoreCase  = $false
            Error            = $_.Exception.Message
        }
    }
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

function Discover-ManagerViaSsdp {
    Write-Host 'SSDP: probing for Flamenco Manager (5s window)...'
    $udp = $null
    try {
        $udp = New-Object System.Net.Sockets.UdpClient(0)
        $udp.Client.ReceiveTimeout = 4000
        $msearch =
        "M-SEARCH * HTTP/1.1`r`n" +
        "HOST: 239.255.255.250:1900`r`n" +
        "MAN: `"ssdp:discover`"`r`n" +
        "ST: ssdp:all`r`n" +
        "MX: 2`r`n`r`n"
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($msearch)
        $mcast = New-Object System.Net.IPEndPoint ([System.Net.IPAddress]::Parse('239.255.255.250'), 1900)
        [void] $udp.Send($bytes, $bytes.Length, $mcast)

        $deadline = (Get-Date).AddSeconds(5)
        $tried = @{}
        while ((Get-Date) -lt $deadline) {
            try {
                $remote = New-Object System.Net.IPEndPoint ([System.Net.IPAddress]::Any, 0)
                $buf = $udp.Receive([ref]$remote)
            }
            catch [System.Net.Sockets.SocketException] {
                break
            }
            $text = [System.Text.Encoding]::UTF8.GetString($buf)
            if ($text -notmatch '(?im)^LOCATION:\s*(\S+)') { continue }
            $loc = $matches[1].Trim()
            $uri = $null
            try { $uri = [Uri]$loc } catch { continue }
            $base = "$($uri.Scheme)://$($uri.Authority)"
            if ($tried.ContainsKey($base)) { continue }
            $tried[$base] = $true
            if (Test-FlamencoManager $base) {
                Write-Host "SSDP: found Flamenco Manager at $base"
                return $base
            }
            $hostOnly = $uri.Host
            foreach ($port in @($uri.Port, 8080, 80)) {
                if ($port -le 0) { continue }
                $alt = "http://${hostOnly}:${port}"
                if ($tried.ContainsKey($alt)) { continue }
                $tried[$alt] = $true
                if (Test-FlamencoManager $alt) {
                    Write-Host "SSDP: found Flamenco Manager at $alt"
                    return $alt
                }
            }
        }
    }
    finally {
        if ($null -ne $udp) { $udp.Close() }
    }
    Write-Host 'SSDP: no Flamenco Manager detected.'
    return $null
}

function Get-ScriptsPathCandidates([string] $storagePath) {
    $list = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($storagePath)) { return $list }
    $p = $storagePath
    for ($i = 0; $i -lt 8; $i++) {
        $parent = Split-Path -Path $p -Parent
        if ([string]::IsNullOrEmpty($parent)) { break }
        $cand = Join-Path $parent 'scripts'
        if ($list -notcontains $cand) { $list.Add($cand) }
        $p = $parent
    }
    return $list
}

# Flamenco loads job-type .js from ./scripts next to the manager executable (see
# internal/manager/job_compilers/file_loader.go: findOnDiskScriptsNextTo).
# The REST API does not expose the executable path. When database (YAML "database")
# is an absolute path to the sqlite file, it is often in the same directory as
# flamenco-manager.exe; scripts = that directory + "\scripts".
function Get-ScriptsDirFromDatabaseConfig([object] $ApiConfig) {
    if ($null -eq $ApiConfig) { return $null }
    $db = $ApiConfig.database
    if ([string]::IsNullOrWhiteSpace([string]$db)) { return $null }
    $dbPath = [string]$db.Trim()
    if ($dbPath.StartsWith('file:', [StringComparison]::OrdinalIgnoreCase)) {
        try {
            $u = [Uri]$dbPath
            $dbPath = $u.LocalPath
        }
        catch {
            return $null
        }
    }
    if (-not [System.IO.Path]::IsPathRooted($dbPath)) {
        return $null
    }
    try {
        $dbPath = [System.IO.Path]::GetFullPath($dbPath)
    }
    catch {
        return $null
    }
    $exeDir = Split-Path -Path $dbPath -Parent
    if ([string]::IsNullOrWhiteSpace($exeDir)) { return $null }
    return [System.IO.Path]::GetFullPath((Join-Path $exeDir 'scripts'))
}

function Resolve-ScriptsDirFromManager([string] $baseUrl) {
    $apiCfg = $null
    try {
        $apiCfg = Invoke-RestMethod -Uri "$baseUrl/api/v3/configuration/file" -TimeoutSec 10 -Headers @{ Accept = 'application/json' }
    }
    catch {
        Write-Host "Warning: could not GET /api/v3/configuration/file: $_"
        return $null
    }
    if ($null -eq $apiCfg) { return $null }

    $fromDb = Get-ScriptsDirFromDatabaseConfig $apiCfg
    if ($null -ne $fromDb) {
        Write-Host "Inferred scripts dir from database path (next to sqlite / typical exe dir): $fromDb"
        if (Test-Path -LiteralPath $fromDb -PathType Container) {
            Write-Host 'Resolved scripts directory (existing).'
            return $fromDb
        }
        Write-Host 'That scripts directory does not exist yet; will still use it as the deploy target.'
        return $fromDb
    }

    $dbRaw = [string]$apiCfg.database
    if (-not [string]::IsNullOrWhiteSpace($dbRaw)) {
        Write-Host 'Could not infer scripts dir from database (relative or non-file DSN). Prefer an absolute path to flamenco-manager.sqlite beside the executable.'
    }

    # Relative local_manager_storage_path yields candidates like ".\scripts" (cwd = this tool's folder) — wrong.
    $storageRaw = $apiCfg.local_manager_storage_path
    $storageTrim = if ($null -ne $storageRaw) { [string]$storageRaw.Trim() } else { '' }

    if ([string]::IsNullOrWhiteSpace($storageTrim) -or -not [System.IO.Path]::IsPathRooted($storageTrim)) {
        Write-Host 'local_manager_storage_path is missing or not an absolute path; cannot infer scripts dir from storage. You will be prompted for the full path to Flamenco''s scripts folder.'
        return $null
    }

    $storage = [System.IO.Path]::GetFullPath($storageTrim)
    foreach ($cand in (Get-ScriptsPathCandidates $storage)) {
        if (-not [System.IO.Path]::IsPathRooted($cand)) { continue }
        if (Test-Path -LiteralPath $cand -PathType Container) {
            Write-Host "Resolved scripts directory from storage path heuristics (existing): $cand"
            return $cand
        }
    }
    foreach ($cand in (Get-ScriptsPathCandidates $storage)) {
        if (-not [System.IO.Path]::IsPathRooted($cand)) { continue }
        Write-Host "Using inferred scripts directory from storage path (may not exist yet): $cand"
        return $cand
    }
    return $null
}

# --- main ---

$cfg = Get-DeployCfg $cfgPath
if ($SkipSsdp) { $cfg.skipSsdp = $true }

$managerUrl = $null

if ($Interactive) {
    Write-Host 'Interactive mode: prompts for URL and scripts dir; cfg.json is still updated at the end.'
}
elseif (-not [string]::IsNullOrWhiteSpace($cfg.managerUrl)) {
    $cand = Normalize-ManagerUrl $cfg.managerUrl
    if ($null -ne $cand) {
        Write-Host "Trying saved manager URL from cfg.json: $cand"
        if ((Test-FlamencoManager $cand)) {
            $managerUrl = $cand
            Write-Host 'Using saved manager URL (no prompt).'
        }
        else {
            Write-Warning 'Saved manager URL did not respond (is Flamenco running?).'
        }
    }
}

if ([string]::IsNullOrWhiteSpace($managerUrl) -and (-not $cfg.skipSsdp) -and (-not $Interactive)) {
    $managerUrl = Discover-ManagerViaSsdp
}

if ([string]::IsNullOrWhiteSpace($managerUrl) -and (-not $Interactive) -and (-not [string]::IsNullOrWhiteSpace($cfg.managerUrl))) {
    $cand = Normalize-ManagerUrl $cfg.managerUrl
    if ($null -ne $cand) {
        Write-Host "Falling back to saved URL without version check: $cand"
        $managerUrl = $cand
    }
}

if ([string]::IsNullOrWhiteSpace($managerUrl)) {
    do {
        $line = Read-Host 'Enter Flamenco Manager base URL (e.g. http://localhost:8080 or localhost:8080)'
        $managerUrl = Normalize-ManagerUrl $line
        if ($null -eq $managerUrl) {
            Write-Host 'Empty input; try again.'
        }
    } while ($null -eq $managerUrl)
    if (-not (Test-FlamencoManager $managerUrl)) {
        Write-Warning "Could not confirm Flamenco at $managerUrl (GET /api/v3/version). Continuing anyway."
    }
}

$managerUrl = Normalize-ManagerUrl $managerUrl
$cfg.managerUrl = $managerUrl
Write-Host "Manager URL: $managerUrl"

$scriptsDir = $null
if (-not [string]::IsNullOrWhiteSpace($ScriptsPath)) {
    $scriptsDir = $ScriptsPath.Trim().Trim('"').TrimEnd([char[]]@('\', '/'))
    if (-not [System.IO.Path]::IsPathRooted($scriptsDir)) {
        Write-Error "-ScriptsPath must be an absolute path (e.g. R:\Flamenco\software\Flamenco\scripts). Got: $ScriptsPath"
    }
    Write-Host "Using scripts directory from -ScriptsPath: $scriptsDir"
}
elseif (-not $Interactive) {
    $scriptsDir = Resolve-ScriptsDirFromManager $managerUrl
}

if ([string]::IsNullOrWhiteSpace($scriptsDir) -and (-not $Interactive) -and (-not [string]::IsNullOrWhiteSpace($cfg.scriptsDir))) {
    $sd = $cfg.scriptsDir.Trim().Trim('"')
    if ([System.IO.Path]::IsPathRooted($sd)) {
        Write-Host "Using saved scripts directory from cfg.json: $sd"
        $scriptsDir = $sd
    }
    else {
        Write-Warning "Ignoring saved cfg.json scriptsDir (relative path is unsafe): $sd"
    }
}

if ([string]::IsNullOrWhiteSpace($scriptsDir)) {
    do {
        $scriptsDir = Read-Host "Enter Flamenco scripts directory (folder with job-type .js files). Example: F:\software\Flamenco\scripts"
        $scriptsDir = $scriptsDir.Trim('"')
        if ([string]::IsNullOrWhiteSpace($scriptsDir)) {
            Write-Host 'Empty input; try again.'
        }
    } while ([string]::IsNullOrWhiteSpace($scriptsDir))
}

$cfg.scriptsDir = $scriptsDir

if (-not (Test-Path -LiteralPath $scriptsDir -PathType Container)) {
    if ((-not $Interactive) -and (-not [string]::IsNullOrWhiteSpace($cfg.scriptsDir)) -and ($scriptsDir -eq $cfg.scriptsDir.Trim().Trim('"'))) {
        Write-Host "Creating scripts directory (from saved cfg): $scriptsDir"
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
$jt = Get-ManagerJobTypesStatus $managerUrl $jobTypeId
if (-not $jt.Ok) {
    Write-Warning "Could not verify job types (GET $managerUrl/api/v3/jobs/types): $($jt.Error)"
}
elseif ($jt.MatchExact) {
    Write-Host "Verified: job type '$jobTypeId' is listed (GET /api/v3/jobs/types). Per https://flamenco.blender.org/third-party-jobs/ : restart Flamenco Manager after installing scripts, then in Blender use Refresh from Manager."
}
elseif ($jt.MatchIgnoreCase) {
    Write-Warning "A job type matches '$jobTypeId' only by different casing. Flamenco job type ids are case-sensitive; rename the file stem to match exactly (manager reports: $($jt.Names -join ', '))."
}
else {
    $have = if ($jt.Names.Count) { $jt.Names -join ', ' } else { '(none)' }
    Write-Warning @"
Job type '$jobTypeId' is not in GET /api/v3/jobs/types. The manager currently reports: $have

Per https://flamenco.blender.org/third-party-jobs/ : the .js file must sit in the scripts directory next to flamenco-manager.exe on the machine that runs the manager, then restart the manager and use Refresh from Manager in Blender.

If the list above never includes your type, check that host's manager log for: failed to compile script / unable to determine job type settings (jobType=$jobTypeId).
"@
}

Write-DeployRunLog "manager=$managerUrl dest=$dest jobTypeId=$jobTypeId ok=$($jt.Ok) match=$($jt.MatchExact) names=$($jt.Names -join '|')"

Save-DeployCfg -Cfg $cfg -Path $cfgPath
