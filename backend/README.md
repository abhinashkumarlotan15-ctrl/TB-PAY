# Server-backed persistence contract

`schema.sql` is a PostgreSQL starting schema for replacing the static demo's browser store. The static app currently runs without a server and writes state to the current browser's `localStorage`; it does not call these endpoints.

## Supabase cloud sync for the static demo

The static demo can sync its current state between devices through a Supabase Auth account. It stores one JSON state document per authenticated Supabase user. This is intended for a single-owner demo workspace; it is not a trusted payment ledger or a multi-merchant production backend.

1. In Supabase **SQL Editor**, run [`supabase-sync.sql`](./supabase-sync.sql).
2. In **Authentication → URL Configuration**, set the deployed app URL as the Site URL and add it to Redirect URLs.
3. Deploy the site over HTTPS. The app opens on the usual Merchant ID/password login. Choose **Sync across devices** to create or sign in to a Supabase account before merchant login when setting up a device. The first sign-in uploads local state if no cloud copy exists; otherwise it downloads the existing cloud state.
4. Use the same Supabase account on each device. The app's existing merchant/admin login remains separate from the cloud account.

The state document uses last-write-wins synchronization. Avoid editing the same workspace on two devices at the same time.

The publishable key in `supabase-config.js` is designed for browser use. Row Level Security restricts each state row to its authenticated owner. Never put a Supabase secret/service-role key in the static site. Because the document contains demo credentials and account details, do not use this prototype to store real payment or bank data.

If Supabase email confirmation is enabled, verify the confirmation email before signing in. The merchant/admin login remains available without cloud sign-in; changes sync to other devices only after signing in to the same cloud account.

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
