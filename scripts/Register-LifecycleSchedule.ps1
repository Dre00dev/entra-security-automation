#Requires -Version 7.5
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][ValidateSet('Consultant','Leave')][string]$Kind,
    [Parameter(Mandatory)][guid]$TenantId,
    [Parameter(Mandatory)][guid]$ObjectId,
    [Parameter(Mandatory)][string]$ExpectedUpn,
    [string]$StartUtc,
    [Parameter(Mandatory)][string]$EndUtc,
    [switch]$ApproveScheduledReturn,
    [string]$SchedulePath = './state/schedules.json',
    [switch]$Apply
)
$ErrorActionPreference = 'Stop'
Import-Module "$PSScriptRoot/EntraLifecycle.psm1" -Force
$record = New-LifecycleRecord -Kind $Kind -TenantId $TenantId -ObjectId $ObjectId -ExpectedUpn $ExpectedUpn -StartUtc $StartUtc -EndUtc $EndUtc -ApproveScheduledReturn:$ApproveScheduledReturn
if (-not $Apply) { [pscustomobject]$record; return }
$context = Assert-LabContext -TenantId $TenantId
$user = Get-LabUser -TenantId $TenantId -ObjectId $ObjectId
Assert-LabTarget -User $user -ObjectId $ObjectId -ExpectedUpn $ExpectedUpn -SignedInAccount $context.Account
if ($PSCmdlet.ShouldProcess($SchedulePath,"Register $Kind schedule for $ExpectedUpn")) {
    Add-LifecycleRecord -Path $SchedulePath -Record $record
    [pscustomobject]$record
}
