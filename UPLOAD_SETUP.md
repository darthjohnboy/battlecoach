# VanaLogs upload setup

Battle logs and coaching for Final Fantasy XI. Formerly BattleCoach (renamed in v1.13.0;
addon folder renamed in v1.13.1 to `vanalogs/` - first load copies settings,
`upload_config.json` and queued fights from the old `../battlecoach/data/`). The
addon folder is `Windower/addons/vanalogs/`
(`//lua load vanalogs`); `//vana` is the main command and
`//coach` / `//blog` / `//battlecoach` still work as aliases.

Two separate paths. **Beta users:** Part A only — you never
touch Google Apps Script. **Darthjohnboy:** Part B is the receiver
surgery only you can do.

## Part A — beta users (install + your key)

1. Sign up on the VanaLogs site's signup page
   (`signup.html`): character name, server (Quetzalcoatl is
   pre-filled — change it if you're elsewhere), an optional
   contact, and agreement that uploaded logs are public and
   show the whole party. Submitting creates a **pending**
   request — there is no instant key. Darthjohnboy reviews each
   request and can reject it; a character that already has a
   key or a pending request is rejected as a duplicate.
   Pending requests expire after 30 days. Viewing the site is
   public and needs no key either way.
   - **Save your retrieval code.** On submit you're shown a
     one-time retrieval code, once only. Keep it private —
     it's how you claim your key.
   - **Reveal your key.** Once Darthjohnboy approves you, return to
     the signup page and enter your character name + retrieval
     code. That reveals your upload key, shown once, with a
     config download (step 3) — save both right away. An
     approved key that isn't revealed within 14 days expires.
   - Your upload key only authorizes uploads as your
     character — it cannot delete logs (deleting needs a
     separate admin delete key). Never share it or your
     retrieval code. Stuck, rejected, or expired? Ask Darthjohnboy
     (Darthjohnboy) in game / Discord / FFXIAH.
2. Download VanaLogs from
   <https://github.com/darthjohnboy/battlecoach> and put the
   `vanalogs` folder in `Windower/addons/`, files directly
   in `Windower/addons/vanalogs/` — not nested in a second
   `vanalogs/` folder. After this first install it
   auto-updates from GitHub, and the upload helper updates
   itself too (settings/config/data are never touched).
3. Save the config you downloaded when you revealed your key
   as `data/upload_config.json` in the `vanalogs` folder —
   it already has your character, key and receiver URL filled
   in. (No download? Copy `upload_config.example.json` in that
   folder to `data/upload_config.json` and edit it by hand.)
   This is VanaLogs's own config — nothing is
   read from any XIchecklist config:
   - `player` — your exact (main) character name
   - `keys` — your upload key(s), one entry per character
     that uploads from this PC:
     `"keys": {"YourName": "PASTE-YOUR-KEY-HERE"}` with the
     real key you revealed after signup in place of the
     placeholder (the downloaded config already has it);
     add a `"YourAlt": "..."` entry for each alt/multibox
     character (each fight uploads under the character who
     recorded it, with that character's key). The old single
     `player` + `key` pair still works for one character.
   - `url` — the VanaLogs receiver URL (pre-filled in the
     config downloaded at key reveal and in the site's Join
     Beta config template,
     <https://darthjohnboy.github.io/ffxi-achievement-compare/battlecoach.html>)
   - `helper_auto_update` — leave `true` to let the upload
     helper update itself from GitHub (checked at most once a
     day, old copy kept as `Upload-VanaLogs.ps1.bak`, and a
     failed update never blocks an upload); set `false` to
     update the helper by hand instead. Helpers older than
     1.12.0 can't self-update, so that first step is manual.
   - Already set up before v1.12.6 with an
     `xichecklist_config` line? That field is no longer read:
     move your key(s) into `keys` as above, set `url` to the
     new VanaLogs receiver URL (signup config download or
     from Darthjohnboy), and remove
     the `xichecklist_config` line. The addon shows these
     exact steps in game once per load until it's done, and
     queued fights are kept and retry once the config is
     fixed.
   Keep `data/upload_config.json` private: never share it,
   post it, or commit it anywhere.
4. In game: `//lua load vanalogs`, then
   `//vana upload auto on` once if you want boss/arena
   fights (30s+) and Exemplar sessions to upload themselves.
   Fresh installs default auto-upload **off** (and the AoE
   ring off); the panel, live alerts and post-fight report
   default on. `//vana upload` forces any single fight up,
   `//vana upload status` shows the last result. If
   auto-upload is on but the config is missing/placeholder,
   the addon tells you in game instead of silently queueing.
5. After a fight, check Rankings on the site (Refresh, then
   search your character or the target). Rankings group by
   target + category; Other/Exemplar don't appear on the DPS
   board. EP/trash chains stay local.

How it works: the addon queues the fight in
`data/upload_queue/` and launches a hidden helper
(`Upload-VanaLogs.ps1` via `start_upload.vbs`), which sends
it to VanaLogs's own receiver (the `url` in your config);
the receiver checks your player key (from the `keys` map, for
the character who recorded the fight) server-side before
storing anything. The key is never printed
and never goes on the website or in the fight file. Fights
that fail to send stay queued and retry on the next upload,
on addon load, or with `//vana upload flush`.
Uploaded fights move to `data/upload_queue/_sent/` and are
auto-pruned after 5 days (`//vana upload prune [days|off]`);
queued fights are never pruned. Receiver limits: 30 accepted
uploads per player per day, and retention keeps the newest
200 fights total (max 50 per player).

Difficulty (HTMB/Ambuscade) is auto-detected on entry from the
game's "Current difficulty level: ..." chat line / entry packet
and announced in chat. Manual override: `//vana diff
ve|e|n|d|vd` sticks until `//vana diff off` and retags the
current/last fight. Untagged fights prompt once
(`//vana diff prompt off` silences; Ambuscade entry wording is
unconfirmed, so the prompt is the fallback there).

Privacy, in short: signup collects your character, server and
an optional contact (never shown publicly) to review your
request and issue your key; rejected/expired requests are
deleted, and you can ask Darthjohnboy to delete yours sooner (within
7 days). Uploaded fights are public and show the
whole party (names, jobs, damage/healing), not just the
uploader. There is no switch that hides you from someone
else's log - ask the uploader not to post it, or don't group
for uploaded content. To get a log involving you removed, ask
Darthjohnboy; Darthjohnboy and Stoutheart can delete any log,
and requests are handled within 7 days.

Fight doesn't show up? Was it boss/arena, 30s+, auto-upload
on? Force it with `//vana upload`. Check the config is at
`addons/vanalogs/data/upload_config.json` with the real key
and exact character name, and that the addon isn't nested in
a double `vanalogs/vanalogs/` folder. Still stuck, tell
Darthjohnboy your character, the target and roughly when it ended —
never send anyone your key.

---

## Part B — Darthjohnboy only: standalone receiver + site (decoupled)

VanaLogs no longer shares the XIchecklist receiver, keys, or
site. Receiver code: `standalone-receiver/Code.gs` in this repo
(fights only — no checklist, no AskXI). Site files:
`site/` (index/charts/signup/about + `config.js`), ready for its own
repo (default `darthjohnboy/battlecoach-logs`) or `docs/` here.

### One-time cutover

1. script.google.com (same Google account, so the existing
   "BattleCoach Fights" Drive folder and logs carry over) ->
   **New project**, name it VanaLogs. Paste
   `standalone-receiver/Code.gs` over the default code, save.
2. Project Settings -> Script Properties: add `KEY_<Character>`
   per existing beta player, `DELETE_KEY_Darthjohnboy` /
   `DELETE_KEY_Stoutheart` (admin only, never copies of upload
   keys), and `ADMIN_KEY` for signup approvals — a fresh random
   value of its own, different from every `KEY_<Character>` and
   `DELETE_KEY_*`, held by Darthjohnboy only and never committed or
   shared. **Fresh key values recommended** — the old ones were
   shared with XIchecklist; reusing the same values also works
   if you prefer no redistribution. Your call.
3. Run `setupBattleCoachDrive` once, allow Drive, check the log
   folder id matches the existing BattleCoach Fights folder.
4. Deploy -> New deployment -> Web app, Execute as: Me, Who has
   access: Anyone. Copy the /exec URL.
5. Put that URL in site `config.js` (`RECEIVER_URL`, the only
   place) and push the site repo / enable Pages.
6. Existing beta users: give them their key + new receiver
   URL if values changed; they set `"url"` + `"keys"` in
   `data/upload_config.json` (Part A). New beta users sign up
   on `signup.html` instead (below).
7. Only then push addon v1.12.6 (auto-update) — before that,
   XIchecklist-config users would stop uploading (fights queue
   and retry, nothing lost).
8. Test: site Recent loads, `//vana upload` lands, delete with
   delete key works, upload key must NOT delete. Signup: submit
   a test request (retrieval code shown once, duplicate
   character rejected), approve it in the admin section with
   `ADMIN_KEY`, reveal with character + code (key + config
   download, shown once), and confirm a wrong `ADMIN_KEY` and
   an unapproved reveal both fail.
9. Old receiver/site pages stay up until cutover is confirmed;
   then remove VanaLogs links there. Rollback = point
   config.js + upload_config.json back at the old URL.

### Issuing a beta key (signup approvals)

Normal path is the signup page — no key changes hands by
message:

1. Make sure `ADMIN_KEY` is set in Script Properties (fresh
   random value, different from every `KEY_<Character>` upload
   key and every `DELETE_KEY_*`; Darthjohnboy only, never committed,
   posted, or reused as an upload/delete key).
2. Open the admin section on the site's `signup.html`, enter
   `ADMIN_KEY`, and review pending requests (character, server,
   optional contact). **Approve** or **reject** each one.
   Duplicates — a character that already has a key or a pending
   request — are rejected at submit, so they shouldn't reach
   you. Pending requests expire after 30 days and are deleted;
   rejected requests are deleted too.
3. The approved player returns to `signup.html` with their
   character name + the one-time retrieval code they were shown
   at signup, and reveals their upload key (shown once) plus a
   config download. An approved key not revealed within 14
   days expires. No account, no password at any point.
4. **Revoke** a player's upload access by deleting their
   `KEY_<CharacterName>` Script Property. That stops future
   uploads as that character; it doesn't delete logs already
   posted (that's the delete keys, Darthjohnboy + Stoutheart only).

Manual fallback still works if signup is down or someone can't
use it: add Script Property `KEY_<CharacterName>` (new random
value) yourself and send the player the key + receiver /exec
URL privately. They set up `data/upload_config.json` as in
Part A step 3.

### Troubleshooting: Drive permission error

Run `setupBattleCoachDrive` (or `listFights`) in the editor,
allow Drive, redeploy as new version if needed. Queued fights
retry and land.
