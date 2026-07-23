#Requires -Version 5.1
<#
.SYNOPSIS
  Dump extension ал_Адаптация from tpk_dev to a folder (optional loadrepo first).

.DESCRIPTION
  Passes IB + ConfigurationRepository credentials so Designer does not show login/storage dialogs.
  Prefer vrunner decompileext (same stack as working loadrepo).

.EXAMPLE
  .\dump-ext-from-storage.ps1 -TargetDir "_ext_dump_proof"
.EXAMPLE
  .\dump-ext-from-storage.ps1 -LoadFromStorage -ReplaceSrc
#>
[CmdletBinding()]
param(
    [string]$TargetDir,
    [switch]$LoadFromStorage,
    [switch]$ReplaceSrc,
    [switch]$SkipKill,
    [switch]$UseDesignerDirect,
    [string]$GitBranch = "from-storage",
    [string]$V8Version,
    [string]$IbConnection,
    [string]$IbUser,
    [string]$IbPwd,
    [string]$StoragePath,
    [string]$StorageUser,
    [string]$StoragePwd
)

$ErrorActionPreference = "Stop"

function Import-DotEnv([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    Get-Content -LiteralPath $Path -Encoding UTF8 | ForEach-Object {
        $line = $_.Trim()
        if (-not $line -or $line.StartsWith("#")) { return }
        $i = $line.IndexOf("=")
        if ($i -lt 1) { return }
        Set-Item -Path ("Env:" + $line.Substring(0, $i).Trim()) -Value $line.Substring($i + 1)
    }
}
function EnvOr([string]$Name, [string]$Default) {
    $v = [Environment]::GetEnvironmentVariable($Name)
    if ($null -ne $v -and $v -ne "") { return $v }
    return $Default
}

$RepoRoot = EnvOr "CFE_REPO_ROOT" (EnvOr "TPK_REPO_ROOT" "")
if (-not $RepoRoot) {
    throw "Set CFE_REPO_ROOT (or TPK_REPO_ROOT) to the extension project root"
}
$RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).Path
Import-DotEnv (Join-Path $RepoRoot ".dev.env")

$DefaultExt = ([string][char]0x0430) + [char]0x043B + "_" +
    [char]0x0410 + [char]0x0434 + [char]0x0430 + [char]0x043F +
    [char]0x0442 + [char]0x0430 + [char]0x0446 + [char]0x0438 + [char]0x044F
$ExtensionName = EnvOr "CFE_EXT_NAME" (EnvOr "TPK_EXT_NAME" $DefaultExt)
$DefaultUser = ([string][char]0x0410) + [char]0x0434 + [char]0x043C + [char]0x0438 +
    [char]0x043D + [char]0x0438 + [char]0x0441 + [char]0x0442 + [char]0x0440 +
    [char]0x0430 + [char]0x0442 + [char]0x043E + [char]0x0440

$Ver  = if ($V8Version) { $V8Version } else { EnvOr "CFE_V8VERSION" (EnvOr "TPK_V8VERSION" "8.3.27.2074") }
$Conn = if ($IbConnection) { $IbConnection } else { EnvOr "CFE_IB_CONNECTION" (EnvOr "TPK_IB_CONNECTION" "/Slocalhost\tpk_dev") }
$IbUser = if ($PSBoundParameters.ContainsKey("IbUser") -and $IbUser) { $IbUser } else { EnvOr "CFE_IB_USER" (EnvOr "TPK_IB_USER" $DefaultUser) }
if (-not $PSBoundParameters.ContainsKey("IbPwd")) { $IbPwd = EnvOr "CFE_IB_PWD" (EnvOr "TPK_IB_PWD" "") }
$StoragePath = if ($PSBoundParameters.ContainsKey("StoragePath") -and $StoragePath) { $StoragePath } else { EnvOr "CFE_STORAGE_PATH" (EnvOr "TPK_STORAGE_PATH" "") }
$StorageUser = if ($PSBoundParameters.ContainsKey("StorageUser") -and $StorageUser) { $StorageUser } else { EnvOr "CFE_STORAGE_USER" (EnvOr "TPK_STORAGE_USER" "") }
if (-not $PSBoundParameters.ContainsKey("StoragePwd")) { $StoragePwd = EnvOr "CFE_STORAGE_PWD" (EnvOr "TPK_STORAGE_PWD" "") }

if ($ReplaceSrc) {
    $TargetDir = Join-Path $RepoRoot "src"
} elseif (-not $TargetDir) {
    $TargetDir = Join-Path $RepoRoot "_ext_dump"
}
if (-not [System.IO.Path]::IsPathRooted($TargetDir)) {
    $TargetDir = Join-Path $RepoRoot $TargetDir
}

$writingIntoSrc = ($TargetDir -eq (Join-Path $RepoRoot "src")) -or $ReplaceSrc
if ($writingIntoSrc -and $GitBranch) {
    Push-Location $RepoRoot
    try {
        $cur = (git branch --show-current).Trim()
        Write-Host ("=== git: current={0} required={1} ===" -f $cur, $GitBranch)
        if ($cur -ne $GitBranch) {
            git rev-parse --verify $GitBranch 2>$null | Out-Null
            if ($LASTEXITCODE -ne 0) { throw ("Branch '{0}' missing" -f $GitBranch) }
            git checkout $GitBranch
            if ($LASTEXITCODE -ne 0) { throw ("git checkout {0} failed" -f $GitBranch) }
        }
    } finally { Pop-Location }
}

if (-not $SkipKill) {
    Write-Host "=== kill hung 1cv8/oscript ==="
    Get-Process 1cv8*, oscript* -ErrorAction SilentlyContinue |
        Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
}

if ($LoadFromStorage) {
    if (-not $StoragePath -or -not $StorageUser) {
        throw "Need TPK_STORAGE_PATH/USER for -LoadFromStorage"
    }
    if (-not (Get-Command vrunner -ErrorAction SilentlyContinue)) { throw "vrunner missing" }
    Write-Host "=== loadrepo ==="
    & vrunner.bat loadrepo `
        "--storage-name=$StoragePath" `
        "--storage-user=$StorageUser" `
        "--storage-pwd=$StoragePwd" `
        "--extension=$ExtensionName" `
        "--ibconnection=$Conn" `
        "--db-user=$IbUser" `
        "--db-pwd=$IbPwd" `
        "--v8version=$Ver"
    if ($LASTEXITCODE -ne 0) { throw ("loadrepo exit {0}" -f $LASTEXITCODE) }
}

# Always attach storage when known: extension is in хранилище; without it Designer asks dialogs.
$repoAdditional = ""
if ($StoragePath -and $StorageUser) {
    $repoAdditional = '/ConfigurationRepositoryF "{0}" /ConfigurationRepositoryN "{1}" /ConfigurationRepositoryP "{2}"' -f `
        $StoragePath, $StorageUser, $StoragePwd
    Write-Host "=== storage auth attached ==="
} else {
    Write-Host "WARN: no TPK_STORAGE_* - Designer may show storage login dialog"
}

# Dump under %TEMP% (no spaces). Paths like "...\TPK OIL\..." break Designer
# with "cannot find temporary file / path" errors.
$stamp = [guid]::NewGuid().ToString("N").Substring(0, 8)
$dumpTemp = Join-Path $env:TEMP ("tpk_ext_dump_" + $stamp)
$logFile  = Join-Path $env:TEMP ("tpk_ext_dump_" + $stamp + ".log")
New-Item -ItemType Directory -Path $dumpTemp -Force | Out-Null
if (Test-Path -LiteralPath $logFile) { Remove-Item -LiteralPath $logFile -Force }
Write-Host ("dump temp (no spaces)={0}" -f $dumpTemp)

$sw = [System.Diagnostics.Stopwatch]::StartNew()

if (-not $UseDesignerDirect -and (Get-Command vrunner -ErrorAction SilentlyContinue)) {
    Write-Host "=== vrunner decompileext ==="
    Write-Host ("temp={0}" -f $dumpTemp)
    $vrArgs = @(
        "decompileext",
        $ExtensionName,
        $dumpTemp,
        "--ibconnection=$Conn",
        "--db-user=$IbUser",
        "--db-pwd=$IbPwd",
        "--v8version=$Ver"
    )
    if ($repoAdditional) {
        $vrArgs += "--additional=$repoAdditional"
    }
    & vrunner.bat @vrArgs
    $code = $LASTEXITCODE
} else {
    Write-Host "=== Designer DumpConfigToFiles -Extension ==="
    if ($Conn -notmatch '^/S(.+)$') { throw ("Need /Sserver\base, got: {0}" -f $Conn) }
    $serverRef = $Matches[1]
    $Exe = "C:\Program Files\1cv8\$Ver\bin\1cv8.exe"
    if (-not (Test-Path -LiteralPath $Exe)) { throw ("1cv8 not found: {0}" -f $Exe) }

    $argList = New-Object System.Collections.Generic.List[string]
    [void]$argList.Add("DESIGNER")
    [void]$argList.Add("/S$serverRef")
    [void]$argList.Add("/N$IbUser")
    [void]$argList.Add("/P$IbPwd")
    [void]$argList.Add("/DisableStartupDialogs")
    [void]$argList.Add("/DisableStartupMessages")
    if ($StoragePath -and $StorageUser) {
        [void]$argList.Add("/ConfigurationRepositoryF")
        [void]$argList.Add($StoragePath)
        [void]$argList.Add("/ConfigurationRepositoryN")
        [void]$argList.Add($StorageUser)
        [void]$argList.Add("/ConfigurationRepositoryP")
        [void]$argList.Add($StoragePwd)
    }
    [void]$argList.Add("/DumpConfigToFiles")
    [void]$argList.Add($dumpTemp)
    [void]$argList.Add("-Extension")
    [void]$argList.Add($ExtensionName)
    [void]$argList.Add("-Format")
    [void]$argList.Add("Hierarchical")
    [void]$argList.Add("/Out")
    [void]$argList.Add($logFile)

    $p = Start-Process -FilePath $Exe -ArgumentList $argList.ToArray() -Wait -PassThru -NoNewWindow
    $code = $p.ExitCode
}

$sw.Stop()
Write-Host ("EXIT={0} sec={1}" -f $code, [int]$sw.Elapsed.TotalSeconds)

if (Test-Path -LiteralPath $logFile) {
    Write-Host "--- log ---"
    Get-Content -LiteralPath $logFile -ErrorAction SilentlyContinue | Select-Object -Last 50
}

$cfg = Join-Path $dumpTemp "Configuration.xml"
if ($code -ne 0 -or -not (Test-Path -LiteralPath $cfg)) {
    throw ("Dump failed. EXIT={0}. Log={1} Temp={2}" -f $code, $logFile, $dumpTemp)
}

$cfgText = Get-Content -LiteralPath $cfg -Raw -Encoding UTF8
if ($cfgText -notmatch [regex]::Escape("<Name>$ExtensionName</Name>")) {
    throw ("Dumped XML is not extension '{0}'. Temp={1}" -f $ExtensionName, $dumpTemp)
}

$n = (Get-ChildItem -LiteralPath $dumpTemp -Recurse -File | Measure-Object).Count
Write-Host ("OK extension dump, files={0}" -f $n)

# Keep a copy of designer log in repo for debugging
$repoLog = Join-Path $RepoRoot "_ext_dump.log"
if (Test-Path -LiteralPath $logFile) {
    Copy-Item -LiteralPath $logFile -Destination $repoLog -Force
}

# Sync into target in-place (no src_bak_* rename).
# Still dump via %TEMP% first: path "TPK OIL" with spaces breaks Designer.
Get-Process bsl-indexer*, code-index* -ErrorAction SilentlyContinue |
    Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 1
if (-not (Test-Path -LiteralPath $TargetDir)) {
    New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
}
$ci = Join-Path $TargetDir ".code-index"
if (Test-Path -LiteralPath $ci) {
    Remove-Item -LiteralPath $ci -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ("sync temp -> {0}" -f $TargetDir)
# Clear target contents, then move dump files in
Get-ChildItem -LiteralPath $TargetDir -Force | Remove-Item -Recurse -Force
Get-ChildItem -LiteralPath $dumpTemp -Force | Move-Item -Destination $TargetDir
Remove-Item -LiteralPath $dumpTemp -Recurse -Force -ErrorAction SilentlyContinue

Write-Host ("DONE -> {0} ({1} files, {2}s)" -f $TargetDir, $n, [int]$sw.Elapsed.TotalSeconds)
