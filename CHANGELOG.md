# Changelog

## 1.14.1

- **Pets are never obscured on the site.** Party entries for
  pets (luopan, avatar, jug pet, automaton, wyvern) now export
  `pet: true`, detected via the owner's pet, and the receiver
  skips those names when masking unrevealed players. Needs
  receiver redeploy (2027-01-01g).
- Fixed fight JSON export shifting fields after `dot_est`
  (missing `dot_detail` placeholder in graph.lua).

## 1.14.0

- **Estimated DoT damage.** The game sends no tick packets,
  so Helix, Dia/Bio, Poison and elemental debuff
  (Burn/Choke/Shock/Rasp/Frost/Drown) ticks are estimated
  and labelled "est. DoT" on the site and local graph,
  included in Damage Done totals. Helix tick = initial hit
  (cap 9,999) every 10s, duration capped at 180s; Helix II
  overwrites I, I does not overwrite II. Others tick every
  3s at conservative flat values (elemental 5, Dia 1/2/3,
  Bio 3/8/9, Poison 25, Poison II 50 — caster skill unknown,
  below documented 500-skill values) for base durations;
  Dia/Bio priority and elemental negation respected.
  Per-spell breakdown exports as `dot_detail`. Receiver
  redeploy required to accept `dot_est`.

## 1.13.9

- **Boss fights keep the boss's name.** The hate tracker used
  to rename the fight after whatever mob was engaged last, so
  adds and pets stole the title (Triboulex logged as Malicious
  Spire, Ark Angel MR as Ark Angel's Tiger) and polluted the
  boss HP timeline. Now the title only changes when a known
  boss promotes over an add/pet title, boss HP samples only
  the titled boss (add samples from before a promotion are
  dropped), and a possessive pet title resolves to its owner.
  The site also corrects the detail-page title on older
  uploads from the majority boss-HP name; list rows keep the
  stored title until re-upload. Receiver meta derives the
  same corrected title at upload (needs redeploy).
- Timeline events export their AoE `hits` count again (the
  v1.13.8 condense counted hits but graph.lua never wrote
  them into fight.json, so the site could not show ×N).

## 1.13.8

- **AoE enemy moves condense to one timeline line.** One action
  packet hits every friendly, so an AoE like Havoc Spiral logged
  the same mechanic event per hit and flooded the timeline.
  Same mob + move within 2 seconds now merges into a single
  event: damage summed, hit count kept (`hits`), shown on the
  site as "uses Havoc Spiral ×6 hits". The site condenses
  older uploads the same way, so existing logs clean up too.

## 1.13.7

- **Queued fights auto-start the upload helper again.** The
  helper was only launched when a new fight queued, so fights
  already in `data/upload_queue/` - recovered from
  `data/fight_archive/`, queued while auto-upload was off, or
  left behind by a failed run - sat there until the next fight
  or a manual `start_upload.vbs` double-click. Now the helper
  starts on addon load when the queue is non-empty, when
  `//vana upload auto on` is run with fights queued, and on
  the new `//vana upload flush` (sends the queue without
  re-queueing the last fight). The helper's lock still keeps
  multibox clients from double-sending.
- Auto-update (addon + helper) now points at the current
  `darthjohnboy/vanalogs-addon` repo, legacy `battlecoach`
  second. It previously listed `darthjohnboy/vanalogs`, which
  is the site repo and holds no addon files.

## 1.13.6

- **No more silent boss loss.** Six of eight Sortie bosses never
  queued because auto-upload was off for the character (per-
  character setting overriding the global on), and nothing said
  so: fight end only chatted on success, and the auto-off warning
  was suppressed while the upload config was also broken. Now an
  important fight that does not queue says `NOT uploaded: <why>`
  at fight end, the auto-off warning fires regardless of config
  state, and important fights are archived to
  `data/fight_archive/` (newest 30) so a missed upload can be
  recovered by copying the file into `data/upload_queue/`.

## 1.13.5

- **Phantom-fight fix.** An unclaimed boss casting a self-buff
  (e.g. Haughty Paladin Protect IV pre-pull) counted as a pull
  and started a 1-second, zero-damage fight, which then queued
  and was rejected by the receiver (duration under the 10s
  minimum), retrying on every helper run. Enemy casts/TP moves
  that target nobody friendly now only count for tracked/claimed
  mobs; fights under 10s are never queued (even forced); and the
  helper parks receiver validation rejections in
  `data/upload_queue/_rejected/` instead of retrying forever.

## 1.13.4

- Auto-upload gate lowered from 45s to 30s: plenty of bosses
  die in ~30 seconds and were being skipped. Manual
  `//vana upload` still forces shorter fights; receiver
  validation minimum (10s) unchanged.

## 1.13.3

- **Upload config migration fix.** The standalone
  `data/upload_config.json` (own receiver url + keys) could be
  lost in the battlecoach -> vanalogs folder rename, with an
  old combined/legacy config landing in its place and every
  upload failing "no key configured". First load and the
  upload helper now score configs: a standalone config always
  wins and is never overwritten by a legacy one; a legacy or
  missing config is repaired from a standalone copy still in
  `../battlecoach/data/` or `../battlecoach_old/data/` (legacy
  kept as `upload_config.json.legacy.bak`). Settings and queued
  fights migrate per-file, missing only, from either old folder.
- Auto-upload sanity: if uploads are configured but
  auto-upload is off for this character on an existing install,
  the addon says so once per load with the exact command
  (`//vana upload auto on`). It never flips the toggle itself -
  uploads stay opt-in.

## 1.13.2

- Weaponskill + skillchain events in the fight timeline
  (time, player, WS, damage, TP where observable; SC name,
  damage, closer), distinct rows on the site. Timeline tail
  capped at 300 events so long EP sessions stay lean.

## 1.13.1

- **Addon folder renamed: `battlecoach/` is now `vanalogs/`**
  (`vanalogs.lua`, `Upload-VanaLogs.ps1`, `//lua load vanalogs`).
  Nobody had downloaded the old folder yet, so no legacy path
  is kept. Coming from an existing `battlecoach` install?
  Drop `vanalogs` beside it and load it - on first load, if
  `vanalogs/data/` has no settings or `upload_config.json`
  yet, your `settings*.xml`, `upload_config.json` and queued
  fights (`upload_queue/`, incl. `_sent/`) are copied over
  from `../battlecoach/data/`. Copy only, nothing overwritten,
  old folder left untouched to delete by hand.
- `//vana` is now the main command (help/chat/docs say
  `//vana`); `//coach`, `//blog` and `//battlecoach` remain
  as aliases. Auto-update manifest and the helper's
  self-update now point at the `vanalogs/` paths (both GitHub
  repo names still tried).

## 1.13.0

- **Renamed: BattleCoach is now VanaLogs** - "Battle logs and
  coaching for Final Fantasy XI". Display name only: the panel
  title, chat prefix, report header, graph page and docs now
  say VanaLogs. Nothing you have set up changes - the addon
  folder, file names, settings and `data/upload_config.json`
  keep the legacy `battlecoach` name (`//lua load battlecoach`
  as before), and `//coach` / `//blog` work exactly as they
  did. New `//vana` alias for the same commands.
- Auto-update is rename-proof: the addon checks both GitHub
  repo names (`darthjohnboy/battlecoach` and
  `darthjohnboy/vanalogs`) and takes the newest version, and
  the upload helper (now v1.13.0) does the same for its own
  self-update - so updates keep working before and after the
  repo itself is renamed, redirect or no redirect.

## 1.12.9

- Long EP session memory fix (Lua memory error spam):
  party buckets now roll up tiered (1s for 5 minutes, 15s
  to 30 minutes, 60s beyond) instead of 5s forever, the
  active-second bucket table is gone (counter only), EP
  downtime is tracked incrementally instead of rebuilding
  an active-second table every panel tick, mob/hate
  tracking prunes after 3 minutes, and timeline/WS/graph/
  death lists cap tighter. Simulated 4-hour session:
  bucket keys 134,688 -> 16,872, bucket memory ~6.7MB ->
  ~1.0MB, totals exact. Snapshot writes stream in chunks
  after trimming. Action/prerender handlers are pcall-
  guarded: an error auto-trims session data and prints at
  most once a minute instead of spamming every frame.

## 1.12.8

- Skillchain damage is now separate from personal DPS.
  Personal dealt/DPS (panel, report, party rows, EP
  sessions, WS efficiency total/avg/dmg-per-TP) never
  includes skillchains - unlike parsers that fold SC into
  the closer, closing a big chain no longer inflates your
  DPS. The local graph's Damage Done table shows a
  Skillchain pseudo-row with the party total, an
  "SC closed" column for what each player closed, share %
  over personal+SC, and a Total row that reconciles
  personal + SC. The chat report gets a "Party skillchains
  xN for X (separate from personal DPS)" line. Fight JSON
  adds `"sc_separate":true` plus top-level party
  `sc_damage`/`sc_count` (per-player `sc_damage`/`sc_count`
  still mean SC closed, and each WS row keeps its `sc`
  field); EP session JSON carries the same fields. A
  mid-fight snapshot from before the update has its SC
  backed out of dealt totals on restore.

## 1.12.7

- Coach thresholds scale with fight length and party size
  instead of using absolute counts, so a 3-minute and a
  12-minute fight at the same rate get the same verdict and
  sparse counts over a long fight no longer flag. Enemy
  casts (1.0/min), TP moves (1.3/min), enemy buffs
  (0.7/min), hate flips (1.0/min), debuffs landing on you
  (0.7/min) and your debuffs resisted (1.0/min) are rates
  with small minimum counts for short fights; time under
  30% HP and time sat at 3000 TP are shares of the fight
  (5%+, minimum 10s/15s); weapon-skill misses are a share
  of WS fired (15%+, minimum 2); key-buff uptime already
  was a percentage and now also needs sampling to cover at
  least half the fight. Damage taken share and hate time
  share are judged against your even 1/N party split:
  eating 2.5x your share flags sustained intake at
  100/sec instead of 150/sec, half your share (party-wide
  AoE) needs 200/sec, and hate flips only flag when hate
  actually sat on you beyond your share. Deaths and
  biggest-hit-%-of-HP stay absolute. Coach lines show the
  observed rate/share; panel wrap and chat report unchanged
  in shape. Anchors are the old thresholds read as a
  ~3-minute fight, so typical-length verdicts are unchanged.

## 1.12.6

- **Action required if you upload: BattleCoach config is fully
  standalone now.** The addon and upload helper no longer read
  anything from an XIchecklist config - keys and the receiver
  URL live only in BattleCoach's own
  `data/upload_config.json`. Per-character keys go in a `keys`
  map (`"keys": {"YourName": "your key", "YourAlt": "..."}` -
  one entry per character that uploads from this PC, multibox
  included; the old single `player` + `key` pair still works
  for one character), and `url` is the BattleCoach receiver
  URL Darthjohnboy gives you. If your config still has an
  `xichecklist_config` line: move your key(s) into `keys`, set
  `url` to the new receiver URL Darthjohnboy gives you, and remove
  the `xichecklist_config` line - the addon shows these exact
  steps in game once per load (with auto-upload on) until the
  config is complete, and the helper says the same in its
  status line. Queued fights are kept and retry once the
  config is fixed; nothing uploads as the wrong character.
  `upload_config.example.json` shows the new shape
  (placeholders only).

## 1.12.5
- Long-session freeze fix: the mid-fight reload snapshot serialized the whole fight table every 10 seconds (380KB after a long session, on every multibox client at once). It now writes at most every 60 seconds, staggered per character, from a slim copy (timeline/WS/graph tails capped, old party buckets coarsened in the snapshot only) - totals and counters stay exact, reload restore still works, unload still saves at once. Weapon-skill lists are tail-capped with exact counters, capped lists batch-trim instead of shifting every insert, and fight-end JSON is built once instead of twice in the same frame.

## 1.12.4

- Performance pass (multibox load): party membership is cached
  and refreshed at most once a second (zone/party change
  invalidates) instead of scanning get_party() on every action
  packet. The panel re-renders only when something it shows
  actually changed, and coach recommendations are cached until
  their inputs change - live alerts still fire immediately.
- Long fights/sessions: per-second damage buckets older than
  10 minutes roll up into 5-second buckets, so memory and the
  mid-fight snapshot stop growing linearly forever. Graph and
  JSON totals are unchanged; only the old tail's resolution
  drops.
- Graph data stored once: `graph_<character>.html` now loads
  chart/timeline data from `fight_<character>.json` beside it
  instead of embedding two extra copies of the buckets. Keep
  the two files together; if your browser blocks reading the
  JSON from file://, the page offers a picker for it. Tables
  still render without it.

## 1.12.3

- Coach panel lines wrap in full: top recommendations now word-wrap
  to three panel lines instead of truncating after two
  ("...and nobody in the party.." cut the meaning off). Longest
  coach wordings tightened so every recommendation fits; plain
  skin wraps at a narrower width than xi. Full text was always in
  the chat report - this is panel display only.

## 1.12.2

- Multibox cross-contamination fix: the live-fight snapshot is
  now per character (`data/live_fight_snapshot_<character>.lua`,
  character name stamped inside; a mismatched stamp is refused).
  The old shared snapshot let one client restore and report
  another client's fight after a reload - that legacy file is
  discarded on load and never restored. `//coach reset` clears
  only your own snapshot.
- Settings are per character too
  (`data/settings_<character>.xml`, seeded once from the old
  shared `settings.xml`): sticky difficulty/category, toggles
  and panel position no longer bleed across clients or clobber
  each other on save.
- Same class, same fix: `last_fight_<character>.txt`,
  `graph_<character>.html` and `fight_<character>.json` are
  per character now instead of one shared file every client
  overwrote. The upload queue stays shared by design (filenames
  and fight JSON are stamped with the recording character, and
  the helper uploads each under that character's key); the
  upload status line now names who the uploads were for.

## 1.12.1

- Cloud of Darkness (HTMB, Reisenjima Sanctorium) was labelled
  Master Trials because that arena is also Heroines' Combat II's.
  HTMB bosses that appear in no Master Trial (Cloud of Darkness,
  Shinryu, Lady Lilith, Cait Sith, Fenrir, Diabolos, Tenzen,
  Shantotto, Maat, Avesta, Promathia, avatar Primes) now outrank
  the arena-zone rule; shared bosses (Ark Angels, Alexander,
  Odin, Bahamut, Shadow Lord, Omega/Ultima) still follow the
  Master Trial combo + zone rules, so true Master Trials are
  unchanged.

## 1.12.0

- Upload helper self-update: `Upload-BattleCoach.ps1` checks
  GitHub at most once a day for a newer helper version,
  verifies the download (version marker, size, parses as
  PowerShell), keeps the old script as
  `Upload-BattleCoach.ps1.bak`, restarts itself once and carries
  on uploading. Any update failure just uploads with the
  current helper - it never blocks an upload. Opt out with
  `"helper_auto_update": false` in `data/upload_config.json`.
  Helpers older than 1.12.0 can't self-update, so that first
  step up is still a manual download.
- Docs/site consistency pass: auto-upload threshold is 45s in
  code and docs alike (the dead `upload_min_secs` setting is
  gone), Parse toggle (`//coach feature parse on|off`, default
  on) listed with the other feature toggles.
- Privacy note in the README and on the site (About / Privacy,
  footer, charts): uploaded logs are public and show the whole
  party (names/jobs/damage), removal requests go to Darthjohnboy
  (Darthjohnboy), delete admins are Darthjohnboy + Stoutheart, removal
  within 7 days, and there is no switch that hides you from
  someone else's log.
- Difficulty auto-detect (Darthjohnboy was right - it IS stated on
  entry): the exact "Current difficulty level: Very difficult."
  chat line, the Walk of Echoes "Entering ...: Very Easy." line,
  and the 0x005C entry packet now tag HTMB fights automatically
  and announce in chat. The old loose substring matcher (which
  could false-tag from player chat) is gone. Manual
  `//coach diff` remains the override; untagged HTMB/Ambuscade
  fights prompt once (`//coach diff prompt off` silences,
  `//coach diff clearzone on` clears the sticky tag on zoning
  out). Ambuscade entry wording is unconfirmed - the prompt is
  the fallback there.
- Updater robustness: downloads are verified (non-empty, parses,
  version marker matches) before anything is swapped, every file
  is backed up to `.bak` first, any failure rolls everything
  back and retries on next load instead of waiting a day.
- Reloading mid-fight no longer loses the fight: a snapshot is
  saved every 10s and restored on load if under 10 minutes old
  (`//coach reset` discards it).
- Existing installs get a one-time notice listing the noise
  toggles (live alerts / auto report / AoE / auto-upload) with
  their commands; nothing is changed for you.
- Party jobs are rebuilt from the current party at fight start,
  so stale names from earlier groups no longer ride along.
- Footer buttons fixed: [Graph] had a ~9px click zone and every
  button sat right of its label; click zones now derive from
  the rendered footer text in both skins.
- Receiver (needs the Code.gs redeploy to go live): fight list
  is cached and invalidated on upload/delete, and the list now
  returns everything retention keeps (200 total / 50 per player,
  was capped at 100). Unauthenticated `askpending` returns only
  a count - no ids, players or timestamps - and player keys are
  accepted in POST bodies only, never in URLs.

## 1.11.0

Beta-hardening release: the P0 fixes from the pre-beta audit.

- Party buff/debuff uptime now populates for party members, not
  just you: the addon reads the party buff packet (0x076) into a
  per-member buff cache. Buff uptime is deduped and clamped, so
  no more >100% or double-counted buffs.
- Add/spike coaching no longer double-fires or credits the
  wrong person: duplicate add/spike events are deduped, calls
  only fire when you're actually involved in the fight, and
  pet damage/events credit the pet's owner.
- Fight duration is stamped correctly on the report/upload, so
  DPS math uses the real fight length.
- Coach calls are party-wide and job-aware: dispel/silence/
  stun/Addle advice is gated to jobs that can actually do it,
  and tank wording only goes to the tank.
- Fresh installs start safer: the AoE ring and auto-upload are
  off by default (existing settings are kept). If auto-upload
  is on but `data/upload_config.json` is missing or still has
  placeholder player/url/key, the addon says so in game once
  per load with the exact fix instead of silently queueing
  fights that can never send.
- Receiver (needs Darthjohnboy's Apps Script redeploy): uploads are
  validated strictly - malformed fights are rejected, not
  silently coerced; 30 accepted uploads per player per day;
  repeated bad-key attempts lock that player out for a while;
  retention keeps the newest 200 fights total and at most 50
  per player, so one uploader can't push everyone else out.
- Deleting a log now needs a separate admin delete key
  (`DELETE_KEY_<player>`, different from the upload key), so a
  leaked upload key can't delete logs. The site's delete prompt
  says which key it wants.
- Site: all uploaded-fight text is escaped/coerced before it
  renders (no script injection via crafted fight data);
  Rankings are grouped by target + category with % of best,
  Other/Exemplar stay off the DPS board, and the same fight
  uploaded from two clients (multibox) is deduped. Join Beta
  tab now walks through key -> install -> config -> load ->
  check the site in 5 steps.
- README onboarding at the top (download, install, key,
  config, defaults) and UPLOAD_SETUP split into the beta-user
  path vs Darthjohnboy's receiver surgery.

## 1.10.8

- WS tab no longer empty on the other client's upload: every
  friendly's weapon skills are tracked (`ws_all` in fight.json,
  Who column on site/local graph; TP still self-only). Site
  rebuilds WS rows from timeline events for older uploads.
- Skillchain damage credited once: the same SC add-effect
  rides every participant's action (closer WS + wyvern breath),
  which double-counted SC in totals/Parse/timeline. Deduped by
  target+amount+message within 3s. Timeline now names the
  chain (e.g. `Light (Stardiver)`) instead of showing the
  closing WS as the skillchain; site dedupes/labels old rows.
  Pet-closed chains credit the owner, not the wyvern: breath
  packets often land before the master's WS packet, so Rygor
  was taking Darksyn's chain. Breath damage itself stays on
  the pet; only the skillchain moves to the owner.

## 1.10.7

- Ambuscade difficulty uses the same tag: `//coach diff
  ve|e|n|d|vd` now exports on Ambuscade fights too (panel,
  report, upload message, fight.json, site [VD] badge +
  difficulty filter, best-kill same-difficulty compare).
  Sticky/retag/off behaviour unchanged.

## 1.10.6

- HTMB difficulty tag: the client does not expose the chosen
  battlefield difficulty (no mob level, no entry chat line), so
  `//coach diff ve|e|n|d|vd` sets a sticky tag (Very Easy /
  Easy / Normal / Difficult / Very Difficult) before entering;
  it also retags the current/last fight, so tagging right after
  a kill + `//coach upload` fixes that log. `//coach diff off`
  clears, bare `//coach diff` shows the current tag. Panel shows
  [D] next to the target (and the sticky tag while idle), report
  header and upload message carry it, fight.json exports
  `difficulty` on High Tier BF fights only. If a system line
  ever names the battlefield difficulty it is auto-detected
  (restricted to difficulty/battlefield lines so chat cannot
  false-tag). Receiver meta stores difficulty (needs Apps
  Script redeploy); charts + beta site show a [D] badge, add a
  difficulty filter (incl. Untagged), search matches it, and
  Compare best kill only matches the same difficulty. Already-
  uploaded HTMB logs stay untagged - retag + re-upload to fix.

## 1.10.5

- Damaging job abilities no longer file as weapon skills.
  Jump/High Jump/Spirit Jump/Soul Jump (and Weapon/Shield Bash,
  Quick Draw, Chi Blast, etc.) arrive as category 3 like a WS,
  but the packet param is a job ability id - looking it up in
  weapon_skills/monster_abilities first misnamed them by ID
  collision (Jump 66 = Gale Axe, High Jump 67 = Avalanche Axe,
  Spirit Jump 260 = Lamb Chop, Soul Jump 293 = Whistle Call in
  the Darksyn AATT logs). Category 3 packets are now classified
  by action message (ability vs weapon-skill messages): jumps
  show under their real names as JA timeline events, tally in
  Parse JA (they were missing there), and no longer pollute WS
  efficiency with TP they never spent. Already-uploaded fights
  keep the false WS rows - delete/re-upload to correct them.

## 1.10.4

- Category fix: Ark Angel TT (and the other Ark Angels / Divine
  Might) in La'Loff Amphitheater filed as Master Trials instead of
  High Tier BF - 'ark angel' was in both boss lists and Master
  Trials was checked first. Classification now checks Master Trial
  combinations first (Crystal Paradise = Ark Angels + Kam'lanaut /
  Eald'narche, Sealed Fate = Arch-Ultima + Arch-Omega, Black and
  White = Alexander + Odin, Unafraid of the Dark = Shadow Lord +
  Beastmen leader, Wings of War = Chaos + Bahamut, Oathsworn Blade
  = August + Teodor, Heroines' Combat II), then the arena zone
  (La'Loff = High Tier BF, Escha = Geas Fete, Temenos/Apollyon =
  Limbus, Ra'Kaznar Inner Court / Reisenjima Sanctorium / Garden
  of Ru'Hmet = Master Trials), then boss names. Audit fixes in the
  same pass: Warder of Courage / Tumult Curator / Absolute Virtue /
  Pandemonium Warden / Jailer of Love / Kouryu are Geas Fete, not
  Master Trials; Triboulex is Sortie-only (was also Odyssey);
  short Omen names (Ou/Fu/Gin/Kei) no longer substring-match inside
  other names ('ou' in 'courage'); old Dynamis no longer files as
  Dynamis Divergence; avatar Prime HTMBs and Escha gods added.
  Already-uploaded fights keep their stored category - delete and
  re-upload (//coach upload) any misfiled log you want corrected.

## 1.10.3

- WS efficiency fixed on EP sessions: it always exported empty
  (count 0) because self weapon skills landed in the per-mob
  fight, which resets each chain, and the session export carried
  a fresh empty WS list. Sessions now aggregate your WS (name,
  damage, SC, pre-fire TP, interval) across the whole session,
  so the WS tab shows count / avg dmg / dmg per 1000 TP / held
  2000+ like a normal fight. Also: one WS row per use, not per
  target hit - an AoE WS no longer counts once per mob with TP
  already spent on the later rows. Charts WS tab falls back to
  parse WS totals (no TP) for pre-1.10.3 session uploads instead
  of showing blank.

## 1.10.2

- Multibox upload fix: each fight is stamped with the character
  who recorded it (`uploader`), the queue filename includes that
  character (same-fight clients no longer overwrite each other),
  and the helper uploads under that character using their own key
  from the XIchecklist config (`Characters.<name>.key`). Alt
  fights no longer land under the main character. A character
  with no key configured fails loudly in upload status instead of
  uploading as someone else.

## 1.10.1
- Panel updates in near-real time: prerender re-renders at ~10Hz (was every 0.5s), but the panel text object is only touched when the text or visibility actually changed, so hate/HP/DPS/events land within ~0.1s with no redraw cost while nothing changes. Skin frame/picture sync still runs every render tick (key-cached) so dragging stays glued.

## 1.10.0
- Parse stats integrated per player (all of Parse v1.64): melee/ranged accuracy + crit rate + avg hit/crit by hand, multi-attack rounds 1-8 per hand (swings/round; killing blow truncates a round, blinked/parried strikes and kicks not counted), WS/JA/spell/magic-burst per ability (uses per target hit, damage, avg, max, misses), enfeeble land/resist per spell, additional-effect damage, spike/counter damage (incl. Retaliation subset + denominator while the buff is up), skillchain totals, and defense: incoming, evade, parry, block, intimidate, absorb with hierarchy denominators. Miss/defense-only players get entries too; EP sessions aggregate the same way. Additional-effect and spike damage now credit the friendly's dealt total like skillchains. fight.json carries a `parse` block per party member; Parse tab on charts + battlecoach site + local graph. Toggle `//coach feature parse on|off` (default on). Classification tables adapted from Parse v1.64 by Flippant (F.R), BSD 3-Clause, with attribution in code/README/site.
- Skillchain message gaps fixed: 302 (Cosmic Elucidation), 398 and 732 (Universal Enlightenment) now count as skillchains.

## 1.9.2
- Skillchain damage now visible: it was already credited to the closer's damage total, but never showed as its own event or column. Addon emits `skillchain` timeline events (closer + closing WS + amount, fights and EP sessions), per-player `sc_damage`/`sc_count` in fight.json, and self skillchain totals now count spell/JA-closed chains too. Site + local graph damage tables gain a Skillchain column (amount x count, with total); charts timeline gets a skillchain filter.

## 1.9.1
- Job capture: fight + EP session record job/subjob/level for you (get_player) and party/alliance (0x0DD/0x0DF packets, same-zone members; get_party has no jobs). fight.json carries `self_job`, `jobs` by player, per-party-member job fields; receiver meta stores uploader job/sub/levels + `party_jobs`. Charts: character rows show job, party jobs listed, job filter dropdown, sort/group by job (and player), search matches jobs, damage table + subtitle show jobs. Local graph table shows jobs too.

## 1.9.0
- Feature toggles: `//coach feature <name> on|off|list` (aliases boss/mech/best/buffs/ws/death), all default on, persisted in settings, [Feat] footer button lists them. Features: boss HP% timeline (sampled on change/5s, panel line, dashed overlay + hover on site/local graph), mechanic timeline (enemy ready/cast/use, self-buffs, debuffs landing, hate flips; site Timeline filter), compare best kill on charts site (button + per-row Best, fastest uploaded same target+category), party buff/debuff uptime (debuffs split out by player in Buffs tab), WS efficiency (dmg/1000 TP, avg dmg/TP, held 2000+ count, intervals; panel/report/WS tab), death recap (last 15s damage/heals/debuffs per death, report + Deaths tab). fight.json carries boss_hp/party_debuffs/ws_efficiency/features/death recap.
- Panel font: `//coach font <8-20>` persisted, panel resizes (bare shows current, clamped).

## 1.8.6
- Buffs tab fixed: EP sessions now aggregate buff uptime across the whole session (was empty - session carried no buff_secs), and party/alliance buffs are sampled from get_party() alongside your own, in fights and EP sessions. fight.json exports `party_buffs` by player; charts + local graph Buffs tab group uptime by player. Trust buffs may not be reported by the client.

## 1.8.5
- EP session naming: uploaded session target is now `Exemplar - <zone> - <top mob> xN` (was generic `Exemplar session`); session object carries top_mob/top_mob_kills. Charts list: character name + date/time prominent in first column, session kills + kills/hr bold in the row; legacy `Exemplar session` rows display with zone/top-mob folded in.

## 1.8.4
- XI skin: panel now defaults to the native FFXI window look matching the melodiel/stats ffxi skin - dark navy panel, pale blue-white 2px frame, Times New Roman, navy gradient background picture (`skins/backgrounds/ffxi.png`), XI palette. `//coach skin xi|plain` switches (bare toggles), saved in settings. Missing background PNG or images library falls back silently to solid navy + frame (auto-update pulls Lua only, so the PNG ships in the zip / manual upload). Frame + picture stay glued to the panel while dragging and hide with it.

## 1.8.3
- Local prune: uploaded fights in `data/upload_queue/_sent/` auto-delete after 5 days (on load + on each upload queue; age from the fight-start epoch in the filename). Queued/pending fights are never pruned. `//coach upload prune [days|off]` configures it (default 5, off = keep), `//coach upload status` shows prune state + last removed count.

## 1.8.2
- EP kills/hr fixed: kill detection now tracks every enemy the party is fighting and counts it when its HP hits 0 / entity status goes dead (polled in prerender), instead of relying only on the death action-message - which could arrive after the mob entity despawned, failing the enemy check and losing the kill. Death message kept as a deduped fallback (15s window, tracked name survives despawn). Panel EP line shortened so kills/hr fits.

## 1.8.1
- Tagline changed to: because right now, Mr might be better than you

## 1.8.0
- GitHub auto-update like melodiel/stats: shared `updater.lua`, daily check ~15s after load (multibox lock, one client claims the day), `//coach update [check|auto on|off]`. Manifest `update.txt` at repo root lists the Lua files only (battlecoach/aoe/graph/updater) - config, keys, data and the upload helper are never auto-updated, and the updater refuses non-Lua manifest entries. Downloads stage to .upd-tmp, syntax-check, keep .bak, then reload. State-file parser fixed vs the shared copy (`%w+` never matched `last_check`, so the daily stamp never loaded). Needs the public `darthjohnboy/battlecoach` repo; until it exists the daily check stays silent and manual check reports the failure.

## 1.7.0
- Exemplar session aggregate: `//coach ep start|stop|status` sums the whole EP chain (party DPS buckets, kills + kills/hr, your EP + EP/hr from chat gain lines incl. campaign bonus, downtime = seconds with no party damage + longest gap) and uploads ONE Exemplar session on stop instead of per-mob fights. Panel shows a live EP session line. fight.json carries a `session` object; receiver meta stores session/kills/EP so the charts list shows [SESSION] rows (visible in All) with kills/EP/downtime, and the report subtitle shows session stats.
- Charts page restyled FFLogs-like: dark panels, centered legend with colored dashes (click to toggle), right-side DPS axis, hover crosshair + tooltip (time, Total and each shown line's DPS at that second), grid table with colored amount bars, %/amount (m/k), active %, DPS.

## 1.6.0
- Categories + upload filter: Ambuscade, Dynamis Divergence, Geas Fete, High Tier BF, Limbus, Master Trials, Odyssey, Omen, Sortie, Exemplar, Other. Auto-detect from named boss + zone; `//coach category <name|auto|list>` manual tag. Auto-upload only important named-boss/arena fights (20s+); EP/trash chains stay local, `//coach upload` forces any fight. fight.json + receiver meta carry category/zone. Charts page: selectable category tabs (Other/Exemplar hidden by default), search, player filter, sort newest/fastest/DPS/target, group by target/date/category.

## 1.5.2
- Upload status now translates the receiver's Drive-permission exception into the fix: run listFights once in Apps Script and allow Drive, then //coach upload. Queued fights retry; nothing is lost. (Helper/key/POST were fine - the Apps Script web app had never been granted the Drive scope it needs to create the BattleCoach Fights folder.)

## 1.5.1
- Live alerts no longer fire on interrupted readying/cast packets: ability ID 0 (e.g. mob died mid-ready) is suppressed entirely instead of alerting 'STUN? ... readies WS 0'. Unresolved nonzero IDs alert generically ('readies a TP move' / 'casting a spell').

## 1.5.0
- Auto-upload to checklist charts: fights 45s+ queue at fight end and a hidden helper (Upload-BattleCoach.ps1 via start_upload.vbs, XIchecklist autosync pattern) POSTs them to the Apps Script receiver, which checks the private player key (read on-PC from data/upload_config.json or the XIchecklist config) and stores fights in Drive. Charts page lists uploaded fights with View/Compare. `//coach upload [now]`, `//coach upload auto on|off`, `//coach upload status`. Short fights skipped unless forced; failures stay queued and retry.

## 1.4.0
- FFLogs-style party graph: per-second damage buckets for you/party/trusts/pets, self-contained HTML report (data/graph.html, auto-written at fight end) with Total + per-member DPS lines (legend toggle), Damage Done/Taken/Healing/Deaths/Buffs tabs, amount/%/active/DPS/deaths table. `//coach graph [open]`, [Graph] footer button.

## 1.3.7
- Panel font bigger and cleaner: Segoe UI 12 (was Consolas 10), padding 8. One-time settings migration so saved config picks it up; footer button hitboxes recalibrated for the proportional font.

## 1.3.6
- Hate holder fixed: panel no longer stuck on 'on: ? flips 0' in EP chains. Hate now follows the current mob (engaged/target/last active, not the first mob of the chain) and falls back when target_index is 0: mob's last victim, then claim holder, then last attacker, tagged (last hit)/(claim)/(last atk) in the panel. Flips/on-you time only count reliable sources.

## 1.3.5
- Only your fights: a mob is tracked only when claimed by you/party/alliance, your engaged target, already in this fight, looking at a friendly, or hitting / hit by you, party, trusts or pets. Someone else's mob casting, readying, TP-moving, self-buffing or dying nearby no longer starts or extends a fight, fires live alerts, or draws an AoE ring. Party/trust/pet damage now starts a fight (their damage still is not counted as yours).

## 1.3.4
- AoE ring no longer anchored on the player: camera heading is taken from character heading when the move readies and frozen while the ring is up (seeding it toward the ring center pinned the center to screen-center over the player, and easing it toward character heading swung the ring as you turned). Demo/ring/cone now require a target instead of falling back to centering on you.

## 1.3.3
- AoE recalibrated again from 7.4y/13.3y Home Point screenshots: camera heading now seeds toward the ring center (character facing the camera put the center right/below target), defaults fov 95 / pitch 32 / cam 7.5 / rot 5 shrink and lift the ring, off-screen dots hide instead of clamping into a false edge rectangle. Old calibration auto-reset once.

## 1.3.2
- AoE recalibrated from screenshots: wider FOV 85 / cam 6 / pitch 24 (ring was ~1.6x too wide), camera heading no longer swings when running toward camera, off-screen arc dots clamp to screen edge so ring is always partly visible, denser 96 dots + white center marker. Old calibration auto-reset once.

## 1.3.1
- AoE ring anchored to a world-coordinate snapshot of its center; camera heading tracked separately from character heading (slow auto-follow ease), so the ring no longer moves/swings with you when you turn or run.

## 1.3.0
- AoE visual tracker module (aoe.lua): screen-projected ring/cone at known AoE move/spell radius when enemy readies/casts, exact SAFE/DANGER distance readout, unknown TP moves default 15y approx. `//coach aoe` toggle, demo/ring/cone test, calibration commands, [AoE] footer button. Projection is approximate (no camera access in Windower) - calibrate with demo.

## 1.2.0
- Live coaching alerts mid-fight: chat call + flashing panel banner for dispel, silence, stun, DT spike/low HP, hate on you, buff wore, debuff erase, TP cap. Per-trigger cooldowns, `//coach live on|off`, [Live] footer button.

## 1.1.0
- Intuitive panel: colored IDLE/FIGHT/DONE state, YOU / TAKEN / HATE-HP sections, live top coach recommendations, last events.
- Clickable footer buttons: Report, Log, Auto on/off, Hide. Drag elsewhere to move; position saved.

## 1.0.1
- Trust/party/pet actions no longer count as enemy moves or spells.
- Cast-start and readying names resolve correctly (no more raw spell/WS ids).
- WS TP is captured before firing, so average WS TP is accurate.

## 1.0.0
- First release: fight timeline, post-fight report, strategy recommendations.
