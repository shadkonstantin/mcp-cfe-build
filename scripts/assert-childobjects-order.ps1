#Requires -Version 5.1
<#
.SYNOPSIS
  Verify Configuration.xml ChildObjects type-group order (storage dump invariant).

.DESCRIPTION
  Dump from storage keeps metadata types in canonical platform order
  (Language -> Subsystem -> ... -> Task). Within a type, order is whatever the
  dump had (often capture/borrow order - NOT always alphabetical).

  CFE build / agent edits must NOT:
  - move a type group after a later group (e.g. Report after ChartOfAccounts)
  - append a new object at the absolute end of ChildObjects (wrong type block)

  Optional -CheckAlpha warns about non-alphabetical names within a type
  (informational; storage dumps of extensions often are not alpha-sorted).

.EXAMPLE
  .\assert-childobjects-order.ps1 -ConfigXml ".\src\Configuration.xml"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ConfigXml,

    [switch]$CheckAlpha,
    [switch]$WarnOnly
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path -LiteralPath $ConfigXml)) {
    throw "Configuration.xml not found: $ConfigXml"
}

$typeOrder = @(
    "Language", "Subsystem", "StyleItem", "Style",
    "CommonPicture", "SessionParameter", "Role", "CommonTemplate",
    "FilterCriterion", "CommonModule", "CommonAttribute", "ExchangePlan",
    "XDTOPackage", "WebService", "HTTPService", "WSReference",
    "EventSubscription", "ScheduledJob", "SettingsStorage", "FunctionalOption",
    "FunctionalOptionsParameter", "DefinedType", "CommonCommand", "CommandGroup",
    "Constant", "CommonForm", "Catalog", "Document",
    "DocumentNumerator", "Sequence", "DocumentJournal", "Enum",
    "Report", "DataProcessor", "InformationRegister", "AccumulationRegister",
    "ChartOfCharacteristicTypes", "ChartOfAccounts", "AccountingRegister",
    "ChartOfCalculationTypes", "CalculationRegister",
    "BusinessProcess", "Task", "IntegrationService"
)

$doc = New-Object System.Xml.XmlDocument
$doc.PreserveWhitespace = $true
$doc.Load((Resolve-Path -LiteralPath $ConfigXml).Path)

$ns = New-Object System.Xml.XmlNamespaceManager($doc.NameTable)
$ns.AddNamespace("md", "http://v8.1c.ru/8.3/MDClasses")

$childObjects = $doc.SelectSingleNode("//md:Configuration/md:ChildObjects", $ns)
if (-not $childObjects) { throw "No ChildObjects in $ConfigXml" }

$errors = New-Object System.Collections.Generic.List[string]
$warns = New-Object System.Collections.Generic.List[string]
$lastTypeIdx = -1
$prevNameInType = $null
$prevType = $null
$pos = 0

foreach ($child in $childObjects.ChildNodes) {
    if ($child.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
    $pos++
    $typeName = $child.LocalName
    $objName = $child.InnerText
    $typeIdx = $typeOrder.IndexOf($typeName)

    if ($typeIdx -lt 0) {
        $errors.Add(("pos {0}: unknown type {1}.{2}" -f $pos, $typeName, $objName))
        continue
    }

    if ($typeName -ne $prevType) {
        if ($typeIdx -lt $lastTypeIdx) {
            $errors.Add(("pos {0}: type {1} after later group (object={2}) - restore dump order / move into its type block" -f $pos, $typeName, $objName))
        }
        $lastTypeIdx = [Math]::Max($lastTypeIdx, $typeIdx)
        $prevType = $typeName
        $prevNameInType = $objName
    } else {
        if ($CheckAlpha -and [string]::Compare($prevNameInType, $objName, [System.StringComparison]::CurrentCulture) -gt 0) {
            $warns.Add(("pos {0}: {1}.{2} not alpha after {1}.{3}" -f $pos, $typeName, $objName, $prevNameInType))
        }
        $prevNameInType = $objName
    }
}

if ($errors.Count -eq 0 -and $warns.Count -eq 0) {
    Write-Host ("ChildObjects order OK ({0} objects): canonical type groups preserved" -f $pos)
    exit 0
}

if ($warns.Count -gt 0) {
    Write-Host ("ChildObjects alpha WARNINGS ({0}) - dump may use capture order, not alpha:" -f $warns.Count) -ForegroundColor DarkYellow
    foreach ($w in $warns) { Write-Host ("  - {0}" -f $w) -ForegroundColor DarkYellow }
}

if ($errors.Count -eq 0) {
    Write-Host ("ChildObjects type-group order OK ({0} objects)" -f $pos)
    exit 0
}

Write-Host ("ChildObjects order ERRORS ({0}):" -f $errors.Count) -ForegroundColor Yellow
foreach ($e in $errors) { Write-Host ("  - {0}" -f $e) -ForegroundColor Yellow }

if ($WarnOnly) {
    Write-Host "WarnOnly: continuing"
    exit 0
}

Write-Host ""
Write-Host "Fix before CFE build:"
Write-Host "  - Sync src from storage (canonical type-group order)."
Write-Host "  - New objects: insert at end of their type block (never at absolute end of ChildObjects)."
Write-Host "  - Do not move Report/Enum/... after later type groups."
exit 1
