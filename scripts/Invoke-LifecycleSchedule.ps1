#Requires -Version 7.5
[CmdletBinding(SupportsShouldProcess, ConfirmImpact='High')]
param(
    [Parameter(Mandatory)][guid]$TenantId,
    [string]$SchedulePath = './state/schedules.json',
    [string]$FixturePath,
    [string]$AsOfUtc,
    [switch]$Apply,
    [switch]$AllowScheduledReturn
)
$ErrorActionPreference = 'Stop'
Import-Module "$PSScriptRoot/EntraLifecycle.psm1" -Force
if ($Apply -and ($FixturePath -or $AsOfUtc)) { throw 'Fixture and custom-time execution are plan-only.' }
if (-not (Test-Path -LiteralPath $SchedulePath)) { throw 'Schedule file not found.' }
$now = if ($AsOfUtc) { Get-UtcDate $AsOfUtc } else { [datetimeoffset]::UtcNow }
$fixture = if ($FixturePath) { @(Get-Content -LiteralPath $FixturePath -Raw | ConvertFrom-Json -AsHashtable -DateKind String) } else { $null }
$context = if (-not $FixturePath) { Assert-LabContext -TenantId $TenantId } else { $null }
$lock = if ($Apply -and -not $WhatIfPreference) { Enter-LifecycleLock $SchedulePath } else { $null }
try {
    $records = @(Read-LifecycleRecords $SchedulePath)
    if (@($records | Where-Object { [guid]$_['TenantId'] -ne $TenantId }).Count) { throw 'Schedule contains a different tenant. Refusing mixed-tenant execution.' }
    $open = @($records | Where-Object { $_['State'] -notin @('Completed','Expired','AlreadyDisabled') })
    if (@($open | Group-Object { $_['ObjectId'] } | Where-Object Count -gt 1).Count) { throw 'Multiple active schedules target one object.' }
    foreach ($record in $open) {
        $id = [guid]$record['ObjectId']
        try {
            if ($FixturePath) {
                $matches = @($fixture | Where-Object { $_['id'] -eq $id.ToString() })
                if ($matches.Count -ne 1) { throw 'Fixture object missing or ambiguous.' }
                $user = $matches[0]
            } else { $user = Get-LabUser -TenantId $TenantId -ObjectId $id }
            Assert-LabTarget -User $user -ObjectId $id -ExpectedUpn $record['ExpectedUpn'] -SignedInAccount $(if ($context) { $context.Account } else { '' })
            $decision = Get-ScheduleDecision -Record $record -User $user -Now $now -AllowScheduledReturn:$AllowScheduledReturn
            $result = 'Plan'
            if ($Apply -and $decision -in @('DisableConsultant','DisableForLeave','EnableAfterLeave','MarkAlreadyDisabled')) {
                if ($PSCmdlet.ShouldProcess($record['ExpectedUpn'],$decision)) {
                    if ($decision -eq 'MarkAlreadyDisabled') {
                        $record['State'] = 'AlreadyDisabled'
                    } else {
                        $enable = $decision -eq 'EnableAfterLeave'
                        # Write intent before Graph change. A crash/uncertain response requires manual reconciliation.
                        $record['State'] = if ($enable) { 'EnableInProgress' } else { 'DisableInProgress' }
                        Write-LifecycleRecords $SchedulePath $records
                        $null = Invoke-LabGraph -TenantId $TenantId -Method PATCH -Uri "/v1.0/users/$id" -Body @{ accountEnabled=$enable }
                        $record['State'] = switch ($decision) {
                            'DisableConsultant' { 'Expired' }
                            'DisableForLeave' { 'DisabledByWorkflow' }
                            'EnableAfterLeave' { 'Completed' }
                        }
                    }
                    Write-LifecycleRecords $SchedulePath $records
                    $result = 'Applied'
                } else { $result = 'NotApplied' }
            }
            [pscustomobject]@{ ScheduleId=$record['ScheduleId']; ObjectId=$id; Decision=$decision; State=$record['State']; Result=$result; CheckedAtUtc=$now.ToString('o') }
        } catch {
            # Do not continue mutating other users after an uncertain change or failed guard.
            throw "Schedule $($record['ScheduleId']) stopped: target check, Graph operation or persistence failed. Review local state and tenant before retrying."
        }
    }
} finally { if ($lock) { $lock.Dispose() } }
