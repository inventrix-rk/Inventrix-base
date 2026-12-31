# Issuing, reconciling and recovering licenses

The local vault is the signing ledger and is authoritative. The panel at
`/AdminPanelBase` is an administrative copy. It cannot sign.

Run the commands below in `tools/license_admin`
(`dart run bin/license_admin.dart …`, `--vault DIR` if not `./vault`).

## Issue
1. Panel: import the activation request and assign the customer.
2. Press Issue, choose plan, support and what it replaces, download the job.
3. `job --file inventrix-job-….json --out license.json`. Read the summary, type
   `yes`, enter the passphrase.
4. Panel: Licenses → Import signed license.
5. Send `license.json` to the customer to import in Inventrix Base.

Renewal and support jobs come from the license's page.

## Job format (version 1)
JSON with `format` = `inventrix-issuance-job`, `version`, `job_id`,
`created_at`, `application_id`, `action`, `customer_id`, `customer_name`.

| action | further fields |
| --- | --- |
| `issue` | `request_id`, `request` (the device's file, verbatim), `platform`, `license_type`, `support`, `replaces_license_id` |
| `support` | `license_id`, `support_months` |

A job is not signed. The tool verifies the device signature, applies the ledger
rules and shows what it will sign. A job can be signed only once. Trial reset
and extra seat are command-line flags only (`--approve-trial-reset`,
`--additional-seat`); a job cannot ask for them.

## Reconcile
Panel: Settings → Download backup, then `reconcile --panel FILE`.

| Result | Action |
| --- | --- |
| in the ledger but not in the panel | Import that file (`export --license ID --out FILE`) |
| in the panel but not in this ledger | You are probably using an old vault. Do not sign until you have the newest one |
| different status | Import the newer licenses, oldest first |
| different signed file or customer | Investigate before doing anything else |

The command changes neither side. Run it monthly and after any recovery.

## Back up
- **Vault:** copy the whole folder after each signing session to two places, one
  offline. Keep the passphrase separately. Without both, no license can be
  signed for the key built into the released app.
- **Panel:** Settings → Download backup. It holds customer details, so store it
  privately.

## Recover the vault
Restore the newest copy, run `audit`, then `reconcile` against a fresh panel
backup. If the panel has licenses the copy lacks, find a newer copy: signing from
an old ledger can grant a second trial or paid period.

## Recover the panel
1. Deploy the rules and recreate the admin record (`docs/firebase` in the
   website repository).
2. Settings → Restore from backup. Only missing records are added and every
   signature is checked again. Running it twice is safe.
3. `reconcile`.

Without a panel backup: `export-all --out FOLDER`, create each customer, then
import the files in name order. Customers need their old IDs, which the panel
cannot type in, so keep panel backups.

Restored customers, requests and licenses get new "added" dates. The audit log
is not restored.
