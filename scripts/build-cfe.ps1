#Requires -Version 5.1
<#
.SYNOPSIS
  Build extension .cfe from XML src via ibcmd (UUID slot → import → save → delete).

.NOTES
  Env (CFE_* preferred, TPK_* aliases): CFE_REPO_ROOT, CFE_SRC, CFE_OUT, CFE_SA_PWD,
  CFE_V8VERSION, CFE_DB_*, CFE_IB_*, CFE_IBCMD
#>
[CmdletBinding()]
param(
    [string]$RepoRoot,
    [string]$Src,
    [string]$Out,
    [string]$V8Version,
    [string]$IbUser,
    [string]$IbPwd,
    [string]$Dbms,
    [string]$DbServer,
    [string]$DbName,
    [string]$DbUser,
    [string]$SaPwd,
    [string]$IbcmdPath,
    [string]$ExtName,
    [switch]$SkipKill,
    [switch]$SkipOrderCheck,
    [switch]$WarnOnlyOrder
)

$ErrorActionPreference = "Stop"

function Import-DotEnv([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    Get-Content -LiteralPath $Path -Encoding UTF8 | ForEach-Object {
        $line = $_.Trim()
        if (-not $line -or $line.StartsWith("#")) { return }
        $i = $line.IndexOf("=")
        if ($i -lt 1) { return }
        Set-Item -Path ("Env:" + $line.Substring(0, $i).Trim()) -Value $line.Substring($i + 1).Trim()
    }
}
function Pick([string]$ParamValue, [string[]]$EnvNames, [string]$Default) {
    if ($ParamValue) { return $ParamValue }
    foreach ($n in $EnvNames) {
        $envVal = [Environment]::GetEnvironmentVariable($n)
        if ($null -ne $envVal -and $envVal -ne "") { return $envVal }
    }
    return $Default
}

if (-not $RepoRoot) {
    $RepoRoot = Pick "" @("CFE_REPO_ROOT", "TPK_REPO_ROOT") ""
}
if (-not $RepoRoot) {
    throw "Set -RepoRoot or CFE_REPO_ROOT (path to project with src/ and .dev.env)"
}
$RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).Path
Import-DotEnv (Join-Path $RepoRoot ".dev.env")

$DefaultUser = ([string][char]0x0410) + [char]0x0434 + [char]0x043C + [char]0x0438 +
    [char]0x043D + [char]0x0438 + [char]0x0441 + [char]0x0442 + [char]0x0440 +
    [char]0x0430 + [char]0x0442 + [char]0x043E + [char]0x0440
$DefaultExt = Pick $ExtName @("CFE_EXT_NAME", "TPK_EXT_NAME") (
    ([string][char]0x0430) + [char]0x043B + "_" +
    [char]0x0410 + [char]0x0434 + [char]0x0430 + [char]0x043F +
    [char]0x0442 + [char]0x0430 + [char]0x0446 + [char]0x0438 + [char]0x044F
)

$Src      = Pick $Src @("CFE_SRC", "TPK_SRC") (Join-Path $RepoRoot "src")
$Out      = Pick $Out @("CFE_OUT", "TPK_CFE_OUT") (Join-Path $RepoRoot ($DefaultExt + ".cfe"))
$Ver      = Pick $V8Version @("CFE_V8VERSION", "TPK_V8VERSION") "8.3.27.2074"
$IbUser   = Pick $IbUser @("CFE_IB_USER", "TPK_IB_USER") $DefaultUser
if (-not $PSBoundParameters.ContainsKey("IbPwd")) {
    $IbPwd = Pick "" @("CFE_IB_PWD", "TPK_IB_PWD") ""
}
$IbPwd    = [string]$IbPwd
$Dbms     = Pick $Dbms @("CFE_DBMS", "TPK_DBMS") "MSSQLServer"
$DbServer = Pick $DbServer @("CFE_DB_SERVER", "TPK_DB_SERVER") "localhost"
$DbName   = Pick $DbName @("CFE_DB_NAME", "TPK_DB_NAME") "tpk_dev"
$DbUser   = Pick $DbUser @("CFE_DB_USER", "TPK_DB_USER") "sa"
$SaPwd    = Pick $SaPwd @("CFE_SA_PWD", "TPK_SA_PWD") ""
$Ibcmd    = Pick $IbcmdPath @("CFE_IBCMD", "TPK_IBCMD") "C:\Program Files\1cv8\$Ver\bin\ibcmd.exe"

if (-not $SaPwd) { throw "Need -SaPwd or CFE_SA_PWD / TPK_SA_PWD in .dev.env" }
$cfgXml = Join-Path $Src "Configuration.xml"
if (-not (Test-Path -LiteralPath $cfgXml)) { throw "No Configuration.xml in src: $Src" }
if (-not (Test-Path -LiteralPath $Ibcmd)) { throw "ibcmd not found: $Ibcmd" }

if (-not $SkipOrderCheck) {
    Write-Host "=== ChildObjects order ==="
    $assert = Join-Path $PSScriptRoot "assert-childobjects-order.ps1"
    $assertArgs = @{ ConfigXml = $cfgXml }
    if ($WarnOnlyOrder) { $assertArgs.WarnOnly = $true }
    & $assert @assertArgs
    if (-not $WarnOnlyOrder -and $LASTEXITCODE -ne 0) {
        throw "ChildObjects order broken; override: -SkipOrderCheck / -WarnOnlyOrder"
    }
}

if (-not $SkipKill) {
    Write-Host "=== kill hung 1cv8/oscript ==="
    Get-Process 1cv8*, oscript* -ErrorAction SilentlyContinue |
        Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
}

$ibBase = @(
    "--dbms=$Dbms", "--db-server=$DbServer", "--db-name=$DbName",
    "--db-user=$DbUser", "--db-pwd=$SaPwd",
    "--user=$IbUser", "--password=$IbPwd"
)

$stamp = [guid]::NewGuid().ToString("N").Substring(0, 8)
$work = Join-Path "C:\Temp" ("cfe_build_" + $stamp)
$srcBuild = Join-Path $work "src"
$cfeTmp = Join-Path $work "ext.cfe"
New-Item -ItemType Directory -Path $srcBuild -Force | Out-Null

Write-Host "=== stage src -> $srcBuild ==="
& robocopy $Src $srcBuild /E /NFL /NDL /NJH /NJS /nc /ns /np | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy failed: $LASTEXITCODE" }

$ext = "a" + [guid]::NewGuid().ToString("N").Substring(0, 31)
Write-Host "=== create temp extension $ext ==="
& $Ibcmd infobase config extension create @ibBase --name=$ext --name-prefix=tmp 2>&1 | Out-Host
if ($LASTEXITCODE -ne 0) { throw "ibcmd extension create failed: $LASTEXITCODE" }

try {
    Write-Host "=== import XML from src ==="
    & $Ibcmd infobase config import @ibBase --extension=$ext $srcBuild 2>&1 | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "ibcmd config import failed: $LASTEXITCODE" }

    Write-Host "=== save cfe ==="
    if (Test-Path -LiteralPath $cfeTmp) { Remove-Item -LiteralPath $cfeTmp -Force }
    & $Ibcmd infobase config save @ibBase --extension=$ext $cfeTmp 2>&1 | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "ibcmd config save failed: $LASTEXITCODE" }
    if (-not (Test-Path -LiteralPath $cfeTmp)) { throw "CFE not created: $cfeTmp" }

    $outDir = Split-Path -Parent $Out
    if ($outDir -and -not (Test-Path -LiteralPath $outDir)) {
        New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    }
    Copy-Item -LiteralPath $cfeTmp -Destination $Out -Force
    $cfe = Get-Item -LiteralPath $Out
    Write-Host ("CFE OK: {0} ({1} bytes)" -f $cfe.FullName, $cfe.Length)
}
finally {
    Write-Host "=== delete UUID leftovers ==="
    $listOut = & $Ibcmd infobase config extension list @ibBase 2>&1 | Out-String
    $names = [regex]::Matches($listOut, 'name\s*:\s*"([^"]+)"') | ForEach-Object { $_.Groups[1].Value }
    foreach ($name in @($names | Where-Object { $_ -match '^a[a-fA-F0-9]{31}$' -or $_ -match '^[a-fA-F0-9]{32}$' })) {
        Write-Host "delete $name"
        & $Ibcmd infobase config extension delete --name=$name @ibBase 2>&1 | Out-Host
    }
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "=== final list ==="
& $Ibcmd infobase config extension list @ibBase 2>&1 | Out-Host
Write-Host "DONE"
