# BattleCoach upload setup

Two separate paths. **Beta users:** Part A only — you never
touch Google Apps Script. **John:** Part B is the receiver
surgery only you can do.

## Part A — beta users (install + your key)

1. Ask John (Darthjohnboy) for an upload key: character name +
   server, in game / Discord / FFXIAH. Keys are issued manually
   during the closed beta; viewing the site is public and
   needs no key. Your upload key only authorizes uploads as
   your character — it cannot delete logs (deleting needs a
   separate admin delete key). Never share it.
2. Download BattleCoach from
   <https://github.com/darthjohnboy/battlecoach> and put the
   `battlecoach` folder in `Windower/addons/`, files directly
   in `Windower/addons/battlecoach/` — not nested in a second
   `battlecoach/` folder. After this first install it
   auto-updates from GitHub, and the upload helper updates
   itself too (settings/config/data are never touched).
3. Copy `upload_config.example.json` (in the `battlecoach`
   folder) to `data/upload_config.json` in that same folder
   and edit it:
   - `player` — your exact character name
   - `key` — the upload key John issued you (replace
     `PASTE-YOUR-KEY-HERE`)
   - `url` — the receiver URL John gives you with the key
     (the site's Join Beta tab,
     <https://darthjohnboy.github.io/ffxi-achievement-compare/battlecoach.html>,
     has a config-template download with it pre-filled)
   - `helper_auto_update` — leave `true` to let the upload
     helper update itself from GitHub (checked at most once a
     day, old copy kept as `Upload-BattleCoach.ps1.bak`, and a
     failed update never blocks an upload); set `false` to
     update the helper by hand instead. Helpers older than
     1.12.0 can't self-update, so that first step is manual.
   - `xichecklist_config` — leave `""` unless John tells you
     otherwise (it lets the helper read the key from an
     XIchecklist config instead)
   Keep `data/upload_config.json` private: never share it,
   post it, or commit it anywhere.
4. In game: `//lua load battlecoach`, then
   `//coach upload auto on` once if you want boss/arena
   fights (45s+) and Exemplar sessions to upload themselves.
   Fresh installs default auto-upload **off** (and the AoE
   ring off); the panel, live alerts and post-fight report
   default on. `//coach upload` forces any single fight up,
   `//coach upload status` shows the last result. If
   auto-upload is on but the config is missing/placeholder,
   the addon tells you in game instead of silently queueing.
5. After a fight, check Rankings on the site (Refresh, then
   search your character or the target). Rankings group by
   target + category; Other/Exemplar don't appear on the DPS
   board. EP/trash chains stay local.

How it works: the addon queues the fight in
`data/upload_queue/` and launches a hidden helper
(`Upload-BattleCoach.ps1` via `start_upload.vbs`), which sends
it to the receiver; the receiver checks your player key
server-side before storing anything. The key is never printed
and never goes on the website or in the fight file. Fights
that fail to send stay queued and retry on the next upload.
Uploaded fights move to `data/upload_queue/_sent/` and are
auto-pruned after 5 days (`//coach upload prune [days|off]`);
queued fights are never pruned. Receiver limits: 30 accepted
uploads per player per day, and retention keeps the newest
200 fights total (max 50 per player).

Difficulty (HTMB/Ambuscade) is auto-detected on entry from the
game's "Current difficulty level: ..." chat line / entry packet
and announced in chat. Manual override: `//coach diff
ve|e|n|d|vd` sticks until `//coach diff off` and retags the
current/last fight. Untagged fights prompt once
(`//coach diff prompt off` silences; Ambuscade entry wording is
unconfirmed, so the prompt is the fallback there).

Privacy, in short: uploaded fights are public and show the
whole party (names, jobs, damage/healing), not just the
uploader. There is no switch that hides you from someone
else's log - ask the uploader not to post it, or don't group
for uploaded content. To get a log involving you removed, ask
John (Darthjohnboy); John and Stoutheart can delete any log,
and requests are handled within 7 days.

Fight doesn't show up? Was it boss/arena, 45s+, auto-upload
on? Force it with `//coach upload`. Check the config is at
`addons/battlecoach/data/upload_config.json` with the real key
and exact character name, and that the addon isn't nested in
a double `battlecoach/battlecoach/` folder. Still stuck, tell
John your character, the target and roughly when it ended —
never send anyone your key.

---

## Part B — John only: Apps Script receiver

The site and uploader talk to the same Apps Script web app as
the checklist compare page. Beta users never do any of this.
Receiver code is `api/Code.gs` in this repo (identical copy in
the ffxi-achievement-compare site repo).

### One-time / per-release update

1. **Before redeploying v1.11.0** (skip if the `DELETE_KEY_*`
   properties below already exist): in the Apps Script project,
   Project Settings -> Script Properties, add
   `DELETE_KEY_Darthjohnboy` and `DELETE_KEY_Stoutheart` with
   **new random values that are NOT copies of the upload keys**
   (`KEY_Darthjohnboy` / `KEY_Stoutheart` stay as they are).
   Give Stoutheart his delete key privately. Until these exist,
   log deletion stays disabled for that player; uploads are
   unaffected.
2. Go to <https://script.google.com> signed in as the account
   that owns the "FFXI Achievement Sync" form, open that
   project.
3. Select all in `Code.gs`, delete, paste the new
   `api/Code.gs` contents, save (Ctrl+S). Script Properties
   (the `KEY_*` / `DELETE_KEY_*` entries) are untouched.
4. Deploy -> **Manage deployments** -> edit (pencil) the
   existing web app deployment -> Version: **New version** ->
   Deploy. Keep "Execute as: Me" and "Who has access:
   Anyone". Editing the existing deployment keeps the same
   /exec URL, so the site and uploader need no changes.
5. If Google asks to authorize **Drive** access, allow it
   (fights are stored as files in a "BattleCoach Fights"
   folder in your Drive).
6. Test: open the site — Rankings should load uploaded fights,
   and a test delete with the new delete key should work
   (the upload key must NOT delete).

Until a new receiver is deployed, uploads queue on the PC and
retry; nothing is lost, and manual fight.json drop on the
charts page still works.

### Issuing a beta key

Add a Script Property `KEY_<CharacterName>` with a new random
value, then send that player the key + receiver /exec URL
privately. That is the whole signup — no account, no password.
Delete keys (`DELETE_KEY_<player>`) are admin-only (John +
Stoutheart); do not issue them to beta users.

### Troubleshooting: "You do not have permission to call DriveApp.createFolder"

The web app was deployed but the Drive scope was never granted
(the deploy-time authorization can be skipped/incomplete). Fix:
open the project at script.google.com, pick `listFights` in the
function dropdown, Run, review permissions and allow Drive.
Then `//coach upload` in game - queued fights retry and land.
If it still fails, redeploy the web app as a new version after
authorizing.
