#Requires -Version 7.5
[CmdletBinding()]
param(
    [guid]$TenantId,
    [string]$FixturePath,
    [string]$AsOfUtc,
    [ValidateRange(1,3650)][int]$InactiveDays=90,
    [string]$ReportPath
)
$ErrorActionPreference = 'Stop'
Import-Module "$PSScriptRoot/EntraLifecycle.psm1" -Force
if (-not $FixturePath -and $TenantId -eq [guid]::Empty) { throw 'Specify a lab TenantId or synthetic FixturePath.' }
if ($AsOfUtc -and -not $FixturePath) { throw 'Custom reference time is only for fixture mode.' }
$now = if ($AsOfUtc) { Get-UtcDate $AsOfUtc } else { [datetimeoffset]::UtcNow }
$users = if ($FixturePath) {
    @(Get-Content -LiteralPath $FixturePath -Raw | ConvertFrom-Json -AsHashtable -DateKind String)
} else {
    @(Get-GraphUserPages -TenantId $TenantId)
}
# Complete all pages and evaluate all users before writing a report.
$rows = @($users | ForEach-Object { Get-StaleClassification -User $_ -Now $now -InactiveDays $InactiveDays })
if ($ReportPath) {
    $full=[IO.Path]::GetFullPath($ReportPath)
    $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($full))
    if ($rows.Count) { $rows | Export-Csv -LiteralPath $full -NoTypeInformation -Encoding UTF8 -NoClobber }
    else { throw 'No records returned; no report was written.' }
}
$rows
