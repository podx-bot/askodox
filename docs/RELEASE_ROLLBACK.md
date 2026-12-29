# ASKODOX release and rollback procedure

For every merge into `main` (production server `podx-ai-connect`, Railway project "lavish-perfection", environment
`production`) and for every app patch. Rewritten after the full audit of 2026-12-28.

## Something is broken now
| What people see | What to do | How long |
| --- | --- | --- |
| Pages of the server fail (shop links, bills, sign-in) after a merge | GitHub -> Actions -> "After deploy": did it bring the old version back? If not: Railway -> `podx-ai-connect` -> production -> Deployments -> the last good one -> Rollback | 1-2 minutes |
| The app itself misbehaves after a patch | GitHub -> Actions -> "Shorebird" -> Run workflow -> mode `rollback` (everything else empty) | about a minute, then phones take it when ASKODOX is opened twice |
| Data is lost or damaged | docs/DATABASE_BACKUP.md, "Bring a copy back" | some minutes |

After a rollback of the server take the merge out of `main` with a revert commit (never a force push), or the next push puts
it live again. Railway brings back that version's old variables too: set again what was changed since.

## What happens by itself
- **Before a merge**: `askodox-ci` (Flutter), `registry` (no approved feature lost), `backend-tests` (every server test file).
- **After a push to main**: Railway builds and starts the new server at once, 12 to 30 minutes before the tests of that push
  end. The server looks at itself first (`backend/app/services/start_check.py`: until the shop's books and three pages are
  good `/health` says 503, for 75 seconds at most; then people are let in and `/health` names what is `wrong`, because the
  old version is already stopped and a closed door would leave nothing) and "After deploy" watches from outside
  (`tool/live_check.py`): it waits for the new version, reads 9 pages five times in two minutes and, when the last three
  looks are bad, or nothing healthy answers for five minutes, goes back to the last version whose own watch was good
  (`tool/railway_back.py`). The run stays red and an issue tells the owner.
- **Always**: "Uptime check" looks every five minutes at the server, askodox.com and admin.askodox.com. Wrong three times in
  two minutes = one GitHub issue (GitHub mails it), closed by itself when all is well.
- **Every Monday**: "Server packages with known holes" = one issue while `backend/requirements.txt` holds something to raise.

## Set up once (owner)
1. **Going back by itself**: Railway -> the project -> Settings -> Tokens -> new token for `production`. GitHub -> the
   repository -> Settings -> Secrets and variables -> Actions -> new secret `RAILWAY_PROJECT_TOKEN`. Then Actions -> "After
   deploy" -> Run workflow (only_look on): it says which version it would go back to and changes nothing. Without this
   secret nothing goes back by itself; the owner is only told.
2. **Nothing red reaches main**: GitHub -> Settings -> Branches -> Add rule for `main` -> require status checks
   `askodox-ci`, `registry`, `backend-tests`.
3. **The watch**: Actions -> "Uptime check" -> Run workflow, once. It starts its next run itself.
4. GitHub -> Settings -> Notifications: mails for issues of this repository are on.
5. **Railway's own message**, which does not need GitHub: Railway -> Account Settings -> Notifications -> on for a deployment
   that failed or crashed (and, where the plan has monitors, one for the disk and one for the memory of `podx-ai-connect`).
6. When the app is opened to everybody on Play: GitHub -> Settings -> Secrets and variables -> Actions -> Variables -> new
   variable `ASKODOX_APP_PUBLIC` = `yes` (patches then start with 10 of 100 phones).

## Before merging
1. The three checks are green on the PR's latest commit.
2. Tables and columns are only added (`CREATE TABLE IF NOT EXISTS`, new columns with defaults), never changed or dropped.
   Then the old version keeps working on the new database and going back needs no data restore. A copy of the database is
   made by itself before a new version changes a table (docs/DATABASE_BACKUP.md).
3. The merge message holds no `[skip ci]` (a squash merge copies the words of every commit into it): GitHub then starts none of
   the checks and no "After deploy" on `main`, and no patch goes out from it. If it happened: Actions -> "Flutter CI",
   "Feature Registry gate" and "Backend tests" -> Run workflow on `main`.

## App: patches (Dart only)
- `mode: patch` waits until the three checks of exactly that commit are green (up to 75 minutes) and refuses a red or
  missing one. A check that failed by bad luck: open it, "Re-run failed jobs", then start the patch again.
- One phone in ten first: once the app is open to everybody (repository variable `ASKODOX_APP_PUBLIC` = `yes`) a patch goes to
  10 of 100 phones by itself; an hour later, when no "app does not open" alert came, `mode: rollout`, `rollout: 100`. While only
  testers have the app the variable stays unset and every phone gets the patch at once (or the owner's own phone could be left
  out). Any other share: type it in `rollout`. It only goes up.
- `track: staging` puts a patch aside: no phone gets it until `mode: promote`. (The app does not ask for that track yet, so
  it cannot be tried on one phone this way.)
- `mode: rollback` takes the newest patch off (or `patch_number`). Phones return to the patch before it, or to the release.
- Patch branches of old releases (`claude/patch-2016-p1` and older) hold their own old copy of these workflows: they have no
  rollback mode. Start `rollback` from `main` and type their `release_version`: it needs no code of that branch.
- Patches are built with the package versions in `pubspec.lock` = those of release 1.0.0+2018. A pull request that changes
  `pubspec.lock` goes out only with a NEW Play release, never as a patch.

## App: a Play release or the test APK
- A release that is on Play cannot be taken back: Android refuses lower version codes. Stop its roll-out in the Play
  Console and send a repaired release with a HIGHER build number (`mode: release`); a fault in Dart code is quicker mended
  by a patch.
- Android Live Build makes a signed test APK for every push. It never touches the in-app update channel
  (`askodox-latest`) unless the owner dispatches it on `main` with `publish_update_channel=true`. Same rule there: publish
  the good build again with a higher number, never point the channel at an older one.
