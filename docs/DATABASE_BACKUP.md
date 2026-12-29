# Database backup and restore (owner only)

Production keeps its SQLite database on the Railway volume `podx-ai-connect-volume` (`/data`). The Hobby plan allows no
Railway volume backups, so ASKODOX makes its own copies.

## The copies that are made by themselves
`backend/app/services/auto_backup.py` puts encrypted, tested copies into the Railway bucket `askodox-db-backup`, away from
the server's disk (full audit 2026-12-28):

| Kind | When | Kept |
| --- | --- | --- |
| night | every night after 02:00 India time | 30 days |
| extra | when the newest good copy is 6 hours old | 2 days |
| before | at the first start of a new version, before it can change a table (not when a copy is younger than an hour) | 2 days |

So a lost disk loses at most about six hours. Once a week a copy is fetched back from the bucket and opened.
Videos and the item photos our staff add are not inside a copy: they lie in the same bucket as single files (`media_store.py`)
and come back by themselves when somebody looks at them.

Keep these outside Railway too, in a password manager (without them a copy is of no use):
- `ASKODOX_BACKUP_PASSPHRASE`: without it no copy can be opened by anybody;
- `ASKODOX_FIELD_KEY` and `ASKODOX_SECRETS_KEY`: addresses, phone lists, chats and saved keys inside the database are sealed
  with them once more;
- the access of the bucket (`ASKODOX_BACKUP_*`), for the day Railway itself does not open.

To fetch a copy: `https://admin.askodox.com/admin/backup`, owner key, **Show the copies**, tap one. The link works five minutes.

## Bring a copy back (browser, no terminal)
Only when data is lost or damaged. A bad version alone is no reason: see docs/RELEASE_ROLLBACK.md.
Everything entered after that copy is gone from the running app (it stays in the file set aside).
1. Railway -> `podx-ai-connect` -> production -> Variables -> add `ASKODOX_RESTORE_COPY` = `newest`, or the name of one copy
   (`askodox-db-....sqlite.enc`; the names: **Show the copies** on `https://admin.askodox.com/admin/backup`).
2. Deploy that change. At the start the copy is fetched, opened and checked; only a good one takes the place of the database.
   The old database stays beside it as `<database>.before-restore-<time>` for 14 days.
3. The deploy log says `ASKODOX DB RESTORE restored <name>`, or why not (then nothing was changed).
4. Look at the app, then remove the variable. The same name is never restored twice, however often the server restarts.

## Take a copy by hand (browser, no terminal)
1. Open `https://admin.askodox.com/admin/backup`.
2. Enter the owner admin key (`ADMIN_SEED_KEY`) and a NEW backup passphrase
   (16+ characters) twice. Save the passphrase in a password manager first:
   it is never stored anywhere, and without it the backup cannot be opened.
3. Press **Create verified backup**. The server:
   - copies the database (`VACUUM INTO`: without its empty pages) from a
     READ-ONLY connection (the live database is never written);
   - checks the copy (`PRAGMA integrity_check`, per-table row counts);
   - packs and encrypts it (AES-256-GCM, key from scrypt(passphrase), authenticated
     4 MiB chunks -- tampering or truncation is detected);
   - decrypts it again into a SEPARATE temporary database and requires
     integrity `ok`, identical row counts and an identical SHA-256;
   - deletes every plaintext copy; only the encrypted file remains, in a
     private temp directory, for 30 minutes.
4. The page shows the manifest (table names + row counts, hashes, restore
   test result -- never row contents). Press **Download** once (the link
   then stops working), compare the file size and `encrypted_sha256`, and
   store the file in a private place (e.g. your Google Drive).

Guards: owner key only (staff tokens / sessions are refused, even with every
permission); 3 exports per hour; every export / download is in the audit log
(hashes and counts only); request logs carry only method / path / status.

## Look into a copy on a computer
Decrypt into a new file and verify it:
`ASKODOX_BACKUP_PASSPHRASE=... python -I backend/tools/askodox_backup_restore.py askodox-db-<id>.sqlite.enc restored.db --expect-sha256 <database_sha256>`
It prints table names + row counts and `PASS` only when integrity is `ok` and the hash matches; it refuses to overwrite an
existing file. Never put such a file over the live database by hand: use "Bring a copy back" above.

## Before a release
A copy is made by itself before a new version changes a table. Before a big change of the data itself, take one by hand as
well and note `backup_id`, `encrypted_sha256`, `database_sha256` and the row total.
