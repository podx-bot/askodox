# What to do if personal data leaks (DPDP Rules 2025, rule 7)

Owner decision 2026-12-01. Keep this short so it is actually followed.

## The first hour
1. **Stop the leak.** Change the leaked keys in Railway (Variables) and redeploy: `ADMIN_SEED_KEY`, `ASKODOX_SECRETS_KEY`,
   session token secret, provider keys that may be exposed. Rotate the backup bucket keys (Railway bucket ->
   reset credentials). Turn off the feature involved with its Command Center flag.
2. **Keep evidence.** Do not delete logs. Note the time it was found, who found it, what data and roughly how many people.
3. **Tell the owner** (Grievance Officer: Kovelakaru Bhagya Sri, admin@askodox.com).

## Within 72 hours
4. **Tell the Data Protection Board of India**: what happened, when, what data, how many people, what was done.
5. **Tell each affected person** in plain words (app notification + SMS / e-mail where we have it): what leaked, what it
   can mean for them, what we did, what they should do (for example: watch for fake calls, change a password), and
   whom to contact.

## After
6. Restore from the nightly encrypted backup if data was changed or lost (`backend/tools/askodox_backup_restore.py`,
   the passphrase is the Railway variable `ASKODOX_BACKUP_PASSPHRASE`).
7. Write down the cause and the fix in `docs/ASKODOX_EXECUTION_TRACKER.md`; add a test so it cannot happen again.

## What helps limit damage (already in place)
- Nightly encrypted off-server backup, 30 days (`auto_backup.py`).
- Secrets encrypted with `ASKODOX_SECRETS_KEY`; bank numbers, shop payment keys encrypted.
- Voice audio is not stored; many personal items stay on the phone only (see the Privacy Center list).
