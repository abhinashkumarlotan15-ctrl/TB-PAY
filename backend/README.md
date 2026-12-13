# Server-backed persistence contract

`schema.sql` is a PostgreSQL starting schema for replacing the static demo's browser store. The static app currently runs without a server and writes state to the current browser's `localStorage`; it does not call these endpoints.

Recommended authenticated REST resources:

| Method | Route | Purpose |
| --- | --- | --- |
| `GET` | `/api/v1/merchants/{id}/wallet` | Read available, in-process and lifetime totals |
| `GET`, `POST` | `/api/v1/merchants/{id}/payins` | List or create pay-in orders |
| `POST` | `/api/v1/payins/{orderNo}/utr` | Submit a 12-digit UTR |
| `POST` | `/api/v1/admin/payins/{orderNo}/approve` | Approve a pending pay-in |
| `POST` | `/api/v1/admin/payins/{orderNo}/reject` | Reject a pending pay-in |
| `GET`, `POST` | `/api/v1/merchants/{id}/payouts` | List or request payouts |
| `POST` | `/api/v1/admin/payouts/{orderNo}/approve` | Approve a pending payout |
| `POST` | `/api/v1/admin/payouts/{orderNo}/reject` | Reject and refund a pending payout |
| `GET`, `POST`, `DELETE` | `/api/v1/merchants/{id}/beneficiaries` | Manage saved bank and USDT beneficiaries |
| `GET` | `/api/v1/merchants/{id}/activity` | Read the append-only audit history |
| `GET` | `/api/v1/admin/export` | Generate an authorized JSON/CSV export |

Payment and payout mutations should run in a single database transaction: lock the wallet row, validate available funds and order state, update wallet totals, insert a ledger transaction with balanced debit/credit entries, append the audit event, and commit. Require idempotency keys for create/approval endpoints. Derive actor identity from server-side authentication, store password hashes rather than passwords, and keep upstream keys in a server-side secrets manager. Browser `localStorage` is not a trusted ledger and can be edited or cleared by the user.
