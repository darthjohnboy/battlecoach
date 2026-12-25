# BattleCoach auto-upload — one-time setup

Two parts: the receiver (Google, ~2 minutes, only John can do it)
and the PC side (already installed by Bruno).

## Part 1 — update the Apps Script receiver (John)

The charts page and the uploader talk to the same Apps Script web
app as the checklist compare page. It needs the new BattleCoach
fight code (`api/Code.gs` in this repo) before uploads land.

1. Go to <https://script.google.com> signed in as the account that
   owns the "FFXI Achievement Sync" form, open that project.
2. Select all in `Code.gs`, delete, paste the new `api/Code.gs`
   contents, save (Ctrl+S). Your Script Properties (the KEY_*
   entries) are untouched — BattleCoach uses the same keys.
3. Deploy → **Manage deployments** → edit (pencil) the existing
   web app deployment → Version: **New version** → Deploy.
   Keep "Execute as: Me" and "Who has access: Anyone".
   Editing the existing deployment keeps the same /exec URL, so
   the site and uploader need no changes.
4. Google will ask to authorize **Drive** access (new: fights are
   stored as files in a "BattleCoach Fights" folder in your
   Drive, newest 200 kept). Allow it.
5. Test: open the charts page — "Uploaded fights" should say
   "No uploaded fights yet" instead of the not-deployed note.

Until this is done, uploads queue on the PC and retry; nothing is
lost, and manual fight.json drop on the charts page still works.

## Part 2 — PC side (done)

- BattleCoach 1.5.0 in `Windower\addons\battlecoach\` with
  `Upload-BattleCoach.ps1` + `start_upload.vbs`.
- `data\upload_config.json` holds player name, receiver URL, and
  a pointer to the XIchecklist config for the key — the key value
  itself is not copied anywhere new. Keep that file private.
- Fights 45s+ auto-upload at fight end. `//coach upload` forces
  the last fight, `//coach upload auto off` stops it,
  `//coach upload status` shows the last result.

## For anyone else installing

Copy `upload_config.example.json` to `data\upload_config.json`,
fill in character name, receiver URL, and your player key (the
same key the checklist receiver has for you). Never share that
file or commit it anywhere.

## Troubleshooting: "You do not have permission to call DriveApp.createFolder"

The web app was deployed but the Drive scope was never granted
(the deploy-time authorization can be skipped/incomplete). Fix:
open the project at script.google.com, pick `listFights` in the
function dropdown, Run, review permissions and allow Drive.
Then `//coach upload` in game - queued fights retry and land.
If it still fails, redeploy the web app as a new version after
authorizing.
