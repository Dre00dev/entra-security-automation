# Validation

**December 19, 2026:** The initial [GitHub Actions job](https://github.com/Dre00dev/entra-security-automation/actions/runs/50566758822/job/156029305174) succeeded. It parsed the PowerShell files and ran 33 passing offline assertions. The environment ran entirely on synthetic fixtures, without a Microsoft Graph connection, credential, tenant or directory change.

## Verified in CI

- Consultant expiration disables rather than deletes; future expiry is not due.
- Leave start, missed leave windows and return gating by both approvals.
- Previously disabled, interrupted or externally re-enabled accounts are not automatically re-enabled.
- Wrong immutable object ID, non-lab UPN/domain, synced account, signed-in account and invalid date windows are refused.
- Stale, recent, disabled, missing/future activity and guest-review classification.
- Local schedule persistence and duplicate active schedule refusal.
- Plan-only fixture runner; attempted live apply with fixtures is rejected.
- Account-removal plan defaults and explicit approval guard.
- Synthetic CSV output for five user records.

These are offline unit and scenario assertions, **not** proof of production security or successful Graph mutations.

## Personal lab verification checklist (future work)

- [ ] Confirm tenant ID and delegated Graph permission/role requirements against a personal test tenant.
- [ ] Create a disposable cloud-only account, verify it starts disabled and record a redacted object ID.
- [ ] Test enable and disable operations in the lab, confirm the directory properties and timestamps independently.
- [ ] Create a disposable consultant and run a controlled short expiry; confirm disabled status and ledger transition.
- [ ] Create a disposable LOA schedule, confirm pre-leave, during-leave and return decisions, and test an already-disabled user.
- [ ] Verify explicitly approved laboratory return; reconcile state if a Graph operation fails or status changes externally.
- [ ] Run the read-only stale-account report where sign-in activity is licensed and available; compare sampled rows to Entra admin center. Do not publish real output.
- [ ] Test the reviewed soft-delete operation only on a disposable disabled lab identity; review recovery separately.
- [ ] Document the runner interval, credential/approval model and handling of failures before any unattended experiment.

No live Graph calls, scope grants, app registrations, credentials, scheduler deployment or actual account changes are claimed as completed by this repository. A live test is distinct from the offline test result.
