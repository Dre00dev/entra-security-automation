# Lab guide — identity lifecycle and stale account review

**Safety:** Use an isolated personal Microsoft Entra test tenant with dedicated, ordinary cloud-only `lab-` member accounts. Never use an admin, emergency-access, synced, production or employer account for these exercises. All values below are placeholders or clearly synthetic. Nothing here creates an app registration or grants permissions on its own.

## Prerequisites and scopes

PowerShell 7.5+ and the Graph authentication module:

```powershell
Install-Module Microsoft.Graph.Authentication -Scope CurrentUser
```

Use delegated auth with an appropriate directory role. Grant/consent to only the specific scopes needed in your test tenant. They do not replace directory roles, and protected administrators have additional requirements. Scope examples based on Microsoft Graph v1.0 documentation:

| Task | Delegated scope examples |
| --- | --- |
| Read or register an existing account | User.Read.All |
| Create cloud-only member / consultant; separately approved delete | User.ReadWrite.All |
| Enable/disable; run lifecycle schedules | User.EnableDisableAccount.All + User.Read.All |
| Read successful-sign-in activity | User.Read.All + AuditLog.Read.All; Entra ID P1/P2 required for signInActivity details |

Disconnect before switching workflows or tenants. Do not use app-only credentials for this interactive lab.

```powershell
$tenant = [guid]'YOUR-LAB-TENANT-GUID'
Connect-MgGraph -TenantId $tenant -Scopes 'User.ReadWrite.All' -ContextScope Process
```

The sample scripts never authenticate silently. A mismatching tenant, auth type or environment is refused.

## 1 — Basic identity lifecycle

In the lab, pick a unique unused username; the domain must be your lab tenant's default onmicrosoft.com domain.

```powershell
$upn = 'lab-example@YOUR-LAB.onmicrosoft.com'

# Dry run (no Graph calls).
./scripts/Invoke-LabAccount.ps1 -Action Create -TenantId $tenant -ExpectedUpn $upn -DisplayName 'Lab User'

# Deliberate test operation: interactively approve and enter a temporary password.
./scripts/Invoke-LabAccount.ps1 -Action Create -TenantId $tenant -ExpectedUpn $upn -DisplayName 'Lab User' -Apply
```

Capture the returned object ID; the account starts disabled. Connect with the state-change scopes for the next command. Replace the placeholder GUID with the exact created object's ID. After verifying the correct lab object and no security hold, you can plan/apply `Enable` or `Disable`:

```powershell
Disconnect-MgGraph
Connect-MgGraph -TenantId $tenant -Scopes 'User.EnableDisableAccount.All','User.Read.All' -ContextScope Process
$id = [guid]'CREATED-LAB-USER-GUID'
./scripts/Invoke-LabAccount.ps1 -Action Disable -TenantId $tenant -ObjectId $id -ExpectedUpn $upn
./scripts/Invoke-LabAccount.ps1 -Action Disable -TenantId $tenant -ObjectId $id -ExpectedUpn $upn -Apply
```

For soft deletion, reconnect using `User.ReadWrite.All`, review the disabled account, retention and business requirements first. The default is plan only. No hard-delete operation is provided.

```powershell
./scripts/Invoke-LabAccount.ps1 -Action Remove -TenantId $tenant -ObjectId $id -ExpectedUpn $upn
# Optional, explicit soft delete of a disposable disabled LAB object only:
./scripts/Invoke-LabAccount.ps1 -Action Remove -TenantId $tenant -ObjectId $id -ExpectedUpn $upn -Apply -ApproveRemoval
```

## 2 — Temporary consultant account

This implementation provisions a temporary **cloud-only member**, not a B2B invitation. Guest invitation and expiration are potential separate enhancements. Connect with creation scope and choose an explicitly approved future UTC expiry.

```powershell
$consultant = 'lab-consultant@YOUR-LAB.onmicrosoft.com'
$expiry = '2027-02-01T22:00:00Z'
./scripts/Invoke-LabAccount.ps1 -Action CreateConsultant -TenantId $tenant -ExpectedUpn $consultant -DisplayName 'Lab Consultant' -ExpiryUtc $expiry
# Add -Apply only in the lab after verifying the target and date.
```

Upon successful application, the account is initially disabled and the script registers its object ID and expiry in `state/schedules.json`. Review the result, then separately enable the consultant with the appropriate scope. Alternatively, register expiry for an existing lab member via `Register-LifecycleSchedule.ps1 -Kind Consultant`.

At expiry the scheduler plans DisableConsultant. It marks a successfully disabled account Expired. If it is already disabled it records AlreadyDisabled. Any later deletion remains a separate, deliberate operation.

## 3 — Leave of absence or extended PTO

Use the exact object ID, verified UPN and approved UTC start/return dates. This demo does not store medical or leave reasons.

```powershell
Disconnect-MgGraph
Connect-MgGraph -TenantId $tenant -Scopes 'User.Read.All' -ContextScope Process
./scripts/Register-LifecycleSchedule.ps1 -Kind Leave -TenantId $tenant -ObjectId $id -ExpectedUpn $upn `
  -StartUtc '2027-01-12T14:00:00Z' -EndUtc '2027-01-26T14:00:00Z'
# Register the schedule only after review, by adding -Apply.
```

For isolated lab auto-return experiments, the operator can also specify `-ApproveScheduledReturn` when registering. Without that flag the record cannot automatically return, even if the processor is passed `-AllowScheduledReturn`. A separately reviewed `Enable` action remains possible, followed by manual ledger reconciliation.

Connect using the state-change scopes and plan due work:

```powershell
Disconnect-MgGraph
Connect-MgGraph -TenantId $tenant -Scopes 'User.EnableDisableAccount.All','User.Read.All' -ContextScope Process
./scripts/Invoke-LifecycleSchedule.ps1 -TenantId $tenant

# Apply a reviewed due operation with interactive confirmation.
./scripts/Invoke-LifecycleSchedule.ps1 -TenantId $tenant -Apply

# In a disposable lab ONLY, if per-schedule return approval exists and no new hold is present:
./scripts/Invoke-LifecycleSchedule.ps1 -TenantId $tenant -Apply -AllowScheduledReturn
```

### Repeated processing and scheduling

A processor evaluates the current UTC time each run; it is not itself an always-running service. Start/end dates are inclusive at the boundary: leave disable occurs at or after start and before end; return review or approved enable occurs on or after end. A daily or hourly scheduled runner can evaluate due work, so timing depends on the execution interval and availability.

For initial practice run it manually or schedule only a dry-run command, then review output. Windows Task Scheduler or Azure Automation could be a future implementation. An unattended write workflow needs a separately reviewed workload identity, appropriate application permissions/role, protected state, clear HR and security-hold approvals, monitoring, evidence retention and a recovery process. No such scheduler or application identity is deployed here. Do not store a user password or token to avoid interactive login.

### State transitions

- Pending → DisableInProgress → Expired (consultant) or DisabledByWorkflow (leave).
- Pending → AlreadyDisabled when a due user is already disabled: return is never automated.
- DisabledByWorkflow → EnableInProgress → Completed after explicit return approval.
- Any interrupted in-progress state → ManualReview (the script does not retry an uncertain mutation). A missed leave window is flagged without disabling the returning user.
- A repeated run skips completed, expired and already-disabled records.
- An externally re-enabled account enters manual review; the script does not re-disable it.

The ledger is local JSON; use a single host, restrict file access and maintain backups. It uses an exclusive local lock and same-directory replacement to reduce overlapping execution risks. It is not transactional with Graph; reconcile any uncertain changes in the tenant before modifying ledger state. Never publish a real ledger.

## 4 — Stale account and guest review

```powershell
Disconnect-MgGraph
Connect-MgGraph -TenantId $tenant -Scopes 'User.Read.All','AuditLog.Read.All' -ContextScope Process
./scripts/Get-StaleAccountReport.ps1 -TenantId $tenant -InactiveDays 90 -ReportPath ./reports/stale-review.csv
```

The script follows Graph pagination and compares `lastSuccessfulSignInDateTime` against a configurable UTC cut-off. It labels unavailable or invalid activity UnknownActivity rather than declaring inactivity. Disabled accounts are identified separately, and GuestReview is a separate boolean. This is a review aid, never an automated disable or delete decision; exclude known service and emergency accounts from any real remediation.

A Graph permission/licensing failure stops the operation rather than producing a misleading partial CSV. License-related missing values can still appear as unknown, and last sign-in data may be delayed or incomplete. Never assume sign-in data is exhaustive. Neither device state nor application usage is inferred.

## Microsoft documentation

- [Graph create user](https://learn.microsoft.com/en-us/graph/api/user-post-users?view=graph-rest-1.0)
- [Graph update user / accountEnabled scopes](https://learn.microsoft.com/en-us/graph/api/user-update?view=graph-rest-1.0)
- [Graph delete user](https://learn.microsoft.com/en-us/graph/api/user-delete?view=graph-rest-1.0)
- [Graph list users, pagination and sign-in activity](https://learn.microsoft.com/en-us/graph/api/user-list?view=graph-rest-1.0)
- [signInActivity resource](https://learn.microsoft.com/en-us/graph/api/resources/signinactivity?view=graph-rest-1.0)
- [Manage inactive users](https://learn.microsoft.com/en-us/entra/identity/monitoring-health/howto-manage-inactive-user-accounts)
- [Microsoft Graph PowerShell authentication](https://learn.microsoft.com/en-us/powershell/microsoftgraph/authentication-commands)

