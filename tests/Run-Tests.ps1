#Requires -Version 7.5
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
Import-Module "$root/scripts/EntraLifecycle.psm1" -Force
$script:count=0
function Equal($actual,$expected,[string]$name) {
    if ($actual -ne $expected) { throw "FAIL $name : expected '$expected', got '$actual'" }
    $script:count++; Write-Host "PASS $name"
}
function Throws([scriptblock]$action,[string]$name) {
    $threw=$false
    try { & $action | Out-Null } catch { $threw=$true }
    Equal $threw $true $name
}
$now=Get-UtcDate '2026-12-19T20:00:00Z'
$tenant=[guid]'99999999-9999-4999-8999-999999999999'
$users=@(Get-Content "$root/samples/users.json" -Raw | ConvertFrom-Json -AsHashtable -DateKind String)
$records=@(Read-LifecycleRecords "$root/samples/schedules.json")
Equal $records.Count 3 'Sample schedules parsed'
Equal (Get-ScheduleDecision $records[0] $users[0] $now) 'DisableConsultant' 'Expired consultant is disabled, not deleted'
Equal (Get-ScheduleDecision $records[0] $users[0] (Get-UtcDate '2026-12-17T20:00:00Z')) 'NotDue' 'Future consultant expiry ignored'
Equal (Get-ScheduleDecision $records[1] $users[1] $now) 'DisableForLeave' 'Leave start due'
Equal (Get-ScheduleDecision $records[1] $users[1] (Get-UtcDate '2027-01-06T20:00:00Z')) 'MissedWindow' 'Missed leave window cannot disable returning employee'
Equal (Get-ScheduleDecision $records[2] $users[2] $now) 'ReviewReturn' 'Return defaults to review'
Equal (Get-ScheduleDecision $records[2] $users[2] $now -AllowScheduledReturn) 'EnableAfterLeave' 'Explicitly approved return due'
$records[2]['ReturnApproved']=$false
Equal (Get-ScheduleDecision $records[2] $users[2] $now -AllowScheduledReturn) 'ReviewReturn' 'Global flag alone cannot approve return'
$records[2]['ReturnApproved']=$true
$users[1]['accountEnabled']=$false
Equal (Get-ScheduleDecision $records[1] $users[1] $now) 'MarkAlreadyDisabled' 'Previously disabled user never assumed owned by workflow'
$users[1]['accountEnabled']=$true
$records[1]['State']='DisableInProgress'
Equal (Get-ScheduleDecision $records[1] $users[1] $now) 'ManualReview' 'Interrupted mutation requires reconciliation'
$records[1]['State']='Pending'
$users[2]['accountEnabled']=$true
Equal (Get-ScheduleDecision $records[2] $users[2] $now -AllowScheduledReturn) 'ManualReview' 'Unexpected external enable requires review'
$users[2]['accountEnabled']=$false
Throws { Get-ScheduleDecision $records[0] $users[1] $now } 'Mismatched object ID rejected'
Throws { Assert-LabUpn 'admin@contosolab.onmicrosoft.com' } 'Non-lab target refused'
Throws { Assert-LabUpn 'lab-user@ordinary.example' } 'Non-lab domain refused'
$users[0]['onPremisesSyncEnabled']=$true
Throws { Get-ScheduleDecision $records[0] $users[0] $now } 'Synced account refused'
$users[0]['onPremisesSyncEnabled']=$false
Throws { Assert-LabTarget -User $users[0] -ObjectId ([guid]$users[0]['id']) -ExpectedUpn $users[0]['userPrincipalName'] -SignedInAccount $users[0]['userPrincipalName'] } 'Signed-in target refused'
Throws { Get-UtcDate '2026-12-19' } 'Date without explicit UTC time refused'
Throws { New-LifecycleRecord -Kind Leave -TenantId $tenant -ObjectId ([guid]$users[0]['id']) -ExpectedUpn $users[0]['userPrincipalName'] -StartUtc '2027-01-05T00:00:00Z' -EndUtc '2027-01-04T00:00:00Z' } 'Reversed leave dates refused'
Equal (Get-StaleClassification $users[0] $now).Status 'Recent' 'Recent successful sign-in not stale'
Equal (Get-StaleClassification $users[3] $now).Status 'StaleReview' 'Old successful sign-in flagged'
Equal (Get-StaleClassification $users[2] $now).Status 'Disabled' 'Disabled account separated from stale review'
Equal (Get-StaleClassification $users[4] $now).Status 'UnknownActivity' 'Missing activity never assumed stale'
Equal (Get-StaleClassification $users[4] $now).GuestReview $true 'Guest flagged for separate review'
$users[0]['signInActivity']['lastSuccessfulSignInDateTime']='2027-02-01T00:00:00Z'
Equal (Get-StaleClassification $users[0] $now).Status 'UnknownActivity' 'Future activity not accepted'
$temp=Join-Path ([IO.Path]::GetTempPath()) ('entra-tests-'+[guid]::NewGuid())
try {
    $path=Join-Path $temp 'schedules.json'
    Add-LifecycleRecord $path $records[0]
    Equal (@(Read-LifecycleRecords $path).Count) 1 'Local schedule saved and read'
    Throws { Add-LifecycleRecord $path $records[0] } 'Overlapping active schedule rejected'
    $more = @(& "$root/scripts/Invoke-LifecycleSchedule.ps1" -TenantId $tenant -SchedulePath "$root/samples/schedules.json" -FixturePath "$root/samples/users.json" -AsOfUtc '2026-12-19T20:00:00Z')
    Equal $more.Count 3 'Runner evaluates three synthetic schedules without Graph'
    Equal $more[2].Decision 'ReviewReturn' 'Runner defaults to review-only return'
    Throws { & "$root/scripts/Invoke-LifecycleSchedule.ps1" -TenantId $tenant -SchedulePath "$root/samples/schedules.json" -FixturePath "$root/samples/users.json" -Apply } 'Fixture mode cannot apply'
    $plan=& "$root/scripts/Invoke-LabAccount.ps1" -Action Remove -TenantId $tenant -ObjectId ([guid]$users[0]['id']) -ExpectedUpn $users[0]['userPrincipalName']
    Equal $plan.Mode 'Plan' 'Account removal defaults to plan'
    Throws { & "$root/scripts/Invoke-LabAccount.ps1" -Action Remove -TenantId $tenant -ObjectId ([guid]$users[0]['id']) -ExpectedUpn $users[0]['userPrincipalName'] -Apply } 'Removal requires separate approval'
    $report=@(& "$root/scripts/Get-StaleAccountReport.ps1" -FixturePath "$root/samples/users.json" -AsOfUtc '2026-12-19T20:00:00Z' -ReportPath (Join-Path $temp 'report.csv'))
    Equal $report.Count 5 'Fixture report covers five synthetic users'
    Equal (@(Import-Csv (Join-Path $temp 'report.csv')).Count) 5 'CSV output contains all rows'
} finally { if (Test-Path $temp) { Remove-Item -LiteralPath $temp -Recurse -Force } }
Write-Host "$script:count assertions passed; no live Graph calls."
