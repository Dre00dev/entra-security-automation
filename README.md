# Entra Security Automation

**PowerShell and Microsoft Graph | Identity lifecycle administration and security hygiene**

[![Offline PowerShell validation](https://github.com/Dre00dev/entra-security-automation/actions/workflows/ci.yml/badge.svg)](https://github.com/Dre00dev/entra-security-automation/actions/workflows/ci.yml)

A lab-focused reconstruction of identity administration workflows: create or disable cloud-only users, expire temporary consultant accounts, schedule leave-of-absence access changes, and identify accounts requiring inactivity or external-access review.

The goal is to reduce repetitive identity-administration work while preserving explicit approvals, tenant scoping, accountable state transitions and safe defaults.

> **Project status:** Lab implementation with synthetic fixtures and offline tests. No production tenant data is included. Live Microsoft Graph operations and unattended scheduling have not been validated in this repository. Do not run against an employer tenant.

## Workflows

| Workflow | Behavior |
| --- | --- |
| User provisioning | Creates a disabled, cloud-only lab member with a securely prompted temporary password and forced password change |
| Account state | Enables/disables an explicitly identified lab user; refuses mismatched, synchronized, guest and signed-in targets |
| Account removal | Separate, explicitly approved soft-delete operation; refuses enabled users |
| Consultant lifecycle | Creates a disabled temporary member and registers its UTC expiration; due accounts are disabled, never automatically deleted |
| Leave of absence (LOA) | Plans disable at approved leave start and return at the approved end; records whether the workflow disabled the account |
| Stale account report | Read-only Graph report based on actual successful sign-in timestamps, distinct missing-data and disabled states, and guest review flags |

## Architecture

```mermaid
flowchart TD
    A["Operator: account command or approved schedule"] --> G["Tenant / user object / lab UPN guard"]
    G --> P["Plan and review"]
    P -->|Explicit apply| W["Microsoft Graph v1.0"]
    S["Local schedule ledger and UTC dates"] --> D["Lifecycle decision engine"]
    D --> P
    W --> L["Record lifecycle result"]
    L --> S
    F["Graph user list or synthetic JSON"] --> R["Read-only inactivity classifier"]
    R --> C["CSV review report"]
```

## Security design

- **Plan first:** Mutations require `-Apply` and support PowerShell `-WhatIf` / `-Confirm`. Removal additionally requires `-ApproveRemoval`.
- **Identity guard:** Live writes require the explicitly connected, delegated Global-cloud tenant, immutable object ID, expected `lab-...` UPN in its default-style domain, cloud-only member type and an ordinary lab account. The signed-in account cannot be a target. The prefix check is not a privileged-role detector; the operator must use dedicated unprivileged test accounts.
- **Consultant expiration:** Disables access on the next run after expiry rather than destroying data automatically. Account removal is a separate action after review.
- **Leave state tracking:** Only accounts actually disabled by the workflow qualify for its return policy. A user already disabled at leave start is not re-enabled by this workflow. Missed leave windows and uncertain mutations require review.
- **Return approval:** Re-enabling is gated by both the schedule's recorded approval and `-AllowScheduledReturn`. Use automatic return solely in an isolated lab; in production, verify security holds and HR authorization first.
- **No stored credentials:** Interactive delegated Graph authentication and a temporary password prompt. State and reports are excluded from Git. No password, token, tenant data or real identifiers are included.
- **No implied remediation:** Stale-account reporting is read-only. Missing activity does not prove inactivity; guest accounts require a separate access review.

## Repository layout

| Path | Purpose |
| --- | --- |
| `scripts/EntraLifecycle.psm1` | Shared Graph guard, date parsing, state machine, stale classification, local ledger and pagination |
| `scripts/Invoke-LabAccount.ps1` | Create, CreateConsultant, Disable, Enable and Remove commands |
| `scripts/Register-LifecycleSchedule.ps1` | Register an approved consultant expiry or LOA schedule for an existing lab account |
| `scripts/Invoke-LifecycleSchedule.ps1` | Evaluate due schedules and optionally apply explicitly approved enable/disable operations |
| `scripts/Get-StaleAccountReport.ps1` | Read-only inactivity and guest review CSV |
| `samples/` | Clearly synthetic accounts and schedule data |
| `tests/Run-Tests.ps1` | Offline assertions (no credentials or live Graph required) |
| `.github/workflows/ci.yml` | PowerShell parsing and offline scenario checks |

## Try it without a tenant

PowerShell **7.5+** is required. Clone this repository, open PowerShell in its root and run:

```powershell
./tests/Run-Tests.ps1

# Synthetic expiry / LOA decisions at a fixed reference time; never writes to Graph.
./scripts/Invoke-LifecycleSchedule.ps1 `
  -TenantId '99999999-9999-4999-8999-999999999999' `
  -SchedulePath ./samples/schedules.json `
  -FixturePath ./samples/users.json `
  -AsOfUtc '2026-12-19T20:00:00Z'

# Synthetic stale-account assessment.
./scripts/Get-StaleAccountReport.ps1 `
  -FixturePath ./samples/users.json `
  -AsOfUtc '2026-12-19T20:00:00Z' -InactiveDays 90 `
  -ReportPath ./reports/synthetic-review.csv
```

Expected fixture decisions (not live actions):

| Scenario | Decision |
| --- | --- |
| Consultant past approved expiry | DisableConsultant |
| Employee within approved leave window | DisableForLeave |
| Employee whose approved leave ended, currently disabled by workflow | ReviewReturn (default) |
| Last successful sign-in older than 90 days | StaleReview |
| Guest without successful sign-in data | UnknownActivity; GuestReview = true |

## Use in a personal Entra test tenant

Install `Microsoft.Graph.Authentication` from PowerShell Gallery. Connect using only the delegated Graph scopes required by the specific workflow, with an appropriate Entra directory role and consent. Replace all illustrative tenant, object IDs and UPNs with dedicated lab-only values. Read [LAB_GUIDE.md](LAB_GUIDE.md) for commands, prerequisites, operational limitations, scheduling instructions and permission references.

Use a separate test tenant, never your work account. This repository does not provision resources, grant app permissions, register schedulers or connect to an organization automatically.

## Validation and limitations

**Verified on December 19, 2026:** GitHub Actions parsed all PowerShell files and passed 33 offline assertions (no live Graph calls). [Validation evidence](VALIDATION.md) · [CI job log](https://github.com/Dre00dev/entra-security-automation/actions/runs/50566758822/job/156029305174).

The offline test suite exercises decisions, guard conditions, plan-only execution, record persistence, CSV reporting, and rejection of an attempted mutation in fixture mode. CI runs against synthetic data only. It does not verify Graph permissions, licensing, Conditional Access, actual directory mutations, token/session revocation, production authorization, or an unattended scheduler.

An account-disabled flag does not revoke all existing sessions immediately. The toolkit does not revoke tokens, remove assigned licenses, manage mailbox retention, grant/revoke application assignments, or permanently delete users. Actual lifecycle controls need a broader offboarding or HR-driven process. The state file is local, not tamper-proof, and has no independent approvals service; restrict its permissions and review interrupted states before retrying.

Scheduled processing must be invoked by an operator or an explicitly configured scheduler. A delegated interactive Graph context cannot be assumed to persist unattended. Auto-return cannot distinguish a new security hold applied while a user is already disabled.

## License

MIT. Uses Microsoft Graph SDK authentication and Microsoft Graph v1.0 endpoints; no Microsoft affiliation or endorsement. Source code is an original lab reconstruction based on the workflow requirements and public Microsoft API documentation.
