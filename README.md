# VanaLogs

Battle logs and coaching for Final Fantasy XI

Formerly BattleCoach (renamed in v1.13.0; addon folder
renamed in v1.13.1). The addon folder is
`Windower/addons/vanalogs/` (`//lua load vanalogs`).
Coming from the old `battlecoach` folder? Just drop
`vanalogs` beside it and load it - on first load your
settings, `data/upload_config.json` and queued fights are
copied over from `../battlecoach/data/` automatically
(nothing is overwritten; delete the old folder once it
looks right). `//vana` is the main command; `//coach`,
`//blog` and `//battlecoach` still work as aliases.

Your fight, logged. Your mistakes, itemized.

VanaLogs watches a fight as it happens and tells you what to
change next pull — based only on what it actually saw.

## Get started (closed beta)

Viewing fights is public; uploading is beta-only while we
shake out bugs. Site:
<https://darthjohnboy.github.io/ffxi-achievement-compare/battlecoach.html>
— the signup page (`signup.html`) there is where beta access
starts.

1. **Sign up for the beta** on the site's signup page
   (`signup.html`): character name, server (Quetzalcoatl
   pre-filled), optional contact, and agreement that uploaded
   logs are public and show the whole party. There's no
   instant key — Darthjohnboy approves each request (and can reject
   it; pending requests expire after 30 days). Save the
   one-time retrieval code shown when you submit; once
   approved, return with your character name + code to reveal
   your upload key (shown once — reveal within 14 days of
   approval) and download your config. Your upload key only
   authorizes uploads as your character; it cannot delete
   logs. Never share it, your retrieval code, or post either
   anywhere.
2. **Download** VanaLogs from GitHub:
   <https://github.com/darthjohnboy/battlecoach>
   (Code -> Download ZIP, or the beta zip Darthjohnboy hands you).
3. **Install:** put the `vanalogs` folder in
   `Windower/addons/`, so the Lua files sit directly in
   `Windower/addons/vanalogs/` — not nested in a second
   `vanalogs/vanalogs/` folder. After this first install
   the addon auto-updates itself from GitHub, and the upload
   helper updates itself too (see Auto-update below; your
   settings, config and fight data are never touched).
4. **Config:** save the config download from key reveal as
   `data/upload_config.json` in the `vanalogs` folder, or
   copy `upload_config.example.json` there to that path and
   edit it: set `player` to your exact
   character name, put your upload key in the `keys` map
   under your character name (`"keys": {"YourName": "..."}` —
   add one entry per alt that uploads from this PC), and set
   `url` to the VanaLogs receiver URL (the config download
   at key reveal has your key and the URL pre-filled). The old
   single `player` + `key` pair still works for a
   one-character setup. VanaLogs reads only its own config
   file — if yours still has an `xichecklist_config` line from
   before v1.12.6, move the key(s) into `keys`, set `url` to
   the new receiver URL from the signup config download, and
   remove that line (the addon tells you this in game too). Keep that file private — never commit or
   share it. Optional: set `helper_auto_update` to `false`
   there if you don't want the upload helper updating itself.
   Without a key/config the addon still works locally; it
   just can't upload.
5. **Load it in game:** `//lua load vanalogs`
   Then turn auto-upload on once with
   `//vana upload auto on` if you want boss/arena fights
   (30s+) and Exemplar sessions to upload themselves;
   `//vana upload` forces any single fight up.
6. **Check the site** after a fight: open Rankings, hit
   Refresh, search your character or the target.

Fresh-install defaults: panel, live alerts and the post-fight
report start **on**; the AoE ring and auto-upload start
**off** (the ring is approximate, and uploading needs your
key configured first). Existing installs keep whatever
settings they already had — defaults only apply to a fresh
config. Toggle any of it in game (`//vana aoe`,
`//vana upload auto on|off`, `//vana live on|off`) and the
choice is saved.

## What it tracks

- Damage dealt and taken, by source, with the biggest hit you ate
- Your weapon skills: damage, misses, and the TP you fired them at
- Melee accuracy
- Enemy TP moves and spells, including casts as they start
- Enemy self-buffs (Protect, Shell, Haste, spikes...)
- Buffs gained/lost and key buff uptime during the fight
- Debuffs that land on you, and how long they stay
- Who the mob is looking at, and how often hate flips
- Deaths, time spent under 30% HP, time sat at 3000 TP
- Boss HP% timeline overlaid on the DPS graph
- Mechanic timeline: enemy ready/cast/use, self-buffs, debuffs landing, hate flips (AoE moves condensed to one line, damage summed, ×N hits)
- Party buff AND debuff uptime by player
- Skillchain damage separate from personal DPS: party Skillchain total + SC closed per player (amount x count) + skillchain timeline events. Personal dealt/DPS never includes skillchains - unlike parsers that fold SC into the closer, closing a big chain doesn't inflate your DPS, and the party total still reconciles (personal + SC)
- WS efficiency: personal WS damage per 1000 TP, held-TP count, intervals (skillchain damage shown separately, never added in)
- Death recap: last 15 seconds of damage/heals/debuffs before a death
- Parse stats per player: melee/ranged accuracy + crit, multi-attack rounds by hand, WS/JA/spell/magic-burst per ability (uses, avg, max, misses), enfeeble land/resist, additional-effect + spike/counter damage, and defense (evade/parry/block/intimidate/absorb/Retaliation) - Parse tab on the site + local graph, toggle with `//vana feature parse on|off`

## Live coaching

Mid-fight alerts in chat plus a flashing banner on the panel,
each with its own cooldown so it coaches instead of spamming:

- Enemy buffs itself -> DISPEL call
- Enemy starts casting -> SILENCE? call
- Enemy readies a TP move -> STUN? call
- Spike hit (20%+ of your HP) or HP under 40% -> DT call
- Hate flips onto you -> DT / dump hate call
- Key buff wears off -> reapply call
- Debuff lands on you -> Erase/-na call
- Sat at 3000 TP for 5s -> WS now

Toggle with `//vana live on` / `off` or the [Live] footer button.

## AoE tracker (prototype)

When an enemy readies a known AoE move or starts an AoE spell
(-ga/-ra/-ja), a ring (or cone) of dots is drawn on screen at the
move's radius, with a readout: move, radius, your distance, and
SAFE or DANGER - MOVE. Green ring = you are outside, red = inside.
Unknown TP moves get a default 15y ring labeled approx.

Honest caveat: Windower does not expose the camera, so the ring is
an approximate projection assuming the camera is behind you looking
the way you face when the move readies. The ring is anchored to
the spot where the move readied, so it stays put when you move.
Face your target, calibrate once with `//vana aoe demo`, then
`//vana aoe cal fov|pitch|cam|rot <value>` until it hugs the
ground. The SAFE/DANGER distance readout is exact regardless.

Toggle with `//vana aoe` or the [AoE] footer button.

## The report

Fights start automatically when you, your party, trusts or pets
trade damage with a mob (or it is claimed by your party / your
engaged target) and end after 15 quiet
seconds. You get a post-fight report in chat with a "Coach says"
section, for example:

- Biggest hit was 40% of your HP -> DT/hybrid set for that move
- Enemy cast 6 spells, never silenced -> Silence/Addle/stun
- Enemy buffed itself 3 times, never dispelled -> Dispel slot
- Hate flipped 5 times -> enmity control
- Haste uptime 45% -> reapply sooner
- Average WS at 2400 TP -> WS closer to 1000

Coach thresholds scale with the fight: enemy casts/TP
moves/buffs are judged by rate per minute, low-HP and
3000-TP time by share of the fight, and damage taken /
hate by your share vs the party - so a long fight is
not flagged for counts that were sparse, and the same
rate gets the same verdict at any length. Deaths and
biggest-hit-%-of-HP stay absolute.

The full report and timeline are also saved to
`addons/vanalogs/data/last_fight_<character>.txt`.

## Commands

`//vana` and `//blog` work everywhere `//vana` does below.

| Command | What it does |
| --- | --- |
| `//vana` | Toggle the panel |
| `//vana on` / `off` | Show / hide the panel |
| `//vana report` | Print the current/last fight report |
| `//vana log [n]` | Print the last n timeline events |
| `//vana start` / `stop` | Force fight start / end + report |
| `//vana auto on` / `off` | Auto-report at fight end |
| `//vana live on` / `off` | Live mid-fight alerts |
| `//vana aoe` | Toggle AoE ring tracker |
| `//vana aoe demo` / `ring N` / `cone N` | Test ring/cone on target |
| `//vana aoe cal fov\|pitch\|cam\|rot <v>` | Calibrate ring projection |
| `//vana phase <label>` | Drop a phase marker (Aminon %) |
| `//vana graph` / `graph open` | Export FFLogs-style party DPS HTML (open tries browser) |
| `//vana upload` | Upload last fight to the VanaLogs site now |
| `//vana upload auto on` / `off` | Auto-upload important boss/arena fights only |
| `//vana category <name\|auto\|list>` | Tag category: Ambuscade, Dynamis Divergence, Geas Fete, High Tier BF, Limbus, Master Trials, Odyssey, Omen, Sortie, Exemplar, Other |
| `//vana diff <ve\|e\|n\|d\|vd\|off>` | HTMB/Ambuscade difficulty tag (Very Easy / Easy / Normal / Difficult / Very Difficult). Sticky until cleared, shown on panel/report, retags current/last fight |
| `//vana upload flush` | Send already-queued fights (no re-queue) |
| `//vana upload status` | Last upload result + prune state |
| `//vana upload prune [days\|off]` | Auto-delete uploaded fights older than days (default 5) |
| `//vana ep start` / `stop` / `status` | Exemplar session aggregate: kills/hr (tracked by mob HP hitting 0), EP/hr, party DPS, downtime; stop uploads one session named `Exemplar - <zone> - <top mob> xN`; Buffs tab shows self + party uptime |
| `//vana update` / `update auto on` / `off` | Check GitHub for a newer version now / daily auto-check on load |
| `//vana skin xi` / `plain` | Panel skin: FFXI window look (default) or original; bare `//vana skin` toggles |
| `//vana feature <name> on` / `off` / `list` | Feature toggles (all default on, saved): `bosshp`, `mechanics`, `bestkill`, `partyuptime`, `wseff`, `deathrecap`, `parse` |
| `//vana font <8-20>` | Panel font size (saved, panel resizes; bare shows current) |
| `//vana reset` | Clear the current fight |
| `//vana help` | Command list |

## Party graph (FFLogs-style)

Every fight also tracks you, party, trusts and pets per second.
When a fight ends, `addons/vanalogs/data/graph_<character>.html` is written:
dark report page with a DPS-over-time graph (Total + one line per
member, click legend names to toggle, boss HP% dashed overlay),
and tabs for Damage Done, Damage Taken, Healing, Deaths (with
last-15s recap), Buffs (party buff + debuff uptime), WS
(efficiency) and Timeline (mechanic filter). Table shows amount,
%, active %, DPS and deaths, FFLogs-style. Damage Done rows are
personal DPS (skillchains excluded) plus a Skillchain row with
the party total and an SC closed column per player; share % is
over personal + skillchain, and the Total row reconciles both.

`//vana graph` re-exports the current/last fight and prints the
path; `//vana graph open` also tries to open it in your browser.
The [Graph] footer button exports too. Chart/timeline data lives once in
`data/fight_<character>.json` beside the HTML (the page loads it; keep the
two files together - if your browser blocks reading it from file://, the
page offers a picker). The same JSON shape feeds the site upload.

Aminon / kill-speed analysis: `//vana phase <label>` drops a
phase marker mid-fight (e.g. `//vana phase Aminon 75%`). The
graph and site charts show phase lines + per-phase DPS, a
Timeline tab (mechanics, WS, dispels, silences, stuns, damage
spikes 800+, deaths), idle gaps per player (5s+ dealing no
damage), buff/debuff uptime, WS efficiency, boss HP% overlay,
death recaps, and a compare upload for a second fight file with
kill-speed and per-player DPS deltas. On the charts site,
Compare best kill (or the Best button on a fight row) overlays
the fastest uploaded kill of the same target + category. Open the file in any
browser - it is self-contained, no internet needed.

## The panel

Colored sections at a glance: fight state (IDLE / FIGHT / DONE),
your personal DPS (skillchains excluded)/accuracy/WS, damage taken and biggest hit, hate and HP,
the coach's top recommendations live, and the last events.
Footer buttons: [Report] [Log] [Auto] [Live] [AoE] [Graph] [Feat] [Hide] - click them ([Feat] lists feature toggles).
Drag the panel anywhere else to move it; position is saved.
The panel updates in near-real time (checked ~10x/sec, redrawn
only when something on it actually changed).

Skin: `//vana skin xi` (default) gives the panel the native FFXI
window look - dark navy, pale blue-white frame, serif font, navy
gradient background (`skins/backgrounds/ffxi.png`, same as the
melodiel/stats ffxi skin). `//vana skin plain` is the original
Segoe UI look. The choice is saved. If the background PNG is
missing (auto-update only pulls Lua), the panel falls back to
solid navy with the frame - no warnings, nothing breaks.

## Feature toggles

Each analysis feature can be turned off on its own
(all default on, choices saved):

`//vana feature list`, then e.g. `//vana feature bosshp off`.

- `bosshp` - boss HP% timeline (panel line + graph overlay)
- `mechanics` - mechanic timeline events
- `bestkill` - Compare best kill on the charts site
- `partyuptime` - party buff/debuff uptime sampling
- `wseff` - WS efficiency (panel/report, your WS only)
- `deathrecap` - last-15s death recap
- `parse` - Parse stats per player (accuracy/crit, multi-attack,
  per-ability WS/JA/spell, enfeeble land/resist, defense);
  `//vana feature parse off` stops collecting them, and the
  Parse tab then shows as off for that fight

Jobs: every fight/EP session records job/subjob/level for you
and your same-zone party members, so the charts list shows each
character's job and can filter/sort/group by job.

Panel size: `//vana font 14` (8-20, saved; panel resizes).

## Install

See **Get started (closed beta)** at the top: download from
<https://github.com/darthjohnboy/battlecoach>, copy the
`vanalogs` folder into `Windower/addons/` (files directly
in `Windower/addons/vanalogs/`, no nested folder), set up
`data/upload_config.json` from `upload_config.example.json`,
then `//lua load vanalogs`.

Version 1.13.3. Author: Bruno.

## Auto-upload to the VanaLogs site

With auto-upload turned on (`//vana upload auto on`; it is
off on a fresh install until your key is configured), important
fights upload themselves to the VanaLogs site charts
page when they end, so Aminon kills are just there to graph and
compare - no file hunting. Auto-upload needs the fight to last
at least 30 seconds; shorter fights stay local unless you force
them with `//vana upload`. Auto-upload covers named bosses
(Sortie, Odyssey, Dynamis Divergence, Geas Fete, Limbus)
and arena content (Omen, High Tier BF, Ambuscade, Master Trials); EP/trash chains stay
local. Categories auto-detect from boss name + zone, or tag one
yourself with `//vana category sortie` (clear with
`//vana category auto`; tagged fights auto-upload).
HTMB/Ambuscade difficulty is auto-detected on entry: the game
prints "Current difficulty level: Very difficult." in chat (and
sends it in the entry packet), and the addon tags the fight and
announces it. Manual override still works - `//vana diff d`
(ve/e/n/d/vd) sticks across runs until `//vana diff off`,
shows on the panel and report, and the charts/beta site show a
[D] badge with a difficulty filter (best-kill compare matches
difficulty too). If a fight starts untagged (Ambuscade entry
wording is unconfirmed), the addon prompts once per fight -
`//vana diff prompt off` silences it, and
`//vana diff clearzone on` clears the sticky tag when you zone
out of the arena. Tagging right after a kill also retags that
fight, so `//vana diff vd` then `//vana upload` fixes a log
that went up untagged.
`//vana upload` forces any last fight up regardless,
`//vana upload auto off` stops auto-upload, and
`//vana upload status` shows the last result. On the charts
page, category tabs filter the list (Other/Exemplar hidden by default),
with search, player filter, sort (newest / fastest kill / DPS /
target) and grouping by target, date or category.

How it works: the addon queues the fight in
`data/upload_queue/` and launches a hidden helper
(`Upload-VanaLogs.ps1`), which sends it to VanaLogs's
own receiver (the `url` in your config). Your private player
key is read on your PC from VanaLogs's own
`data/upload_config.json` - per character from the `keys`
map, so multibox alts each upload under their own name/key -
and checked by the receiver before anything is stored.
Nothing is read from any XIchecklist config. The key is
never printed and never goes on the website or in the fight file. Fights that fail
to send stay queued and retry on the next upload, on addon
load, or with `//vana upload flush`. Uploaded
fights move to `data/upload_queue/_sent/` and are auto-pruned
after 5 days (on load and on each upload) so the folder does
not grow forever - queued fights are never pruned.
`//vana upload prune 10` changes the window,
`//vana upload prune off` keeps them.

## Auto-update

VanaLogs updates itself from GitHub
(`darthjohnboy/vanalogs-addon`, falling back to the
legacy `darthjohnboy/battlecoach` name - both are checked
and the newest version wins): a daily check runs about
15 seconds
after load, and `//vana update` checks right away
(`//vana update auto off` stops the daily check). Your
settings, upload config/key and fight data are never touched.
When a newer version lands, the addon reloads itself.

The upload helper (`Upload-VanaLogs.ps1`) updates itself
separately: at most once a day, before uploading, it checks
GitHub for a newer helper, verifies the download, keeps the old
one as `Upload-VanaLogs.ps1.bak`, and restarts itself once
with the new version. If anything about the update fails -
offline, bad download, anything - it just uploads with the
current helper instead; an update problem never blocks an
upload. Don't want that? Set `"helper_auto_update": false` in
`data/upload_config.json` and update the helper by hand from
GitHub. One catch: helpers older than 1.12.0 can't self-update,
so getting to 1.12.0 is still a manual download - after that it
looks after itself.

## Privacy - who shows up in uploaded logs

Uploaded fights are **public**: anyone can view them on the
site, no account or key needed. A log shows everyone who was in
the party/alliance for that fight - character names, jobs, and
their damage, healing, buffs and deaths - not just the person
who uploaded it. Trusts and pets show up too. If you group with
someone who has auto-upload on, assume the fight will be posted.

Don't want a fight posted? Ask the uploader not to upload it
(`//vana upload auto off` stops their auto-uploads), or don't
group for content you know gets uploaded. Honestly, there is no
in-game switch that hides you from someone else's log - the
addon records the whole party, and only the uploader controls
whether it goes up.

Want a log that involves you removed? Ask Darthjohnboy
in game, on Discord or on FFXIAH, with the target and roughly
when it happened. Darthjohnboy and Stoutheart are the delete admins -
they can delete any log - and removal requests are handled
within 7 days. Your own upload key can't delete logs (that's
deliberate, so a leaked key can't wipe the board); ask Darthjohnboy.

## Credits

Parse-stat classification tables adapted from Parse v1.64 by Flippant (F.R), BSD 3-Clause (Copyright 2013-2016, F.R). No endorsement implied.
