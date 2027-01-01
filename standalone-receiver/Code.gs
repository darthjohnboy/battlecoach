// VanaLogs receiver v2027-01-01g — redeploy check: GET the /exec URL, expect this version.
var RECEIVER_VERSION = '2027-01-01g';
/**
 * BattleCoach fights receiver — STANDALONE.
 *
 * Fights (upload, list, fetch, delete) plus invite signups
 * (apply, admin approve/reject, one-time key reveal). This
 * file is meant
 * for its OWN Apps Script project, with its own Script
 * Properties, cache, lock, quota and /exec URL, so nothing
 * else shares (or can starve) this deployment. It holds no
 * keys and no URLs: every secret lives in Script Properties.
 *
 * CONTRACT (unchanged from the combined receiver):
 *   POST {type:'battlecoach_fight', player, key, fight:{...}}
 *     key checked against Script Property KEY_<player>, never
 *     stored. Fight stored as one JSON file per fight in the
 *     Drive folder "BattleCoach Fights" (created on first
 *     upload). Validation is reject-not-coerce (duration
 *     10-7200s, started within +/-7 days, party <=18 including
 *     the uploader, category/job/difficulty allowlists, numeric
 *     fields must be numbers within sane caps). Caps: 30
 *     accepted uploads/player/UTC day (BC_RATE_<player>);
 *     retention newest 200 overall, max 50 per player;
 *     re-uploading the same fight is a no-op and spends no
 *     daily cap. 20 failed key attempts/hour locks uploads
 *     (BC_FAIL_<player>) and deletes (BC_DELFAIL_<player>)
 *     separately, even for the correct key, until the hour
 *     window passes; a success clears that scope's counter.
 *   GET ?fights=1   -> {fights:[{id,player,target,duration,
 *                      started,uploaded_at,total_dps,
 *                      personal_dps,sc_dps,sc_separate,...},
 *                      ...]}  (rankings use personal_dps:
 *                      skillchain damage excluded, see
 *                      bcFightDamage)
 *                      newest first, everything retention
 *                      keeps. Cached 60s in CacheService,
 *                      chunked under the 100KB per-value
 *                      limit, invalidated (BC_FIGHTS_GEN
 *                      generation bump + cache removal) on
 *                      every accepted upload and delete.
 *   GET ?fight=<id> -> {fight:{...}, meta:{...}}
 *                      (only files in the fights folder)
 *   POST {type:'battlecoach_delete', player, key, id}
 *     player is the ADMIN deleting: ONLY Darthjohnboy and
 *     Stoutheart, and they may delete ANY player's fight.
 *     key must be the SEPARATE DELETE_KEY_<player> property,
 *     different from KEY_<player> (a copy is rejected and
 *     delete stays disabled). The file is trashed, not
 *     hard-deleted.
 *   POST {type:'battlecoach_signup', character, server,
 *         contact?, agree:true}
 *     Invite application, NO instant key. character is an
 *     FFXI name (3-15 letters, normalized Capitalized);
 *     server must be a current FFXI server (allowlist in
 *     BC_SERVERS; the site defaults it, unknown is rejected);
 *     contact is optional, <=80 chars, no < > or control
 *     chars; agree must be exactly true. A character with a
 *     KEY_<Character> property or a pending/approved signup
 *     is rejected as already registered or pending. Caps:
 *     50 pending total, 20 validated signup attempts/hour
 *     globally (BC_SIGNUP_RATE window counter). On success
 *     a SIGNUP_<characterlower> record is stored holding
 *     only the SHA-256 hash of a fresh 16-char code, and
 *     {ok:true,status:'pending',character,code} returns the
 *     code (XXXX-XXXX-XXXX-XXXX) exactly once; the code
 *     itself is never stored or logged.
 *   POST {type:'battlecoach_signup_reveal', character, code}
 *     Code (dashes/spaces ignored) is hashed and compared.
 *     Wrong code and unknown character get the same generic
 *     error; 20 failed attempts/hour for a character with a
 *     record locks reveal (BC_SIGNUPFAIL_<Character>).
 *     pending -> {ok:true,status:'pending'}, rejected ->
 *     {ok:true,status:'rejected'}, approved -> the upload
 *     key exactly once ({ok:true,status:'approved',
 *     character,server,key}), after which the record is
 *     'revealed', its key field is deleted, and later
 *     reveals return {ok:true,status:'revealed'} with no key.
 *   Admin (POST body only): admin_key must match the
 *     ADMIN_KEY Script Property, which is separate from
 *     every KEY_/DELETE_KEY_ value; admin fails closed when
 *     ADMIN_KEY is unset or copies any of those values, and
 *     20 failed admin attempts/hour locks admin globally
 *     (BC_ADMINFAIL).
 *     {type:'battlecoach_admin_list', admin_key} ->
 *       {ok:true,pending:[{character,server,contact,
 *       created}...oldest first],signups:[{character,server,
 *       contact,created,status}...all statuses, oldest
 *       first],counts:{pending,approved,rejected,revealed}};
 *       never code_hash or key.
 *     {type:'battlecoach_admin_approve', admin_key,
 *       character} -> pending only; generates a 32-char
 *       upload key server-side, sets KEY_<Character>, marks
 *       the record approved (key kept in the record only
 *       until reveal, then deleted from it), and returns
 *       {ok:true,character,status:'approved'} WITHOUT the key.
 *     {type:'battlecoach_admin_reject', admin_key,
 *       character} -> pending or approved-unrevealed becomes
 *       rejected; rejecting an approved signup also deletes
 *       KEY_<Character>, revoking the unrevealed key.
 *     {type:'battlecoach_admin_revoke', admin_key,
 *       character} -> any status (incl. revealed): deletes
 *       KEY_<Character> and the signup record outright.
 *       This is how a test/revealed signup is removed.
 *     {type:'battlecoach_admin_obscure_add'|'..._remove',
 *       admin_key, character} -> privacy obscure list
 *       (BC_OBSCURE). Public ?fights/?fight mask listed
 *       names as consistent Player-XXXX aliases everywhere
 *       (uploader included); the list itself is admin-only.
 *     Expiry, pruned on signup/admin/reveal: pending over
 *     30d and rejected over 30d records are deleted;
 *     approved-unrevealed over 14d deletes KEY_<Character>
 *     and the record. SIGNUP_AUDIT keeps the last 50
 *     {at,action,character} entries (signup/approve/reject/
 *     reveal/expire) with no contact, code or key.
 *   Plain GET (no params) -> {ok:true, service:...} health
 *     check only; it serves no fight data.
 *   Any other POST type -> {ok:false, error:'unknown type'}.
 * Keys are POST-body only, never accepted on GET.
 *
 * CORS / JSONP: Apps Script web apps cannot send CORS
 * headers, so a browser fetch() from another origin is
 * blocked. Public reads (fights/fight) therefore support
 * JSONP: load this URL in a <script> tag with
 * &callback=someFunction and it answers someFunction({...});
 * callback names are restricted to letters/digits/_/$/dots.
 * Without a callback, plain JSON is returned. Uploads and
 * deletes are POSTed by the PC helper / site form flow, not
 * by cross-origin fetch, so they need no CORS either.
 *
 * DEPLOY — John, one time:
 *   1. Go to script.google.com (same Google account that owns
 *      the existing "BattleCoach Fights" Drive folder, so the
 *      retained fights carry over) and create a NEW project.
 *      Name it e.g. "BattleCoach Receiver". Do NOT reuse or
 *      edit the existing combined project for this.
 *   2. Replace the whole Code.gs in the new project with this
 *      file's contents and save (Ctrl+S).
 *   3. Project Settings > Script Properties: add one
 *      KEY_<player> property per uploader (KEY_Darthjohnboy,
 *      KEY_Stoutheart, and each beta player), copying each
 *      value by hand from the old project's properties, plus
 *      DELETE_KEY_Darthjohnboy and DELETE_KEY_Stoutheart
 *      (each a different value from that player's KEY_),
 *      plus ADMIN_KEY: a fresh random value, different from
 *      every KEY_ and DELETE_KEY_ value (admin signups fail
 *      closed while ADMIN_KEY is unset or copies one of
 *      them; enter it only in the site admin page, never
 *      store it in the site, addon or repo).
 *      Never paste a value into this file or any repo.
 *      BC_RATE_/BC_FAIL_/BC_DELFAIL_/BC_SIGNUPFAIL_ counters,
 *      BC_ADMINFAIL, BC_SIGNUP_RATE, BC_FIGHTS_GEN and the
 *      SIGNUP_<characterlower> records / SIGNUP_AUDIT log are
 *      created automatically at runtime; do not set them.
 *      To revoke a player later, delete their KEY_<player>
 *      (that is also how an already-revealed key is revoked;
 *      rejecting an approved-but-unrevealed signup deletes
 *      its KEY_ for you).
 *   4. In the editor, select setupBattleCoachDrive in the
 *      function dropdown and Run it once; allow the Drive
 *      authorization. It creates (or reuses, by name) the
 *      "BattleCoach Fights" folder and logs its id — check
 *      that id is the folder holding the existing fights
 *      before cutover. Safe to re-run.
 *   5. Deploy > New deployment > Web app. Execute as: Me.
 *      Who has access: Anyone. Deploy, authorize if prompted,
 *      and copy the /exec URL it gives you.
 *   6. Point the site and the upload helpers at that new
 *      /exec URL (separate cutover step), then verify:
 *      ?fights=1 lists the retained fights, a test upload
 *      lands, a delete works with the DELETE key (the
 *      upload key must NOT delete), and a test signup goes
 *      pending -> admin approve -> key reveal exactly once
 *      (the admin list/approve responses must never show a
 *      code hash or a key).
 *   7. Keep the old deployment running until the cutover is
 *      verified; rollback is pointing the site/helpers back
 *      at the old /exec URL. Nothing here deploys itself.
 */

function doGet(e) {
  var callback = (e && e.parameter && e.parameter.callback) || '';
  var params = (e && e.parameter) || {};
  var result;
  // Public reads only (JSONP allowed): fights, fight.
  // Keys are never accepted on GET (POST body only) -- a key
  // in a URL lands in logs/history.
  if (params.fights) result = bcMaskObscured(listFights());
  else if (params.fight) result = bcMaskObscured(getFight(params.fight));
  else result = {ok: true, service: 'vanalogs-fights', version: RECEIVER_VERSION};
  var json = JSON.stringify(result);
  var out;
  if (callback) {
    // JSONP: only allow safe callback names (letters, digits, _ $ .).
    if (!/^[A-Za-z_$][A-Za-z0-9_$\.]*$/.test(callback)) {
      out = ContentService.createTextOutput('{"error":"bad callback"}')
        .setMimeType(ContentService.MimeType.JSON);
    } else {
      out = ContentService.createTextOutput(callback + '(' + json + ');')
        .setMimeType(ContentService.MimeType.JAVASCRIPT);
    }
  } else {
    out = ContentService.createTextOutput(json)
      .setMimeType(ContentService.MimeType.JSON);
  }
  return out;
}

function scriptCache() {
  try {
    return CacheService.getScriptCache();
  } catch (e) {
    return null;
  }
}

/* ---------------- BattleCoach fights ---------------- */

var FIGHT_FOLDER = 'BattleCoach Fights';
var FIGHT_MAX_BYTES = 1500000;
var FIGHT_KEEP = 200;           // global retention cap
var FIGHT_KEEP_PER_PLAYER = 50; // fairness cap within the global cap
var BC_UPLOAD_DAILY_CAP = 30;   // accepted uploads / player / UTC day
var BC_FAIL_MAX = 20;           // failed-key attempts before lockout
var BC_FAIL_WINDOW_MS = 3600000; // ...within one hour (per scope)

// Upload validation is REJECT-NOT-COERCE: a field of the wrong
// type or outside its sane range rejects the whole upload.
// Nothing is Number()/String()-coerced into acceptance, because
// coerced values are exactly how a forged fight (1s duration,
// string "damage" carrying markup) used to reach the public
// charts. This applies to NEW uploads only: listFights/getFight
// stay tolerant so fights already stored keep listing/rendering.
var BC_CATEGORIES = {
  'Ambuscade': true, 'Dynamis Divergence': true,
  // Canonical client spelling is 'Geas Fete'; 'GeasFete' is
  // accepted as the same category for older/manual payloads.
  'Geas Fete': true, 'GeasFete': true,
  'High Tier BF': true, 'Limbus': true, 'Master Trials': true,
  'Odyssey': true, 'Omen': true, 'Sortie': true,
  'Exemplar': true, 'Other': true
};
var BC_DIFFICULTIES = {'': true, 'VE': true, 'E': true,
  'N': true, 'D': true, 'VD': true};
var BC_JOBS = {
  WAR: true, MNK: true, WHM: true, BLM: true, RDM: true,
  THF: true, PLD: true, DRK: true, BST: true, BRD: true,
  RNG: true, SAM: true, NIN: true, DRG: true, SMN: true,
  BLU: true, COR: true, PUP: true, DNC: true, SCH: true,
  GEO: true, RUN: true
};
// Keys that must hold JSON numbers wherever they appear in a
// fight (deep scan). A string in any of these is rejected, not
// coerced. 'at'/'deaths' are excluded: deaths[].at is a string
// and fight.deaths is an array; both are checked in context.
var BC_NUMERIC_KEYS = {
  version: true, duration: true, started: true,
  sample_secs: true, dealt: true, taken: true, healed: true,
  sc_damage: true, sc_count: true, active_secs: true,
  dot_est: true,
  job_level: true, sub_job_level: true, kills: true, ep: true,
  ep_per_hour: true, kills_per_hour: true, downtime_secs: true,
  downtime_pct: true, longest_gap_secs: true,
  top_mob_kills: true, hpp: true, dmg: true, sc: true,
  tp: true, interval: true, amt: true, count: true,
  total: true, max: true, avg_dmg: true, avg_tp: true,
  dmg_per_1000tp: true, held_2000: true, misses: true, hits: true,
  avg_interval: true
};

function fightFolder(create) {
  var it = DriveApp.getFoldersByName(FIGHT_FOLDER);
  if (it.hasNext()) return it.next();
  return create ? DriveApp.createFolder(FIGHT_FOLDER) : null;
}

// One-time setup: run this manually from the Apps Script editor
// (select setupBattleCoachDrive, click Run) to trigger the Drive
// authorization prompt and create the "BattleCoach Fights" folder,
// so fight uploads don't fail on first POST. Safe to re-run.
function setupBattleCoachDrive() {
  var folder = fightFolder(true);
  Logger.log('BattleCoach Drive folder ready: ' + folder.getName() +
    ' (' + folder.getId() + ')');
}

function jsonOut(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj))
    .setMimeType(ContentService.MimeType.JSON);
}

/* ---- failed-key throttling (upload + delete scopes) ----
 * BC_FAIL_<player> (uploads), BC_DELFAIL_<player> (deletes),
 * BC_SIGNUPFAIL_<Character> (signup reveal) and BC_ADMINFAIL
 * (admin, one global counter) hold "windowStartMs|count".
 * BC_FAIL_MAX failures inside one
 * hour locks that scope for the rest of the window, even for
 * the correct key; a success clears the counter. Scopes are
 * separate so upload guessing cannot lock out deletes (or the
 * reverse). Counters are only written for a player who actually
 * have a key configured, so random names cannot spam Script
 * Properties. */
function bcFailProp(scope, player) {
  if (scope === 'delete') return 'BC_DELFAIL_' + player;
  if (scope === 'signup') return 'BC_SIGNUPFAIL_' + player;
  if (scope === 'admin') return 'BC_ADMINFAIL';
  return 'BC_FAIL_' + player;
}

function bcKeyLocked(scope, player) {
  var raw = PropertiesService.getScriptProperties()
    .getProperty(bcFailProp(scope, player));
  if (!raw) return false;
  var parts = String(raw).split('|');
  var start = Number(parts[0]) || 0;
  var count = Number(parts[1]) || 0;
  return count >= BC_FAIL_MAX &&
    (Date.now() - start) < BC_FAIL_WINDOW_MS;
}

function bcRecordKeyFail(scope, player) {
  var props = PropertiesService.getScriptProperties();
  var name = bcFailProp(scope, player);
  var parts = String(props.getProperty(name) || '').split('|');
  var start = Number(parts[0]) || 0;
  var count = Number(parts[1]) || 0;
  var now = Date.now();
  if (!start || (now - start) >= BC_FAIL_WINDOW_MS) {
    start = now;
    count = 0;
  }
  props.setProperty(name, start + '|' + (count + 1));
}

function bcClearKeyFails(scope, player) {
  var props = PropertiesService.getScriptProperties();
  var name = bcFailProp(scope, player);
  if (props.getProperty(name)) props.deleteProperty(name);
}

/* ---- upload validation helpers ---- */
function bcNum(v, min, max, integer) {
  return typeof v === 'number' && isFinite(v) &&
    v >= min && v <= max &&
    (!integer || Math.floor(v) === v);
}

function bcStr(v, minLen, maxLen) {
  return typeof v === 'string' && v.length >= minLen &&
    v.length <= maxLen && !/[<>\x00-\x1F\x7F]/.test(v);
}

// Deep scan: any known numeric key holding a non-number (the
// classic string-with-markup payload) rejects the upload.
function bcNumericKeysOk(node, depth) {
  if (!node || typeof node !== 'object') return true;
  if (depth > 12) return false;
  var i, k;
  if (Array.isArray(node)) {
    for (i = 0; i < node.length; i++) {
      if (!bcNumericKeysOk(node[i], depth + 1)) return false;
    }
    return true;
  }
  for (k in node) {
    if (BC_NUMERIC_KEYS[k] && (k === 'interval' ? node[k] !== null : true) &&
        (typeof node[k] !== 'number' || !isFinite(node[k]))) {
      return false;
    }
    if (!bcNumericKeysOk(node[k], depth + 1)) return false;
  }
  return true;
}

// Parse-stat blocks are counters only: numbers/booleans in
// nested objects, never strings.
function bcParseOk(node, depth, budget) {
  if (typeof node === 'number') return isFinite(node);
  if (typeof node === 'boolean' || node === null) return true;
  if (!node || typeof node !== 'object' || depth > 6) return false;
  if (--budget.n < 0) return false;
  for (var k in node) {
    if (k.length > 60 || /[<>\x00-\x1F\x7F]/.test(k)) return false;
    if (!bcParseOk(node[k], depth + 1, budget)) return false;
  }
  return true;
}

function bcJobInfoOk(info, jobRequired) {
  if (!info || typeof info !== 'object' || Array.isArray(info)) {
    return false;
  }
  var job = info.job === undefined ? '' : info.job;
  var sub = info.sub_job === undefined ? '' : info.sub_job;
  if (typeof job !== 'string' || typeof sub !== 'string') {
    return false;
  }
  if (jobRequired ? !BC_JOBS[job] : (job !== '' && !BC_JOBS[job])) {
    return false;
  }
  if (sub !== '' && !BC_JOBS[sub]) return false;
  if (info.job_level !== undefined &&
      !bcNum(info.job_level, 0, 99, true)) return false;
  if (info.sub_job_level !== undefined &&
      !bcNum(info.sub_job_level, 0, 99, true)) return false;
  return true;
}

function bcBuffMapOk(map, nested) {
  if (map === undefined) return true;
  if (!map || typeof map !== 'object' || Array.isArray(map)) {
    return false;
  }
  var n = 0;
  for (var k in map) {
    if (++n > 64 || !bcStr(k, 1, 60)) return false;
    if (nested) {
      if (!bcBuffMapOk(map[k], false)) return false;
    } else if (!bcNum(map[k], 0, 7200, false)) {
      return false;
    }
  }
  return true;
}

// Skillchain separation. New payloads set sc_separate:true:
// party dealt EXCLUDES skillchain damage, which rides along
// as sc_damage (per party member, or top-level when no party
// member carries it), so personal = sum(dealt),
// sc = sum(sc_damage), total = personal + sc. Old payloads
// (sc_separate absent/false) counted skillchains inside
// dealt, so personal = sum(max(0, dealt - sc_damage)) per
// player (floored: a closer's SC can exceed their own dealt),
// total = sum(dealt), sc = sum(sc_damage). With only a
// top-level sc_damage on an old payload there is no per-player
// split to floor, so personal = max(0, total - sc). Rankings
// use personal_dps so skillchains never inflate a player.
function bcFightDamage(fight) {
  var dealt = 0, partySc = 0, hasPartySc = false, personal = 0;
  var party = (fight && fight.party) || [];
  for (var i = 0; i < party.length; i++) {
    var p = party[i] || {};
    var d = typeof p.dealt === 'number' ? p.dealt : 0;
    var sc = typeof p.sc_damage === 'number' ? p.sc_damage : 0;
    if (p.sc_damage !== undefined) hasPartySc = true;
    dealt += d;
    partySc += sc;
    personal += Math.max(0, d - sc);
  }
  var scTotal = hasPartySc ? partySc
    : (typeof fight.sc_damage === 'number' ? fight.sc_damage : 0);
  if (fight && fight.sc_separate === true) {
    return {personal: dealt, sc: scTotal,
            total: dealt + scTotal};
  }
  if (!hasPartySc && scTotal) {
    personal = Math.max(0, dealt - scTotal);
  }
  return {personal: personal, sc: scTotal, total: dealt};
}

// Returns an error string, or null when the fight is valid.
// Ranges are generous for real alliance content (a 2h Dynamis
// run, ~100k DPS for one player) and still far below forged
// leaderboard numbers.
// Meta title for an upload. Addon versions before 1.13.9
// could title a boss fight after an add/pet engaged last
// (Triboulex as Malicious Spire); the boss HP samples mostly
// name the real boss, so a strict-majority sampled name wins
// for the list meta. Possessive pet titles resolve to owner.
function bcMetaTarget(fight) {
  var target = fight.target;
  var counts = {}, total = 0, best = '', bestN = 0;
  var hp = Array.isArray(fight.boss_hp) ? fight.boss_hp : [];
  for (var i = 0; i < hp.length; i++) {
    var n = hp[i] && typeof hp[i].name === 'string'
      ? hp[i].name : '';
    if (!n) continue;
    counts[n] = (counts[n] || 0) + 1; total++;
    if (counts[n] > bestN) { bestN = counts[n]; best = n; }
  }
  if (best && best !== target && bestN * 2 > total) return best;
  var owner = /^(.+)'s .+$/.exec(target);
  return owner ? owner[1] : target;
}

function validateFight(fight, player) {
  if (!fight || typeof fight !== 'object' ||
      Array.isArray(fight)) {
    return 'not a fight.json';
  }
  if (!bcNumericKeysOk(fight, 0)) {
    return 'numeric field has wrong type';
  }
  if (fight.version !== undefined &&
      !bcNum(fight.version, 1, 10, true)) {
    return 'bad version';
  }
  // Duration: a real uploaded fight is 10s..2h. The client's
  // own auto-upload floor is higher; 10s leaves //coach upload
  // force-uploads of short kills working.
  if (!bcNum(fight.duration, 10, 7200, true)) {
    return 'duration out of range (10-7200s)';
  }
  var dur = fight.duration;
  // Started: epoch seconds within +/-7 days of receipt. This
  // bounds backdated/future-dated forgeries; a queue stuck
  // offline longer than a week must be re-recorded, by design.
  var nowSec = Math.floor(Date.now() / 1000);
  if (!bcNum(fight.started, nowSec - 604800, nowSec + 604800,
             true)) {
    return 'started out of range (+/-7 days)';
  }
  if (fight.sample_secs !== undefined &&
      !bcNum(fight.sample_secs, 0, 7200, false)) {
    return 'bad sample_secs';
  }
  // Skillchain separation flag + top-level aggregates (the
  // per-party sc_damage/sc_count are range-checked below).
  // Reject-not-coerce: "true"/1/null is not a boolean.
  if (fight.sc_separate !== undefined &&
      typeof fight.sc_separate !== 'boolean') {
    return 'bad sc_separate';
  }
  if (fight.sc_damage !== undefined &&
      !bcNum(fight.sc_damage, 0, 1000000 * dur, false)) {
    return 'sc_damage out of range';
  }
  if (fight.sc_count !== undefined &&
      !bcNum(fight.sc_count, 0, 1000000, true)) {
    return 'sc_count out of range';
  }
  if (typeof fight.category !== 'string' ||
      !BC_CATEGORIES[fight.category]) {
    return 'unknown category';
  }
  if (typeof fight.difficulty !== 'string' ||
      !BC_DIFFICULTIES[fight.difficulty]) {
    return 'unknown difficulty';
  }
  if (!bcStr(fight.target, 1, 80)) return 'bad target';
  if (fight.zone !== undefined && !bcStr(fight.zone, 0, 80)) {
    return 'bad zone';
  }
  if (fight.boss_name !== undefined &&
      !bcStr(fight.boss_name, 0, 80)) {
    return 'bad boss_name';
  }
  // The stamped uploader, when present, must be the key owner.
  if (fight.uploader !== undefined && fight.uploader !== '' &&
      fight.uploader !== player) {
    return 'uploader does not match player';
  }
  if (!Array.isArray(fight.party) || fight.party.length < 1 ||
      fight.party.length > 18) {
    return 'party size out of range (1-18)';
  }
  var inParty = false;
  for (var i = 0; i < fight.party.length; i++) {
    var p = fight.party[i];
    if (!p || typeof p !== 'object' || Array.isArray(p)) {
      return 'bad party entry';
    }
    if (!bcStr(p.name, 1, 40)) return 'bad party name';
    if (p.name === player) inParty = true;
    if (!bcJobInfoOk(p, false)) return 'bad party job';
    // dealt/taken/healed ("healing"): required real numbers,
    // absolute caps plus per-second rate caps.
    if (!bcNum(p.dealt, 0, 200000000, false) ||
        p.dealt > 100000 * dur) {
      return 'dealt out of range';
    }
    if (!bcNum(p.taken, 0, 100000000, false) ||
        p.taken > 25000 * dur) {
      return 'taken out of range';
    }
    if (!bcNum(p.healed, 0, 100000000, false) ||
        p.healed > 25000 * dur) {
      return 'healed out of range';
    }
    if (p.sc_damage !== undefined &&
        (!bcNum(p.sc_damage, 0, 200000000, false) ||
         p.sc_damage > 100000 * dur)) {
      return 'sc_damage out of range';
    }
    if (p.pet !== undefined && typeof p.pet !== 'boolean') {
      return 'bad pet flag';
    }
    if (p.dot_est !== undefined &&
        (!bcNum(p.dot_est, 0, 200000000, false) ||
         p.dot_est > 2000 * dur)) {
      return 'dot_est out of range';
    }
    if (p.sc_count !== undefined &&
        !bcNum(p.sc_count, 0, 100000, true)) {
      return 'sc_count out of range';
    }
    if (p.active_secs !== undefined &&
        !bcNum(p.active_secs, 0, 7200, false)) {
      return 'active_secs out of range';
    }
    if (p.deaths !== undefined &&
        !bcNum(p.deaths, 0, 100, true)) {
      return 'deaths out of range';
    }
    var buckets = ['dealt_b', 'taken_b', 'healed_b'];
    for (var b = 0; b < buckets.length; b++) {
      var arr = p[buckets[b]];
      if (arr === undefined) continue;
      if (!Array.isArray(arr) || arr.length > 7200) {
        return 'bad ' + buckets[b];
      }
      for (var s = 0; s < arr.length; s++) {
        if (!bcNum(arr[s], 0, 5000000, false)) {
          return 'bad ' + buckets[b] + ' value';
        }
      }
    }
    if (p.parse !== undefined && p.parse !== null &&
        !bcParseOk(p.parse, 0, {n: 5000})) {
      return 'bad parse block';
    }
  }
  if (!inParty) return 'uploader not in party';
  // Cap the EFFECTIVE total: with sc_separate the skillchain
  // damage sits outside dealt, so personal+sc is what the
  // 1M-DPS ceiling must bound (it also covers sum(dealt) for
  // old payloads, where personal+sc >= dealt after flooring).
  var dmgTotals = bcFightDamage(fight);
  if (dmgTotals.personal + dmgTotals.sc > 1000000 * dur) {
    return 'total dealt out of range';
  }
  if (fight.self_job !== undefined &&
      !bcJobInfoOk(fight.self_job, false)) {
    return 'bad self_job';
  }
  if (fight.jobs !== undefined) {
    if (!fight.jobs || typeof fight.jobs !== 'object' ||
        Array.isArray(fight.jobs)) {
      return 'bad jobs';
    }
    var jobCount = 0;
    for (var jn in fight.jobs) {
      if (++jobCount > 18 || !bcStr(jn, 1, 40) ||
          !bcJobInfoOk(fight.jobs[jn], true)) {
        return 'bad jobs entry';
      }
    }
  }
  if (fight.session !== undefined && fight.session !== null) {
    var ses = fight.session;
    if (typeof ses !== 'object' || Array.isArray(ses)) {
      return 'bad session';
    }
    var sesCaps = {kills: 20000, kills_per_hour: 20000,
      ep: 100000000, ep_per_hour: 10000000,
      downtime_secs: 7200, downtime_pct: 100,
      longest_gap_secs: 7200, active_secs: 7200,
      top_mob_kills: 20000};
    for (var sk in sesCaps) {
      if (ses[sk] !== undefined &&
          !bcNum(ses[sk], 0, sesCaps[sk], false)) {
        return 'session ' + sk + ' out of range';
      }
    }
    if (ses.top_mob !== undefined &&
        !bcStr(ses.top_mob, 0, 80)) {
      return 'bad session top_mob';
    }
  }
  if (!bcBuffMapOk(fight.buffs, false) ||
      !bcBuffMapOk(fight.party_buffs, true) ||
      !bcBuffMapOk(fight.party_debuffs, true)) {
    return 'bad buff data';
  }
  if (fight.features !== undefined) {
    if (!fight.features || typeof fight.features !== 'object' ||
        Array.isArray(fight.features)) {
      return 'bad features';
    }
    for (var fk in fight.features) {
      if (!bcStr(fk, 1, 40) ||
          typeof fight.features[fk] !== 'boolean') {
        return 'bad features entry';
      }
    }
  }
  // Timeline-shaped arrays: bounded lengths, numeric fields
  // already type-checked by the deep scan; range-check here.
  var lists = [
    {key: 'deaths', max: 200}, {key: 'boss_hp', max: 7200},
    {key: 'phases', max: 100}, {key: 'events', max: 5000},
    {key: 'ws_all', max: 20000}
  ];
  for (var li = 0; li < lists.length; li++) {
    var list = fight[lists[li].key];
    if (list === undefined) continue;
    if (!Array.isArray(list) || list.length > lists[li].max) {
      return 'bad ' + lists[li].key;
    }
    for (var ei = 0; ei < list.length; ei++) {
      var e = list[ei];
      if (!e || typeof e !== 'object' || Array.isArray(e)) {
        return 'bad ' + lists[li].key + ' entry';
      }
      if (lists[li].key === 'deaths') {
        if ((e.at !== undefined && !bcStr(e.at, 0, 20)) ||
            (e.name !== undefined && !bcStr(e.name, 0, 40)) ||
            (e.cause !== undefined && !bcStr(e.cause, 0, 120))) {
          return 'bad deaths entry';
        }
        if (e.recap !== undefined) {
          if (!Array.isArray(e.recap) || e.recap.length > 20) {
            return 'bad death recap';
          }
          for (var ri = 0; ri < e.recap.length; ri++) {
            if (!bcStr(e.recap[ri], 0, 300)) {
              return 'bad death recap line';
            }
          }
        }
      } else {
        if (e.at !== undefined &&
            !bcNum(e.at, 0, dur + 60, false)) {
          return 'bad ' + lists[li].key + ' time';
        }
        if (e.hpp !== undefined && !bcNum(e.hpp, 0, 100, false)) {
          return 'bad boss_hp hpp';
        }
        if (e.dmg !== undefined &&
            !bcNum(e.dmg, 0, 5000000, false)) {
          return 'bad ws dmg';
        }
        if (e.sc !== undefined &&
            !bcNum(e.sc, 0, 5000000, false)) {
          return 'bad ws sc';
        }
        if (e.tp !== undefined && !bcNum(e.tp, 0, 3000, false)) {
          return 'bad ws tp';
        }
        if (e.amt !== undefined &&
            !bcNum(e.amt, 0, 5000000, false)) {
          return 'bad event amt';
        }
        var strKeys = ['name', 'who', 'kind', 'detail'];
        for (var si = 0; si < strKeys.length; si++) {
          if (e[strKeys[si]] !== undefined &&
              !bcStr(e[strKeys[si]], 0, 120)) {
            return 'bad ' + lists[li].key + ' text';
          }
        }
      }
    }
  }
  if (fight.ws_efficiency !== undefined &&
      fight.ws_efficiency !== null) {
    var we = fight.ws_efficiency;
    if (typeof we !== 'object' || Array.isArray(we)) {
      return 'bad ws_efficiency';
    }
    var weCaps = {count: 20000, misses: 20000,
      total: 200000000, avg_dmg: 5000000, avg_tp: 3000,
      dmg_per_1000tp: 5000000, held_2000: 20000};
    for (var wk in weCaps) {
      if (we[wk] !== undefined &&
          !bcNum(we[wk], 0, weCaps[wk], false)) {
        return 'ws_efficiency ' + wk + ' out of range';
      }
    }
    if (we.list !== undefined) {
      if (!Array.isArray(we.list) || we.list.length > 5000) {
        return 'bad ws_efficiency list';
      }
      for (var wi = 0; wi < we.list.length; wi++) {
        var w = we.list[wi];
        if (!w || typeof w !== 'object' || Array.isArray(w) ||
            (w.at !== undefined &&
             !bcNum(w.at, 0, dur + 60, false)) ||
            (w.name !== undefined && !bcStr(w.name, 0, 60)) ||
            (w.dmg !== undefined &&
             !bcNum(w.dmg, 0, 5000000, false)) ||
            (w.sc !== undefined &&
             !bcNum(w.sc, 0, 5000000, false)) ||
            (w.tp !== undefined && !bcNum(w.tp, 0, 3000, false)) ||
            (w.interval !== undefined && w.interval !== null &&
             !bcNum(w.interval, 0, 7200, false)) ||
            (w.miss !== undefined &&
             typeof w.miss !== 'boolean')) {
          return 'bad ws_efficiency entry';
        }
      }
    }
  }
  return null;
}

// POST a BattleCoach fight. Body:
// {type:'battlecoach_fight', player, key, fight:{...fight.json...}}
// The key is checked against KEY_<player> and never stored.
function doPost(e) {
  try {
    var raw = (e && e.postData && e.postData.contents) || '';
    if (!raw || raw.length > FIGHT_MAX_BYTES) {
      return jsonOut({ok: false, error: 'bad or oversized body'});
    }
    var body = JSON.parse(raw);
    if (body && body.type === 'battlecoach_delete') {
      return deleteFight(body);
    }
    if (body && body.type === 'battlecoach_signup') {
      return battlecoachSignup(body);
    }
    if (body && body.type === 'battlecoach_signup_reveal') {
      return battlecoachSignupReveal(body);
    }
    if (body && body.type === 'battlecoach_admin_list') {
      return battlecoachAdminList(body);
    }
    if (body && body.type === 'battlecoach_admin_approve') {
      return battlecoachAdminApprove(body);
    }
    if (body && body.type === 'battlecoach_admin_reject') {
      return battlecoachAdminReject(body);
    }
    if (body && body.type === 'battlecoach_admin_revoke') {
      return battlecoachAdminRevoke(body);
    }
    if (body && body.type === 'battlecoach_admin_obscure_add') {
      return battlecoachAdminObscure(body, true);
    }
    if (body && body.type === 'battlecoach_admin_obscure_remove') {
      return battlecoachAdminObscure(body, false);
    }
    if (!body || body.type !== 'battlecoach_fight') {
      return jsonOut({ok: false, error: 'unknown type'});
    }
    var player = String(body.player || '').trim();
    if (!/^[A-Za-z][A-Za-z0-9]{1,30}$/.test(player)) {
      return jsonOut({ok: false, error: 'bad player'});
    }
    var expectedKey = PropertiesService.getScriptProperties()
      .getProperty('KEY_' + player);
    if (!expectedKey) {
      return jsonOut({ok: false, error: 'key rejected'});
    }
    if (bcKeyLocked('upload', player)) {
      return jsonOut({ok: false, error: 'too many failed key ' +
        'attempts - try again later'});
    }
    if (typeof body.key !== 'string' || body.key !== expectedKey) {
      bcRecordKeyFail('upload', player);
      return jsonOut({ok: false, error: 'key rejected'});
    }
    bcClearKeyFails('upload', player);
    var fight = body.fight;
    var invalid = validateFight(fight, player);
    if (invalid) {
      return jsonOut({ok: false, error: 'fight rejected: ' +
                      invalid});
    }
    var lock = LockService.getScriptLock();
    lock.waitLock(30000);
    try {
      var folder = fightFolder(true);
      var started = fight.started;
      var target = bcMetaTarget(fight);
      var name = 'fight_' + started + '_' + player + '_' +
        target.replace(/[^A-Za-z0-9]+/g, '_') + '.json';
      var existing = folder.getFilesByName(name);
      if (existing.hasNext()) {
        // Duplicate re-upload: no-op, does not spend daily cap.
        return jsonOut({ok: true, duplicate: true,
                        id: existing.next().getId()});
      }
      // Per-player daily upload cap, Script Property
      // BC_RATE_<player> = "YYYY-MM-DD|count" (UTC day).
      var props = PropertiesService.getScriptProperties();
      var today = new Date().toISOString().slice(0, 10);
      var rate = String(props.getProperty('BC_RATE_' + player) ||
        '').split('|');
      var count = rate[0] === today ? (Number(rate[1]) || 0) : 0;
      if (count >= BC_UPLOAD_DAILY_CAP) {
        return jsonOut({ok: false, error: 'daily upload cap ' +
          'reached (' + BC_UPLOAD_DAILY_CAP +
          '/day) - try tomorrow'});
      }
      var dmg = bcFightDamage(fight);
      var duration = fight.duration;
      var meta = {
        player: player, target: target, duration: duration,
        category: fight.category,
        zone: fight.zone || '',
        // HTMB/Ambuscade difficulty tag (VE/E/N/D/VD, '' = untagged)
        difficulty: fight.difficulty,
        started: started, uploaded_at: new Date().toISOString(),
        total_dps: Math.round(dmg.total / duration),
        // Rankings use personal_dps (skillchains excluded);
        // sc_dps is the skillchain slice, total_dps the sum
        // (old payloads: personal+sc can exceed total when a
        // closer's SC was floored out of their dealt).
        personal_dps: Math.round(dmg.personal / duration),
        sc_dps: Math.round(dmg.sc / duration),
        sc_separate: fight.sc_separate === true
      };
      // Job meta: uploader job (for character rows +
      // filter/sort by job) + compact party jobs list. All
      // values were validated above; nothing is coerced here.
      var sj = (fight.self_job && fight.self_job.job)
        ? fight.self_job : null;
      if (!sj) {
        for (var pi = 0; pi < fight.party.length; pi++) {
          if (fight.party[pi].name === player &&
              fight.party[pi].job) {
            sj = fight.party[pi]; break;
          }
        }
      }
      sj = sj || {};
      meta.job = sj.job || '';
      meta.sub_job = sj.sub_job || '';
      meta.job_level = sj.job_level || 0;
      meta.sub_job_level = sj.sub_job_level || 0;
      meta.party_jobs = [];
      var jobsSrc = fight.jobs || {};
      for (var jn in jobsSrc) {
        var ji = jobsSrc[jn];
        meta.party_jobs.push({
          name: jn, job: ji.job,
          sub_job: ji.sub_job || '',
          job_level: ji.job_level || 0,
          sub_job_level: ji.sub_job_level || 0});
      }
      if (!meta.party_jobs.length) {
        for (var pj = 0; pj < fight.party.length; pj++) {
          var pp = fight.party[pj];
          if (pp.job) meta.party_jobs.push({
            name: pp.name, job: pp.job,
            sub_job: pp.sub_job || '',
            job_level: pp.job_level || 0,
            sub_job_level: pp.sub_job_level || 0});
        }
      }
      if (fight.session) {
        meta.session = true;
        meta.kills = fight.session.kills || 0;
        meta.ep = fight.session.ep || 0;
        meta.ep_per_hour =
          Math.round(fight.session.ep_per_hour || 0);
        meta.kills_per_hour =
          Math.round(fight.session.kills_per_hour || 0);
        meta.downtime_pct =
          Math.round(fight.session.downtime_pct || 0);
      }
      var file = folder.createFile(name,
        JSON.stringify({meta: meta, fight: fight}),
        MimeType.PLAIN_TEXT);
      file.setDescription(JSON.stringify(meta));
      props.setProperty('BC_RATE_' + player,
        today + '|' + (count + 1));
      pruneFights(folder);
      invalidateFightListCache();
      return jsonOut({ok: true, id: file.getId()});
    } finally {
      lock.releaseLock();
    }
  } catch (err) {
    return jsonOut({ok: false, error: String(err)});
  }
}

// Retention with fairness: newest FIGHT_KEEP fights overall,
// but no player may hold more than FIGHT_KEEP_PER_PLAYER of
// them. An over-cap player loses their OWN oldest fights first,
// so one busy (or abusive) key cannot prune everyone else's
// logs out of the global window. Owner comes from the file
// description meta, falling back to the filename.
function pruneFights(folder) {
  var files = [];
  var it = folder.getFiles();
  while (it.hasNext()) {
    var f = it.next();
    var owner = '';
    try {
      owner = JSON.parse(f.getDescription() || '{}').player || '';
    } catch (e) {}
    if (!owner) {
      var m = /^fight_\d+_([A-Za-z][A-Za-z0-9]*)_/
        .exec(f.getName() || '');
      owner = m ? m[1] : '';
    }
    files.push({file: f, owner: owner,
                created: f.getDateCreated().getTime()});
  }
  files.sort(function(a, b) { return b.created - a.created; });
  var kept = [];
  var perPlayer = {};
  for (var i = 0; i < files.length; i++) {
    var n = perPlayer[files[i].owner] || 0;
    if (files[i].owner && n >= FIGHT_KEEP_PER_PLAYER) {
      files[i].file.setTrashed(true);
    } else {
      perPlayer[files[i].owner] = n + 1;
      kept.push(files[i]);
    }
  }
  for (var j = FIGHT_KEEP; j < kept.length; j++) {
    kept[j].file.setTrashed(true);
  }
}

/* ---- fight-list cache ----
 * ?fights=1 is the site's hot path and Drive folder scans
 * are slow, so the finished list JSON is cached for
 * BC_FIGHTS_CACHE_TTL seconds. A full list (200 fights with
 * party_jobs meta) is roughly 200-400KB, over the 100KB
 * CacheService per-value limit, so the JSON string is split
 * into BC_FIGHTS_CHUNK_CHARS chunks: BC_FIGHTS_LIST (manifest
 * {gen, chunks, count}) + BC_FIGHTS_LIST_0..n-1. 80000 chars
 * stays under 100KB even with multi-byte characters in
 * names/zones. Any missing/corrupt chunk = cache miss and a
 * rebuild from Drive; cache write failures are swallowed
 * (serve uncached rather than fail the list).
 * Invalidation: accepted uploads and deletes bump the
 * BC_FIGHTS_GEN Script Property and remove the cached keys.
 * The generation check also closes the rebuild race: a list
 * rebuild that started before an upload caches under the old
 * generation, so the next read sees the mismatch and
 * rebuilds instead of serving the stale list for the TTL. */
var BC_FIGHTS_CACHE_TTL = 60; // seconds
var BC_FIGHTS_CHUNK_CHARS = 80000;
var BC_FIGHTS_CACHE_KEY = 'BC_FIGHTS_LIST';
var BC_FIGHTS_GEN_PROP = 'BC_FIGHTS_GEN';

function fightListGeneration() {
  try {
    return Number(PropertiesService.getScriptProperties()
      .getProperty(BC_FIGHTS_GEN_PROP)) || 0;
  } catch (e) { return 0; }
}

function invalidateFightListCache() {
  try {
    var props = PropertiesService.getScriptProperties();
    props.setProperty(BC_FIGHTS_GEN_PROP,
      String(fightListGeneration() + 1));
  } catch (e) {}
  var c = scriptCache();
  if (!c) return;
  try {
    var keys = [BC_FIGHTS_CACHE_KEY];
    var manifest = null;
    try { manifest = JSON.parse(c.get(BC_FIGHTS_CACHE_KEY) || 'null'); }
    catch (e) {}
    var n = manifest && Number(manifest.chunks) || 0;
    for (var i = 0; i < n; i++) {
      keys.push(BC_FIGHTS_CACHE_KEY + '_' + i);
    }
    if (c.removeAll) c.removeAll(keys);
    else if (c.remove) keys.forEach(function(k) { c.remove(k); });
  } catch (e) {}
}

function readFightListCache(gen) {
  var c = scriptCache();
  if (!c) return null;
  try {
    var manifest = JSON.parse(c.get(BC_FIGHTS_CACHE_KEY) || 'null');
    if (!manifest || manifest.gen !== gen ||
        !(manifest.chunks >= 1)) return null;
    var parts = [];
    for (var i = 0; i < manifest.chunks; i++) {
      var chunk = c.get(BC_FIGHTS_CACHE_KEY + '_' + i);
      if (chunk === null || chunk === undefined) return null;
      parts.push(chunk);
    }
    var parsed = JSON.parse(parts.join(''));
    return (parsed && Array.isArray(parsed.fights)) ? parsed : null;
  } catch (e) { return null; }
}

function writeFightListCache(gen, result) {
  var c = scriptCache();
  if (!c) return;
  try {
    var json = JSON.stringify(result);
    var chunks = Math.max(1,
      Math.ceil(json.length / BC_FIGHTS_CHUNK_CHARS));
    for (var i = 0; i < chunks; i++) {
      c.put(BC_FIGHTS_CACHE_KEY + '_' + i,
        json.slice(i * BC_FIGHTS_CHUNK_CHARS,
                   (i + 1) * BC_FIGHTS_CHUNK_CHARS),
        BC_FIGHTS_CACHE_TTL);
    }
    // Manifest last: a reader mid-write sees the old/absent
    // manifest, never a manifest pointing at unwritten chunks
    // (and the generation check rejects a torn mix anyway).
    c.put(BC_FIGHTS_CACHE_KEY, JSON.stringify(
      {gen: gen, chunks: chunks, count: result.fights.length}),
      BC_FIGHTS_CACHE_TTL);
  } catch (e) {}
}

// Metadata for every retained fight, newest first. Meta lives
// in the file description so listing never parses fight
// bodies. Deliberately tolerant: fights stored before upload
// validation existed (legacy categories, odd durations) must
// keep listing. The list applies the SAME caps retention
// enforces (newest FIGHT_KEEP overall, FIGHT_KEEP_PER_PLAYER
// per player) without trashing anything, so what lists is
// exactly what retention keeps even before the next upload
// prunes an over-full folder. (Previously this truncated to
// 100, hiding retained fights 101-200 from the site.)
function listFights() {
  var gen = fightListGeneration();
  var cached = readFightListCache(gen);
  if (cached) return cached;
  var folder = fightFolder(false);
  if (!folder) return {fights: []};
  var entries = [];
  var it = folder.getFiles();
  while (it.hasNext()) {
    var f = it.next();
    var meta = {};
    try { meta = JSON.parse(f.getDescription() || '{}'); } catch (e) {}
    meta.id = f.getId();
    var owner = meta.player || '';
    if (!owner) {
      var m = /^fight_\d+_([A-Za-z][A-Za-z0-9]*)_/
        .exec(f.getName() || '');
      owner = m ? m[1] : '';
    }
    entries.push({meta: meta, owner: owner,
                  created: f.getDateCreated().getTime()});
  }
  entries.sort(function(a, b) {
    var byUploaded = String(b.meta.uploaded_at || '')
      .localeCompare(String(a.meta.uploaded_at || ''));
    return byUploaded || (b.created - a.created);
  });
  var out = [];
  var perPlayer = {};
  for (var i = 0; i < entries.length &&
       out.length < FIGHT_KEEP; i++) {
    var owner2 = entries[i].owner;
    var n = perPlayer[owner2] || 0;
    // Mirror pruneFights: unknown-owner files are not
    // per-player capped, only globally capped.
    if (owner2 && n >= FIGHT_KEEP_PER_PLAYER) continue;
    perPlayer[owner2] = n + 1;
    out.push(entries[i].meta);
  }
  var result = {fights: out};
  writeFightListCache(gen, result);
  return result;
}

function getFight(id) {
  var folder = fightFolder(false);
  if (!folder || !/^[A-Za-z0-9_-]+$/.test(String(id || ''))) {
    return {error: 'no such fight'};
  }
  try {
    var file = DriveApp.getFileById(id);
    // Only serve files that actually live in the fights folder.
    var parents = file.getParents();
    var inFolder = false;
    while (parents.hasNext()) {
      if (parents.next().getId() === folder.getId()) inFolder = true;
    }
    if (!inFolder) return {error: 'no such fight'};
    return JSON.parse(file.getBlob().getDataAsString());
  } catch (err) {
    return {error: 'no such fight'};
  }
}

// Only these two admins may delete fights, but they may delete ANY
// player's fight. Everyone else is denied even with a valid key
// for their own logs.
//
// KEY SEPARATION: deletes require a SEPARATE Script Property
// DELETE_KEY_<player> (DELETE_KEY_Darthjohnboy /
// DELETE_KEY_Stoutheart) whose value must DIFFER from that
// player's upload KEY_<player>. The old behaviour (delete
// with the ordinary player key) is gone on purpose: a leaked
// upload key can post fights but can no longer wipe the board.
// MIGRATION (do this BEFORE deploying this receiver, or delete
// stays disabled until it is done; uploads unaffected):
//   1. Add DELETE_KEY_Darthjohnboy and DELETE_KEY_Stoutheart in
//      Project Settings > Script Properties, each a NEW random
//      value, not a copy of KEY_<player> (a copy is rejected).
//   2. Give Stoutheart his delete key privately; it is never
//      stored in the addon, the site, or this file.
//   3. Admins enter the DELETE key (not their player key) in
//      the site's delete prompt.
var DELETE_ALLOWED = {Darthjohnboy: true, Stoutheart: true};

function deleteFight(body) {
  var player = String(body.player || '').trim();
  if (!DELETE_ALLOWED[player]) {
    return jsonOut({ok: false, error: 'delete not allowed for this player'});
  }
  var props = PropertiesService.getScriptProperties();
  var deleteKey = props.getProperty('DELETE_KEY_' + player);
  var uploadKey = props.getProperty('KEY_' + player);
  if (!deleteKey || (uploadKey && deleteKey === uploadKey)) {
    // Fail closed: no separate delete key configured (or it is
    // just a copy of the upload key, which defeats separation).
    return jsonOut({ok: false, error: 'delete key not ' +
      'configured for this player'});
  }
  if (bcKeyLocked('delete', player)) {
    return jsonOut({ok: false, error: 'too many failed key ' +
      'attempts - try again later'});
  }
  if (typeof body.key !== 'string' || body.key !== deleteKey) {
    bcRecordKeyFail('delete', player);
    return jsonOut({ok: false, error: 'key rejected'});
  }
  bcClearKeyFails('delete', player);
  var id = String(body.id || '');
  if (!/^[A-Za-z0-9_-]+$/.test(id)) {
    return jsonOut({ok: false, error: 'bad id'});
  }
  var lock = LockService.getScriptLock();
  lock.waitLock(30000);
  try {
    var folder = fightFolder(false);
    if (!folder) return jsonOut({ok: false, error: 'no such fight'});
    var file;
    try { file = DriveApp.getFileById(id); }
    catch (err) { return jsonOut({ok: false, error: 'no such fight'}); }
    // Only files actually in the fights folder. Admins (whitelist +
    // delete-key check above) may delete any player's fight in it.
    var parents = file.getParents(), inFolder = false;
    while (parents.hasNext()) {
      if (parents.next().getId() === folder.getId()) inFolder = true;
    }
    if (!inFolder) return jsonOut({ok: false, error: 'no such fight'});
    var meta = {};
    try { meta = JSON.parse(file.getDescription() || '{}'); } catch (e) {}
    file.setTrashed(true);
    invalidateFightListCache();
    return jsonOut({ok: true, deleted: id, owner: meta.player || null,
                    deleted_by: player});
  } finally {
    lock.releaseLock();
  }
}

/* ---------------- BattleCoach signups ----------------
 * Invite flow, no instant key: apply -> pending -> admin
 * approves (key generated here, KEY_<Character> set) ->
 * applicant reveals the key once with the code from signup.
 * All state is Script Properties: SIGNUP_<characterlower>
 * records, SIGNUP_AUDIT (last 50 {at,action,character}, no
 * contact/code/key), BC_SIGNUP_RATE, BC_SIGNUPFAIL_<Character>
 * and BC_ADMINFAIL counters. Codes and admin/upload keys are
 * POST-body only, never accepted on GET, and a signup code is
 * stored only as its SHA-256 hash. Every mutation (including
 * expiry pruning) runs under the script lock. */

// Current FFXI servers. The site defaults the choice; the
// receiver still rejects anything outside this allowlist
// (case-insensitive input is stored in canonical spelling).
var BC_SERVERS = {
  Asura: true, Bahamut: true, Bismarck: true, Carbuncle: true,
  Cerberus: true, Fenrir: true, Lakshmi: true, Leviathan: true,
  Odin: true, Phoenix: true, Quetzalcoatl: true, Ragnarok: true,
  Shiva: true, Siren: true, Sylph: true, Valefor: true
};
var BC_SIGNUP_PENDING_CAP = 50;    // pending signups total
var BC_SIGNUP_RATE_MAX = 20;       // validated attempts / hour
var BC_SIGNUP_RATE_WINDOW_MS = 3600000;
var BC_SIGNUP_PENDING_TTL_MS = 30 * 86400000;
var BC_SIGNUP_APPROVED_TTL_MS = 14 * 86400000; // unrevealed
var BC_SIGNUP_REJECTED_TTL_MS = 30 * 86400000;
var BC_SIGNUP_AUDIT_CAP = 50;
// 32 unambiguous symbols (no I/O/0/1): one digest byte maps to
// one symbol with no modulo bias.
var BC_CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

function bcNormalizeCharacter(value) {
  if (typeof value !== 'string') return null;
  var name = value.trim();
  if (!/^[A-Za-z]{3,15}$/.test(name)) return null;
  return name.charAt(0).toUpperCase() +
    name.slice(1).toLowerCase();
}

function bcCanonicalServer(value) {
  if (typeof value !== 'string') return null;
  var wanted = value.trim().toLowerCase();
  for (var server in BC_SERVERS) {
    if (server.toLowerCase() === wanted) return server;
  }
  return null;
}

function bcSignupProp(character) {
  return 'SIGNUP_' + character.toLowerCase();
}

function bcSha256Hex(text) {
  var bytes = Utilities.computeDigest(
    Utilities.DigestAlgorithm.SHA_256, text,
    Utilities.Charset.UTF_8);
  var hex = '';
  for (var i = 0; i < bytes.length; i++) {
    var b = bytes[i] & 0xFF;
    hex += (b < 16 ? '0' : '') + b.toString(16);
  }
  return hex;
}

/* ---------- privacy obscure list ----------
 * BC_OBSCURE property: JSON array of character names the
 * admin obscures on request. Public ?fights/?fight responses
 * mask each name (whole-word, case-insensitive, including
 * object keys like party-buff groups and timeline text) as a
 * consistent Player-XXXX alias — even when that character is
 * the uploader. The list itself is NEVER served publicly
 * (that would leak the names); only admin_list returns it.
 * Stored fight files keep the real name, so removing a name
 * from the list un-masks future responses. */
function bcObscureNames(props) {
  var names = [];
  try {
    names = JSON.parse(props.getProperty('BC_OBSCURE') || '[]');
  } catch (e) { names = []; }
  if (!Array.isArray(names)) return [];
  return names.filter(function(n) {
    return typeof n === 'string' && /^[A-Za-z]{3,15}$/.test(n);
  });
}
function bcObscureAlias(name) {
  return 'Player-' +
    bcSha256Hex('obscure:' + name.toLowerCase())
      .slice(0, 4).toUpperCase();
}
function bcMaskObscured(obj) {
  // Default-obscure: every character name in a public response
  // is masked to a consistent Player-XXXX alias UNLESS they
  // have signed up (a KEY_<Character> property exists, created
  // on signup approval -- so claiming reveals all past logs
  // retroactively) or are the uploader. The BC_OBSCURE list
  // overrides signup: an obscured name masks even if signed up.
  // Stored files keep real names; masking is read-time only.
  var props = PropertiesService.getScriptProperties();
  if (obj == null) return obj;
  var all = props.getProperties();
  var revealed = {};
  for (var prop in all) {
    if (prop.indexOf('KEY_') === 0)
      revealed[prop.slice(4).toLowerCase()] = true;
  }
  var forced = {};
  bcObscureNames(props).forEach(function(n) {
    forced[n.toLowerCase()] = true;
  });
  // Collect candidate character names from the payload itself:
  // uploader/player fields, party[].name, party_buffs and
  // party_jobs keys.
  var candidates = {};
  var petNames = {}; // v1.14.1: addon-tagged pets, never masked
  function collect(v) {
    if (Array.isArray(v)) { v.forEach(collect); return; }
    if (!v || typeof v !== 'object') return;
    ['uploader', 'player'].forEach(function(k) {
      if (typeof v[k] === 'string') candidates[v[k]] = true;
    });
    if (Array.isArray(v.party)) v.party.forEach(function(m) {
      if (m && typeof m.name === 'string') {
        candidates[m.name] = true;
        if (m.pet === true) petNames[m.name.toLowerCase()] = true;
      }
    });
    ['party_buffs', 'party_jobs'].forEach(function(k) {
      if (v[k] && typeof v[k] === 'object')
        Object.keys(v[k]).forEach(function(n) { candidates[n] = true; });
    });
    Object.keys(v).forEach(function(k) { collect(v[k]); });
  }
  collect(obj);
  var patterns = [];
  Object.keys(candidates).forEach(function(name) {
    if (!/^[A-Za-z]{3,15}$/.test(name)) return;
    if (petNames[name.toLowerCase()]) return; // tagged pet
    // Old logs (pre-1.14.1) have no pet tag: luopan/avatar
    // names are fixed, so whitelist those only.
    if ('Luopan,Carbuncle,Fenrir,Ifrit,Shiva,Garuda,Titan,Ramuh,Leviathan,Diabolos,CaitSith,Alexander,Odin,Siren,Atomos'.split(',').indexOf(name) >= 0) return;
    var lower = name.toLowerCase();
    if (revealed[lower] && !forced[lower]) return;
    patterns.push({re: new RegExp('\\b' + name + '\\b', 'gi'),
                   alias: bcObscureAlias(name)});
  });
  // Forced-obscure names mask even if absent from candidates
  // (e.g. mentioned only in timeline text).
  Object.keys(forced).forEach(function(lower) {
    if (petNames[lower]) return;
    if (!candidates[lower] &&
        !Object.keys(candidates).some(function(n) {
          return n.toLowerCase() === lower; }))
      patterns.push({re: new RegExp('\\b' + lower + '\\b', 'gi'),
                     alias: bcObscureAlias(lower)});
  });
  if (!patterns.length) return obj;
  function maskString(s) {
    var out = s;
    patterns.forEach(function(p) { out = out.replace(p.re, p.alias); });
    return out;
  }
  function walk(v) {
    if (typeof v === 'string') return maskString(v);
    if (Array.isArray(v)) return v.map(walk);
    if (v && typeof v === 'object') {
      var out = {};
      for (var k in v) out[maskString(k)] = walk(v[k]);
      return out;
    }
    return v;
  }
  return walk(obj);
}

// Random alphanum from Utilities.getUuid() entropy, spread
// through SHA-256 so every symbol is uniform over the
// 32-symbol alphabet (16 chars = 80 bits, 32 chars = 160).
function bcRandomAlphanum(length) {
  var out = '';
  while (out.length < length) {
    var bytes = Utilities.computeDigest(
      Utilities.DigestAlgorithm.SHA_256,
      Utilities.getUuid() + ':' + Utilities.getUuid(),
      Utilities.Charset.UTF_8);
    for (var i = 0; i < bytes.length && out.length < length; i++) {
      out += BC_CODE_ALPHABET.charAt((bytes[i] & 0xFF) % 32);
    }
  }
  return out;
}

function bcGroupCode(code) {
  return code.replace(/(.{4})(?=.)/g, '$1-');
}

function bcConstantTimeEq(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' ||
      a.length !== b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

// Caller must hold the script lock. Entries carry no contact,
// code or key; the array is capped so the property stays small.
function bcSignupAudit(props, action, character) {
  var entries = [];
  try {
    entries = JSON.parse(props.getProperty('SIGNUP_AUDIT') ||
      '[]');
  } catch (e) { entries = []; }
  if (!Array.isArray(entries)) entries = [];
  entries.push({at: Date.now(), action: action,
                character: character});
  if (entries.length > BC_SIGNUP_AUDIT_CAP) {
    entries = entries.slice(-BC_SIGNUP_AUDIT_CAP);
  }
  props.setProperty('SIGNUP_AUDIT', JSON.stringify(entries));
}

// Caller must hold the script lock. Deletes expired records
// (pending >30d, approved-unrevealed >14d together with its
// KEY_<Character>, rejected tombstone >30d) and corrupt
// records, auditing each expiry. Returns the surviving
// records keyed by lowercase character name.
function bcPruneSignups(props) {
  var now = Date.now();
  var all = props.getProperties();
  var records = {};
  for (var prop in all) {
    if (prop.indexOf('SIGNUP_') !== 0 ||
        prop === 'SIGNUP_AUDIT') continue;
    var record = null;
    try { record = JSON.parse(all[prop]); } catch (e) {}
    if (!record || typeof record !== 'object' ||
        Array.isArray(record)) {
      props.deleteProperty(prop);
      continue;
    }
    var character = bcNormalizeCharacter(record.character) ||
      bcNormalizeCharacter(prop.slice(7));
    var expired = false;
    if (record.status === 'pending') {
      expired = now - (Number(record.created) || 0) >
        BC_SIGNUP_PENDING_TTL_MS;
    } else if (record.status === 'approved') {
      expired = now - (Number(record.approved_at) ||
        Number(record.created) || 0) >
        BC_SIGNUP_APPROVED_TTL_MS;
    } else if (record.status === 'rejected') {
      expired = now - (Number(record.rejected_at) ||
        Number(record.created) || 0) >
        BC_SIGNUP_REJECTED_TTL_MS;
    }
    if (expired) {
      if (record.status === 'approved' && character) {
        props.deleteProperty('KEY_' + character);
      }
      props.deleteProperty(prop);
      if (character) bcSignupAudit(props, 'expire', character);
      continue;
    }
    if (character) records[character.toLowerCase()] = record;
  }
  return records;
}

function bcSaveSignup(props, record) {
  props.setProperty(bcSignupProp(record.character),
    JSON.stringify(record));
}

// Global signup rate: BC_SIGNUP_RATE = "windowStartMs|count".
// Caller must hold the script lock. Consumes one attempt and
// returns true, or returns false when the hour is spent.
function bcConsumeSignupRate(props) {
  var parts = String(props.getProperty('BC_SIGNUP_RATE') || '')
    .split('|');
  var start = Number(parts[0]) || 0;
  var count = Number(parts[1]) || 0;
  var now = Date.now();
  if (!start || (now - start) >= BC_SIGNUP_RATE_WINDOW_MS) {
    start = now;
    count = 0;
  }
  if (count >= BC_SIGNUP_RATE_MAX) return false;
  props.setProperty('BC_SIGNUP_RATE', start + '|' + (count + 1));
  return true;
}

function bcWithScriptLock(fn) {
  var lock = LockService.getScriptLock();
  lock.waitLock(30000);
  try {
    return fn();
  } finally {
    lock.releaseLock();
  }
}

function battlecoachSignup(body) {
  var character = bcNormalizeCharacter(body.character);
  if (!character) {
    return jsonOut({ok: false, error: 'bad character name'});
  }
  var server = bcCanonicalServer(body.server);
  if (!server) {
    return jsonOut({ok: false, error: 'unknown server'});
  }
  if (body.agree !== true) {
    return jsonOut({ok: false, error: 'agreement required'});
  }
  var contact = '';
  if (body.contact !== undefined && body.contact !== null) {
    if (typeof body.contact !== 'string' ||
        body.contact.length > 80 ||
        /[<>\x00-\x1F\x7F]/.test(body.contact)) {
      return jsonOut({ok: false, error: 'bad contact'});
    }
    contact = body.contact.trim();
  }
  return bcWithScriptLock(function() {
    var props = PropertiesService.getScriptProperties();
    var records = bcPruneSignups(props);
    // Only validated attempts spend the global rate; a
    // duplicate or queue-full answer still spent one.
    if (!bcConsumeSignupRate(props)) {
      return jsonOut({ok: false, error: 'too many signup ' +
        'attempts - try again later'});
    }
    var existing = records[character.toLowerCase()];
    if (props.getProperty('KEY_' + character) ||
        (existing && (existing.status === 'pending' ||
                      existing.status === 'approved'))) {
      return jsonOut({ok: false, error: 'character already ' +
        'registered or pending'});
    }
    var pending = 0;
    for (var name in records) {
      if (records[name].status === 'pending') pending++;
    }
    if (pending >= BC_SIGNUP_PENDING_CAP) {
      return jsonOut({ok: false, error: 'signup queue is ' +
        'full - try again later'});
    }
    var code = bcRandomAlphanum(16);
    var record = {
      character: character, server: server, contact: contact,
      created: Date.now(), status: 'pending',
      // Only the hash is stored; the code is returned once
      // below and never stored or logged.
      code_hash: bcSha256Hex(code)
    };
    bcSaveSignup(props, record);
    bcSignupAudit(props, 'signup', character);
    return jsonOut({ok: true, status: 'pending',
                    character: character,
                    code: bcGroupCode(code)});
  });
}

function battlecoachSignupReveal(body) {
  var generic = {ok: false, error: 'invalid character or code'};
  var character = bcNormalizeCharacter(body.character);
  if (!character || typeof body.code !== 'string') {
    return jsonOut(generic);
  }
  var code = body.code.replace(/[-\s]/g, '').toUpperCase();
  return bcWithScriptLock(function() {
    var props = PropertiesService.getScriptProperties();
    var records = bcPruneSignups(props);
    var record = records[character.toLowerCase()];
    // Unknown character: same generic error, and no fail
    // counter is written, so random names cannot spam
    // Script Properties.
    if (!record) return jsonOut(generic);
    if (bcKeyLocked('signup', character)) {
      return jsonOut({ok: false, error: 'too many failed ' +
        'attempts - try again later'});
    }
    if (!/^[A-Z0-9]{16}$/.test(code) ||
        !bcConstantTimeEq(bcSha256Hex(code),
                          record.code_hash || '')) {
      bcRecordKeyFail('signup', character);
      return jsonOut(generic);
    }
    bcClearKeyFails('signup', character);
    if (record.status === 'pending') {
      return jsonOut({ok: true, status: 'pending'});
    }
    if (record.status === 'rejected') {
      return jsonOut({ok: true, status: 'rejected'});
    }
    if (record.status === 'revealed') {
      return jsonOut({ok: true, status: 'revealed'});
    }
    if (record.status === 'approved') {
      var key = record.key ||
        props.getProperty('KEY_' + character);
      if (!key) return jsonOut(generic);
      // One-time reveal: the key field leaves the record
      // here; KEY_<Character> is its durable home.
      record.status = 'revealed';
      record.revealed_at = Date.now();
      delete record.key;
      bcSaveSignup(props, record);
      bcSignupAudit(props, 'reveal', character);
      return jsonOut({ok: true, status: 'approved',
                      character: character,
                      server: record.server, key: key});
    }
    return jsonOut(generic);
  });
}

// Caller must hold the script lock. Returns an error string,
// or null when the admin key checks out. Fails closed when
// ADMIN_KEY is unset or copies any KEY_/DELETE_KEY_ value.
function bcAdminAuth(props, body) {
  var adminKey = props.getProperty('ADMIN_KEY');
  if (!adminKey) return 'admin not configured';
  var all = props.getProperties();
  for (var prop in all) {
    if (/^(KEY|DELETE_KEY)_/.test(prop) &&
        all[prop] === adminKey) {
      return 'admin not configured';
    }
  }
  if (bcKeyLocked('admin', '')) {
    return 'too many failed key attempts - try again later';
  }
  if (!bcConstantTimeEq(body.admin_key, adminKey)) {
    bcRecordKeyFail('admin', '');
    return 'key rejected';
  }
  bcClearKeyFails('admin', '');
  return null;
}

function battlecoachAdminList(body) {
  return bcWithScriptLock(function() {
    var props = PropertiesService.getScriptProperties();
    var authError = bcAdminAuth(props, body);
    if (authError) return jsonOut({ok: false, error: authError});
    var records = bcPruneSignups(props);
    var pending = [];
    var signups = [];
    var counts = {pending: 0, approved: 0, rejected: 0,
                  revealed: 0};
    for (var name in records) {
      var record = records[name];
      if (counts.hasOwnProperty(record.status)) {
        counts[record.status]++;
      }
      // Explicit field pick: code_hash and key never list.
      var row = {character: record.character,
                 server: record.server,
                 contact: record.contact || '',
                 created: record.created,
                 status: record.status};
      signups.push(row);
      if (record.status === 'pending') pending.push(row);
    }
    var byCreated = function(a, b) {
      return (Number(a.created) || 0) -
        (Number(b.created) || 0);
    };
    pending.sort(byCreated);
    signups.sort(byCreated);
    return jsonOut({ok: true, pending: pending,
                    signups: signups, counts: counts,
                    obscure: bcObscureNames(props)});
  });
}

function battlecoachAdminApprove(body) {
  return bcWithScriptLock(function() {
    var props = PropertiesService.getScriptProperties();
    var authError = bcAdminAuth(props, body);
    if (authError) return jsonOut({ok: false, error: authError});
    var character = bcNormalizeCharacter(body.character);
    if (!character) {
      return jsonOut({ok: false, error: 'bad character name'});
    }
    var records = bcPruneSignups(props);
    var record = records[character.toLowerCase()];
    if (!record || record.status !== 'pending') {
      return jsonOut({ok: false, error: 'no pending signup ' +
        'for this character'});
    }
    var key = bcRandomAlphanum(32);
    props.setProperty('KEY_' + character, key);
    record.status = 'approved';
    record.approved_at = Date.now();
    // The key also sits in the record ONLY until reveal
    // (the reveal answer needs it and the admin response
    // must not carry it); reveal deletes this field, and
    // KEY_<Character> above is the durable copy. Rejecting
    // before reveal deletes both.
    record.key = key;
    bcSaveSignup(props, record);
    bcSignupAudit(props, 'approve', character);
    return jsonOut({ok: true, character: character,
                    status: 'approved'});
  });
}

function battlecoachAdminReject(body) {
  return bcWithScriptLock(function() {
    var props = PropertiesService.getScriptProperties();
    var authError = bcAdminAuth(props, body);
    if (authError) return jsonOut({ok: false, error: authError});
    var character = bcNormalizeCharacter(body.character);
    if (!character) {
      return jsonOut({ok: false, error: 'bad character name'});
    }
    var records = bcPruneSignups(props);
    var record = records[character.toLowerCase()];
    if (!record || (record.status !== 'pending' &&
                    record.status !== 'approved')) {
      return jsonOut({ok: false, error: 'no pending or ' +
        'approved signup for this character'});
    }
    var wasApproved = record.status === 'approved';
    record.status = 'rejected';
    record.rejected_at = Date.now();
    delete record.key;
    bcSaveSignup(props, record);
    if (wasApproved) {
      // Revoke the unrevealed key.
      props.deleteProperty('KEY_' + character);
    }
    bcSignupAudit(props, 'reject', character);
    return jsonOut({ok: true, character: character,
                    status: 'rejected'});
  });
}

// Revoke/delete a signup in ANY status (pending, approved,
// revealed, rejected): deletes KEY_<Character> and the signup
// record. Reject cannot do this for revealed signups — this
// is the test-signup / remove-a-player path.
function battlecoachAdminRevoke(body) {
  return bcWithScriptLock(function() {
    var props = PropertiesService.getScriptProperties();
    var authError = bcAdminAuth(props, body);
    if (authError) return jsonOut({ok: false, error: authError});
    var character = bcNormalizeCharacter(body.character);
    if (!character) {
      return jsonOut({ok: false, error: 'bad character name'});
    }
    var records = bcPruneSignups(props);
    var record = records[character.toLowerCase()];
    var hasKey = !!props.getProperty('KEY_' + character);
    if (!record && !hasKey) {
      return jsonOut({ok: false, error: 'no signup for ' +
        'this character'});
    }
    props.deleteProperty('KEY_' + character);
    props.deleteProperty(bcSignupProp(character));
    bcSignupAudit(props, 'revoke', character);
    return jsonOut({ok: true, character: character,
                    status: 'revoked'});
  });
}

// Add/remove a character on the privacy obscure list.
// Admin-only; the list is returned by admin_list only.
function battlecoachAdminObscure(body, add) {
  return bcWithScriptLock(function() {
    var props = PropertiesService.getScriptProperties();
    var authError = bcAdminAuth(props, body);
    if (authError) return jsonOut({ok: false, error: authError});
    var character = bcNormalizeCharacter(body.character);
    if (!character) {
      return jsonOut({ok: false, error: 'bad character name'});
    }
    var names = bcObscureNames(props);
    var lower = character.toLowerCase();
    var present = names.some(function(n) {
      return n.toLowerCase() === lower;
    });
    if (add && !present) names.push(character);
    if (!add) {
      names = names.filter(function(n) {
        return n.toLowerCase() !== lower;
      });
    }
    props.setProperty('BC_OBSCURE', JSON.stringify(names));
    bcSignupAudit(props, add ? 'obscure-add' : 'obscure-remove',
                  character);
    return jsonOut({ok: true, character: character,
                    alias: bcObscureAlias(character),
                    obscure: names});
  });
}
