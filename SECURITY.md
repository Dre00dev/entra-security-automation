# Security and responsible use

This repository is a personal lab demonstrator for Entra account lifecycle and reporting, not a production identity governance service. Scope consent, privileged account protection and execution authorization remain the operator's responsibility.

- Use only your own authorized test tenant and disposable, nonprivileged, cloud-only lab member accounts.
- Never commit passwords, tokens, real directory exports, HR information, schedule state, reports, tenant IDs or object IDs.
- Do not use automation to remove or re-enable production users. Obtain independent approval and verify security holds, access assignments, retention and existing sessions.
- Treat an interrupted mutation as unknown; reconcile actual Graph state before retrying. Local records can be edited and are not a tamper-proof audit trail.
- No direct session revocation or permanent deletion is implemented.

Report issues using harmless, synthetic values. Do not post sensitive logs or real tenant/user identifiers. For security vulnerabilities, request a private contact channel without exposing details in a public issue.
