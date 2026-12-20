#Requires -Version 7.5
[CmdletBinding(SupportsShouldProcess, ConfirmImpact='High')]
param(
    [Parameter(Mandatory)][ValidateSet('Create','CreateConsultant','Disable','Enable','Remove')][string]$Action,
    [Parameter(Mandatory)][guid]$TenantId,
    [Parameter(Mandatory)][string]$ExpectedUpn,
    [guid]$ObjectId,
    [string]$DisplayName,
    [string]$ExpiryUtc,
    [string]$SchedulePath = './state/schedules.json',
    [switch]$Apply,
    [switch]$ApproveRemoval
)
$ErrorActionPreference = 'Stop'
Import-Module "$PSScriptRoot/EntraLifecycle.psm1" -Force
Assert-LabUpn $ExpectedUpn
$creating = $Action -in @('Create','CreateConsultant')
if ($creating -and (-not $DisplayName -or $ObjectId -ne [guid]::Empty)) { throw 'Creation requires a display name and no object ID.' }
if (-not $creating -and $ObjectId -eq [guid]::Empty) { throw 'Existing account operations require an exact object ID.' }
if ($Action -eq 'CreateConsultant') {
    if (-not $ExpiryUtc -or (Get-UtcDate $ExpiryUtc) -le [datetimeoffset]::UtcNow) { throw 'A future UTC consultant expiry is required.' }
} elseif ($ExpiryUtc) { throw 'ExpiryUtc is for CreateConsultant only.' }
if ($Action -eq 'Remove' -and $Apply -and -not $ApproveRemoval) { throw 'Removal requires -ApproveRemoval as well as -Apply.' }
if (-not $Apply) {
    [pscustomobject]@{ Mode='Plan'; Action=$Action; TenantId=$TenantId; ObjectId=$ObjectId; ExpectedUpn=$ExpectedUpn; ExpiryUtc=$ExpiryUtc }
    return
}
$context = Assert-LabContext -TenantId $TenantId
if ($ExpectedUpn -ieq $context.Account) { throw 'Refusing to modify the connected account.' }
if (-not $PSCmdlet.ShouldProcess($ExpectedUpn,"$Action in tenant $TenantId")) { return }
if ($creating) {
    # A new account is disabled until deliberately enabled using this script.
    $secret = Read-Host 'Temporary password (do not reuse; never save in script)' -AsSecureString
    $plaintext = $null
    try {
        $plaintext = [Net.NetworkCredential]::new('', $secret).Password
        $body = @{
            accountEnabled=$false; displayName=$DisplayName
            mailNickname=$ExpectedUpn.Split('@')[0]; userPrincipalName=$ExpectedUpn
            passwordProfile=@{ forceChangePasswordNextSignIn=$true; password=$plaintext }
        }
        $new = Invoke-LabGraph -TenantId $TenantId -Method POST -Uri '/v1.0/users' -Body $body
        $id = [guid]$new['id']
    } catch {
        throw 'Account creation failed or response could not be confirmed. Inspect the lab tenant before retrying; no password or request body is logged by this script.'
    } finally {
        $plaintext = $null; $body = $null; if ($secret) { $secret.Dispose() }
    }
    if ($Action -eq 'CreateConsultant') {
        try {
            $record = New-LifecycleRecord -Kind Consultant -TenantId $TenantId -ObjectId $id -ExpectedUpn $ExpectedUpn -EndUtc $ExpiryUtc
            Add-LifecycleRecord -Path $SchedulePath -Record $record
        } catch { throw "Account $id was created disabled, but schedule registration failed. Reconcile the disabled account and schedule manually." }
    }
    [pscustomobject]@{ Mode='Applied'; Action=$Action; ObjectId=$id; ExpectedUpn=$ExpectedUpn; AccountEnabled=$false }
    return
}
$user = Get-LabUser -TenantId $TenantId -ObjectId $ObjectId
Assert-LabTarget -User $user -ObjectId $ObjectId -ExpectedUpn $ExpectedUpn -SignedInAccount $context.Account
$uri = "/v1.0/users/$ObjectId"
if ($Action -eq 'Remove') {
    if ($user['accountEnabled']) { throw 'Disable and review the account before removal.' }
    $null = Invoke-LabGraph -TenantId $TenantId -Method DELETE -Uri $uri
    [pscustomobject]@{ Mode='Applied'; Action='Remove (soft delete)'; ObjectId=$ObjectId }
} else {
    $enabled = $Action -eq 'Enable'
    if ($user['accountEnabled'] -eq $enabled) { [pscustomobject]@{ Mode='NoChange'; Action=$Action; ObjectId=$ObjectId }; return }
    $null = Invoke-LabGraph -TenantId $TenantId -Method PATCH -Uri $uri -Body @{accountEnabled=$enabled}
    [pscustomobject]@{ Mode='Applied'; Action=$Action; ObjectId=$ObjectId; AccountEnabled=$enabled }
}
