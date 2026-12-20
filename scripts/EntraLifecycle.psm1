#Requires -Version 7.5
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-UtcDate {
    param([Parameter(Mandatory)][string]$Value)
    if ($Value -notmatch 'T\d{2}:\d{2}:\d{2}Z$') {
        throw "Use an explicit UTC timestamp, e.g. 2027-02-01T14:00:00Z."
    }
    return [datetimeoffset]::ParseExact($Value, 'yyyy-MM-ddTHH:mm:ssZ',
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::AssumeUniversal).ToUniversalTime()
}

function Assert-LabUpn {
    param([Parameter(Mandatory)][string]$Upn)
    # Limit this project to lab-prefixed cloud users in a tenant's default domain.
    if ($Upn -notmatch '^lab-[a-z0-9][a-z0-9._-]*@[a-z0-9][a-z0-9-]*\.onmicrosoft\.com$') {
        throw 'Target must use a lab- prefixed UPN in an onmicrosoft.com domain.'
    }
}

function Assert-LabContext {
    param([Parameter(Mandatory)][guid]$TenantId)
    $context = Get-MgContext
    if (-not $context -or [guid]$context.TenantId -ne $TenantId -or
        $context.AuthType -ne 'Delegated' -or $context.Environment -ne 'Global') {
        throw 'Connect to the explicitly selected personal lab tenant using delegated Microsoft Graph authentication (Global cloud).'
    }
    return $context
}

function Invoke-LabGraph {
    param([Parameter(Mandatory)][guid]$TenantId,
          [Parameter(Mandatory)][ValidateSet('GET','POST','PATCH','DELETE')][string]$Method,
          [Parameter(Mandatory)][string]$Uri,
          [hashtable]$Body)
    $null = Assert-LabContext -TenantId $TenantId
    if ($Uri.StartsWith('/v1.0/', [StringComparison]::Ordinal)) {
        $Uri = 'https://graph.microsoft.com' + $Uri
    }
    $parsed = [uri]$Uri
    if (-not $parsed.IsAbsoluteUri -or $parsed.Scheme -ne 'https' -or
        $parsed.Host -ne 'graph.microsoft.com' -or $parsed.Port -ne 443 -or
        $parsed.UserInfo -or -not $parsed.AbsolutePath.StartsWith('/v1.0/', [StringComparison]::Ordinal)) {
        throw 'Refusing an unexpected Graph endpoint.'
    }
    $arguments = @{ Method = $Method; Uri = $Uri; OutputType = 'Hashtable'; ErrorAction = 'Stop' }
    if ($null -ne $Body) {
        $arguments.Body = ($Body | ConvertTo-Json -Depth 8 -Compress)
        $arguments.ContentType = 'application/json'
    }
    Invoke-MgGraphRequest @arguments
}

function Get-LabUser {
    param([guid]$TenantId,[guid]$ObjectId)
    Invoke-LabGraph -TenantId $TenantId -Method GET -Uri ('/v1.0/users/{0}?$select=id,userPrincipalName,accountEnabled,userType,onPremisesSyncEnabled' -f $ObjectId)
}

function Assert-LabTarget {
    param([Parameter(Mandatory)][System.Collections.IDictionary]$User,
          [Parameter(Mandatory)][guid]$ObjectId,
          [Parameter(Mandatory)][string]$ExpectedUpn,
          [string]$SignedInAccount = '')
    Assert-LabUpn $ExpectedUpn
    if ([guid]$User['id'] -ne $ObjectId -or
        [string]$User['userPrincipalName'] -ine $ExpectedUpn -or
        $User['userType'] -ne 'Member' -or $User['onPremisesSyncEnabled'] -eq $true -or
        $User['accountEnabled'] -isnot [bool] -or
        ($SignedInAccount -and $ExpectedUpn -ieq $SignedInAccount)) {
        throw 'Target identity, type, account state or cloud-only lab guard failed.'
    }
}
function New-LifecycleRecord {
    param([Parameter(Mandatory)][ValidateSet('Consultant','Leave')][string]$Kind,
          [Parameter(Mandatory)][guid]$TenantId,
          [Parameter(Mandatory)][guid]$ObjectId,
          [Parameter(Mandatory)][string]$ExpectedUpn,
          [string]$StartUtc,
          [Parameter(Mandatory)][string]$EndUtc,
          [switch]$ApproveScheduledReturn)
    Assert-LabUpn $ExpectedUpn
    $end = Get-UtcDate $EndUtc
    if ($Kind -eq 'Leave') {
        if (-not $StartUtc) { throw 'Leave requires a start timestamp.' }
        $start = Get-UtcDate $StartUtc
        if ($start -ge $end) { throw 'Start must precede return.' }
    } elseif ($StartUtc -or $ApproveScheduledReturn) { throw 'Consultant records support expiry only.' }
    return [ordered]@{
        ScheduleId = [guid]::NewGuid().ToString()
        TenantId = $TenantId.ToString(); ObjectId = $ObjectId.ToString()
        ExpectedUpn = $ExpectedUpn; Kind = $Kind; StartUtc = $StartUtc
        EndUtc = $EndUtc; State = 'Pending'
        ReturnApproved = [bool]$ApproveScheduledReturn
    }
}

function Get-ScheduleDecision {
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Record,
          [Parameter(Mandatory)][System.Collections.IDictionary]$User,
          [Parameter(Mandatory)][datetimeoffset]$Now,
          [switch]$AllowScheduledReturn)
    Assert-LabTarget -User $User -ObjectId ([guid]$Record['ObjectId']) -ExpectedUpn $Record['ExpectedUpn']
    $end = Get-UtcDate $Record['EndUtc']
    $state = $Record['State']
    $enabled = $User['accountEnabled']
    if ($state -in @('DisableInProgress','EnableInProgress','ReviewRequired')) { return 'ManualReview' }
    if ($state -in @('Completed','Expired','AlreadyDisabled')) { return 'NoAction' }
    if ($Record['Kind'] -eq 'Consultant' -and $state -eq 'Pending') {
        if ($Now -lt $end) { return 'NotDue' }
        if (-not $enabled) { return 'MarkAlreadyDisabled' }
        return 'DisableConsultant'
    }
    if ($Record['Kind'] -eq 'Leave') {
        $start = Get-UtcDate $Record['StartUtc']
        if ($start -ge $end) { throw 'Invalid leave window.' }
        if ($state -eq 'Pending') {
            if ($Now -lt $start) { return 'NotDue' }
            if ($Now -ge $end) { return 'MissedWindow' }
            if (-not $enabled) { return 'MarkAlreadyDisabled' }
            return 'DisableForLeave'
        }
        if ($state -eq 'DisabledByWorkflow') {
            if ($enabled) { return 'ManualReview' }
            if ($Now -lt $end) { return 'NotDue' }
            if ($Record['ReturnApproved'] -eq $true -and $AllowScheduledReturn) { return 'EnableAfterLeave' }
            return 'ReviewReturn'
        }
    }
    throw 'Unknown or inconsistent lifecycle state.'
}

function Get-StaleClassification {
    param([Parameter(Mandatory)][System.Collections.IDictionary]$User,
          [Parameter(Mandatory)][datetimeoffset]$Now,
          [ValidateRange(1,3650)][int]$InactiveDays = 90)
    $activity = $User['signInActivity']
    $last = if ($activity) { $activity['lastSuccessfulSignInDateTime'] } else { $null }
    $parsed = [datetimeoffset]::MinValue
    $valid = $last -and [datetimeoffset]::TryParse([string]$last,[ref]$parsed) -and $parsed -le $Now
    $status = if ($User['accountEnabled'] -eq $false) { 'Disabled' }
        elseif ($User['accountEnabled'] -ne $true) { 'UnknownAccountState' }
        elseif (-not $valid) { 'UnknownActivity' }
        elseif ($parsed -le $Now.AddDays(-$InactiveDays)) { 'StaleReview' }
        else { 'Recent' }
    [pscustomobject]@{
        ObjectId = $User['id']; UserPrincipalName = $User['userPrincipalName']
        UserType = $User['userType']; AccountEnabled = $User['accountEnabled']
        LastSuccessfulSignInUtc = if ($valid) { $parsed.ToUniversalTime().ToString('o') } else { $null }
        DaysSinceSuccessfulSignIn = if ($valid) { [math]::Floor(($Now-$parsed).TotalDays) } else { $null }
        Status = $status; GuestReview = ($User['userType'] -eq 'Guest')
    }
}

function Read-LifecycleRecords {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $raw = Get-Content -LiteralPath $Path -Raw
    if ([string]::IsNullOrWhiteSpace($raw) -or -not $raw.TrimStart().StartsWith('[')) { throw 'Schedule file is not a JSON array.' }
    $raw | ConvertFrom-Json -AsHashtable -DateKind String
}

function Write-LifecycleRecords {
    param([string]$Path,[object[]]$Records)
    $full = [IO.Path]::GetFullPath($Path)
    $parent = [IO.Path]::GetDirectoryName($full)
    $null = [IO.Directory]::CreateDirectory($parent)
    $temp = [IO.Path]::Combine($parent, ([guid]::NewGuid().ToString()+'.tmp'))
    try {
        $json = ConvertTo-Json -InputObject @($Records) -Depth 8
        [IO.File]::WriteAllText($temp,$json,[Text.UTF8Encoding]::new($false))
        [IO.File]::Move($temp,$full,$true)
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}

function Enter-LifecycleLock {
    param([string]$Path)
    $full = [IO.Path]::GetFullPath($Path)
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($full))
    # FileShare.None prevents overlapping local invocations. Keep the lock file.
    [IO.File]::Open($full+'.lock',[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
}

function Add-LifecycleRecord {
    param([string]$Path,[System.Collections.IDictionary]$Record)
    $lock = Enter-LifecycleLock $Path
    try {
        $rows = @(Read-LifecycleRecords $Path)
        if (@($rows | Where-Object {
            $_['TenantId'] -eq $Record['TenantId'] -and $_['ObjectId'] -eq $Record['ObjectId'] -and
            $_['State'] -notin @('Completed','Expired','AlreadyDisabled')
        }).Count) { throw 'An active or unresolved schedule already exists for this object.' }
        Write-LifecycleRecords $Path @($rows + $Record)
    } finally { $lock.Dispose() }
}

function Get-GraphUserPages {
    param([guid]$TenantId)
    $uri = '/v1.0/users?$select=id,userPrincipalName,displayName,userType,accountEnabled,createdDateTime,signInActivity&$top=500'
    $seen = [Collections.Generic.HashSet[string]]::new()
    while ($uri) {
        if (-not $seen.Add($uri)) { throw 'Graph pagination returned a duplicate continuation URL.' }
        $page = Invoke-LabGraph -TenantId $TenantId -Method GET -Uri $uri
        if (-not $page.ContainsKey('value')) { throw 'Unexpected Graph response; report not completed.' }
        foreach ($user in $page['value']) { $user }
        $uri = $page['@odata.nextLink']
    }
}

Export-ModuleMember -Function Get-UtcDate,Assert-LabUpn,Assert-LabContext,Invoke-LabGraph,Get-LabUser,Assert-LabTarget,New-LifecycleRecord,Get-ScheduleDecision,Get-StaleClassification,Read-LifecycleRecords,Write-LifecycleRecords,Enter-LifecycleLock,Add-LifecycleRecord,Get-GraphUserPages
