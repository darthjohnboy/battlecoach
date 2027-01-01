--[[
VanaLogs v1.13.9 (formerly BattleCoach)
Battle logs and coaching for Final Fantasy XI
Logs a fight as it happens, then gives a post-fight report with
plain strategy recommendations based only on what was observed.

Commands:
  //vana              toggle panel
  //vana on|off       show/hide panel
  //vana report       print last/current fight report
  //vana log [n]      print last n timeline events (default 20)
  //vana start|stop   force fight start / end + report
  //vana reset        clear current fight
  //vana auto on|off  auto report when a fight ends (default on)
  //vana live on|off  live mid-fight alerts (default on)
  //vana aoe [on|off|demo|ring N|cone N|clear|cal ...]
  //vana graph [export|open]  FFLogs-style party DPS HTML
  //vana upload [now]  upload last fight to the VanaLogs site
  //vana upload flush  send already-queued fights (no re-queue)
  //vana upload auto on|off  auto-upload at fight end (default off; needs upload_config.json)
  //vana upload status  last upload result + prune state
  //vana upload prune [days|off]  auto-delete uploaded (_sent) fights older than days (default 5, 0/off = keep)
  //vana category <name|auto|list>  tag category (auto = detect)
  //vana diff <ve|e|n|d|vd|off>  HTMB/Ambuscade difficulty tag (sticky;
                               auto-detected on entry when the game states it)
  //vana diff prompt on|off   untagged-difficulty prompt at fight start
  //vana diff clearzone on|off  clear sticky tag leaving an HTMB/Ambuscade arena
  //vana ep start|stop|status  Exemplar session aggregate
  //vana update [check|auto on|off]  GitHub auto-update
  //vana skin [xi|plain]  panel skin (bare = toggle, default xi)
  //vana feature <name> on|off|list  feature toggles (default all on)
  //vana font <8-20>  panel font size (saved, resizes panel)
  //vana help

//coach, //blog and //battlecoach are aliases for //vana
(every command above works with any of them).
]]

_addon.name = 'VanaLogs'
_addon.author = 'Bruno'
_addon.version = '1.14.1'
_addon.commands = {'vana', 'coach', 'blog', 'battlecoach'}

local res = require('resources')
local texts = require('texts')
local config = require('config')
local _has_images, images = pcall(require, 'images')
if not _has_images then images = nil end
local _has_packets, packets = pcall(require, 'packets')
if not _has_packets then packets = nil end

-- Fresh-install defaults only: config.load merges these under any
-- saved settings, so existing users keep their choices. AoE ring
-- and auto-upload start off (ring is approximate; upload needs a
-- key configured first); live alerts + auto report start on.
-- Existing install? A saved settings file predating this load.
-- Fresh installs get quiet defaults (AoE/auto-upload off) and no
-- one-time noise-toggle notice; existing installs get it once.
-- v1.13.1 folder rename: the addon folder is now
-- addons/vanalogs/ (was addons/battlecoach/). Migration from
-- ../battlecoach/data/ (or ../battlecoach_old/data/ if the old
-- folder was renamed by hand) copies settings*.xml and queued
-- fights per-file, never overwriting. upload_config.json is
-- quality-aware (v1.13.3): a standalone config (receiver url +
-- usable keys, no xichecklist_config) ALWAYS wins - it is never
-- replaced by an older combined/legacy config, and if the copy
-- that landed here is legacy while a standalone one still sits
-- in an old folder, the standalone one is restored (legacy kept
-- as upload_config.json.legacy.bak). This was the Dec 29 bug:
-- the standalone config was lost in the rename and uploads
-- silently failed with "no key configured".
local _migrated_from_battlecoach = 0
-- (global, not local: main chunk is at Lua's 200-local limit)
_VANALOGS_CONFIG_RESTORED = false
do
    local base = windower.addon_path or ''
    local norm = base:gsub('\\', '/')
    local parent = norm:match('^(.*/)vanalogs/$')
        or norm:match('^(.*/)vanalogs$')
    if parent then
        local sources = {parent .. 'battlecoach/data/',
            parent .. 'battlecoach_old/data/'}
        local function read_file(path)
            local fh = io.open(path, 'rb')
            if not fh then return nil end
            local body = fh:read('*a'); fh:close()
            return body
        end
        local function exists(path)
            return read_file(path) ~= nil
        end
        local function list_dir(dir)
            local names = {}
            if windower.get_dir then
                local ok, list = pcall(windower.get_dir, dir)
                if ok and type(list) == 'table' then
                    for k, v in pairs(list) do
                        local name = type(v) == 'string' and v
                            or (type(k) == 'string' and k or nil)
                        if name then
                            name = name:match('([^/\\]+)$') or name
                            names[#names + 1] = name
                        end
                    end
                end
            end
            return names
        end
        local function ensure_dir(dir)
            pcall(function()
                if windower.create_dir then
                    windower.create_dir(dir)
                end
            end)
        end
        local function write_file(dst, body)
            local fo = io.open(dst, 'wb')
            if not fo then return false end
            fo:write(body); fo:close()
            return true
        end
        local function copy_new(src, dst)
            if exists(dst) then return false end -- never overwrite
            local body = read_file(src)
            if body == nil then return false end
            if not write_file(dst, body) then return false end
            _migrated_from_battlecoach =
                _migrated_from_battlecoach + 1
            return true
        end
        -- Standalone = own receiver url + a usable key and no
        -- pre-decouple xichecklist_config pointer. Loose scan;
        -- key values are never printed or stored.
        local function config_score(body)
            if not body or body == '' then return -1 end
            local function field(k)
                return body:match('"' .. k
                    .. '"%s*:%s*"([^"]*)"') or ''
            end
            local function usable(k)
                return k ~= '' and not k:find('^PASTE%-')
                    and k ~= 'YourCharacterName'
            end
            local url = field('url')
            local has_url = url ~= ''
                and not url:find('RECEIVER-NOT-SET', 1, true)
            local has_key = usable(field('key'))
            local keys_body = body:match(
                '"keys"%s*:%s*{(.-)}') or ''
            for name, k in keys_body:gmatch(
                    '"([^"]+)"%s*:%s*"([^"]*)"') do
                if name ~= 'YourCharacterName'
                   and name ~= 'YourAltName' and usable(k) then
                    has_key = true
                end
            end
            if has_url and has_key
               and field('xichecklist_config') == '' then
                return 2 -- standalone, preserve at all costs
            end
            if has_url or has_key then return 1 end
            return 0 -- legacy/placeholder/unknown
        end
        ensure_dir(base .. 'data')
        -- upload_config: best score wins; ties keep what is here.
        local dest = base .. 'data/upload_config.json'
        local dest_body = read_file(dest)
        local dest_score = config_score(dest_body)
        local best_body, best_score = nil, dest_score
        for _, old in ipairs(sources) do
            local body = read_file(old .. 'upload_config.json')
            local score = config_score(body)
            if score > best_score then
                best_body, best_score = body, score
            end
        end
        if best_body then
            if dest_body and dest_body ~= '' then
                local bak = dest .. '.legacy.bak'
                if exists(bak) then
                    bak = bak .. '.' .. os.time()
                end
                write_file(bak, dest_body)
            end
            if write_file(dest, best_body) then
                _migrated_from_battlecoach =
                    _migrated_from_battlecoach + 1
                _VANALOGS_CONFIG_RESTORED = dest_body ~= nil
            end
        elseif not dest_body then
            -- Nothing better anywhere: first old copy, as before.
            for _, old in ipairs(sources) do
                if copy_new(old .. 'upload_config.json', dest) then
                    break
                end
            end
        end
        -- Settings + queue: per-file, missing only, either source.
        for _, old in ipairs(sources) do
            for _, name in ipairs(list_dir(old)) do
                if name:match('^settings.*%.xml$') then
                    copy_new(old .. name, base .. 'data/' .. name)
                end
            end
            for _, sub in ipairs({'upload_queue/',
                    'upload_queue/_sent/'}) do
                local names = list_dir(old .. sub)
                if #names > 0 then
                    ensure_dir(base .. 'data/upload_queue')
                    if sub:find('_sent') then
                        ensure_dir(base
                            .. 'data/upload_queue/_sent')
                    end
                    for _, name in ipairs(names) do
                        if name:match('%.json$') then
                            copy_new(old .. sub .. name,
                                base .. 'data/' .. sub .. name)
                        end
                    end
                end
            end
        end
    end
end
local had_saved_settings = false
-- v1.12.2 multibox: settings are PER CHARACTER
-- (data/settings_<character>.xml). One shared settings.xml meant
-- sticky difficulty/category, toggles and panel position bled
-- across clients and concurrent saves clobbered each other.
-- First load per character seeds from the legacy settings.xml
-- so nobody loses their setup; after that each character's
-- file is its own. (Character unknown at load = legacy path.)
local settings_rel_path = 'data/settings.xml'
do
    local base = windower.addon_path or ''
    local ok, me = pcall(windower.ffxi.get_player)
    local who = ok and me and type(me.name) == 'string'
        and me.name ~= '' and me.name or nil
    if who then
        settings_rel_path = 'data/settings_'
            .. who:gsub('[^%w_%-]+', '_') .. '.xml'
        local fh = io.open(base .. settings_rel_path, 'r')
        if fh then
            fh:close(); had_saved_settings = true
        else
            local legacy = io.open(base .. 'data/settings.xml', 'r')
            if legacy then
                local body = legacy:read('*a'); legacy:close()
                had_saved_settings = true
                if body and body ~= '' then
                    pcall(function()
                        if windower.create_dir then
                            windower.create_dir(base .. 'data')
                        end
                    end)
                    local out = io.open(base .. settings_rel_path, 'w')
                    if out then out:write(body); out:close() end
                end
            end
        end
    else
        local fh = io.open(base .. 'data/settings.xml', 'r')
        if fh then fh:close(); had_saved_settings = true end
    end
    if not had_saved_settings and windower.get_dir then
        local ok2, list = pcall(windower.get_dir, base .. 'data')
        if ok2 and type(list) == 'table' then
            for k, v in pairs(list) do
                local name = type(v) == 'string' and v
                    or (type(k) == 'string' and k or '')
                if name:match('^settings.*%.xml$') then
                    had_saved_settings = true
                end
            end
        end
    end
end
local defaults = {
    visible = true,
    auto_report = true,
    upload_auto = false,
    prune_days = 5, -- delete uploaded (_sent) fights older than this; 0 = keep
    category = '', -- manual tag; '' = auto-detect
    difficulty = '', -- HTMB/Ambuscade tag VE/E/N/D/VD; '' = untagged
    diff_prompt = true, -- prompt once/fight if HTMB/Ambuscade untagged
    diff_clear_on_zone = false, -- opt-in: clear sticky leaving arena
    noise_notice_seen = false, -- one-time toggle notice (existing installs)
    live = true,
    skin = 'xi', -- 'xi' FFXI-window look | 'plain' original
    features = {bosshp = true, mechanics = true, bestkill = true,
                partyuptime = true, wseff = true,
                deathrecap = true, parse = true},
    aoe = false,
    aoe_cal = {fov = 95, pitch = 32, cam = 7.5, rot = 5, ver = 3},
    pos = {x = 420, y = 120},
    font_ver = 2,
    font_size = 12, -- //vana font <8-20>, persisted
    text = {font = 'Segoe UI', size = 12, alpha = 255,
            red = 255, green = 255, blue = 255},
    bg = {alpha = 170, red = 12, green = 16, blue = 10, visible = true},
    flags = {draggable = true, bold = false},
    padding = 8,
}
local _ok_settings, settings = pcall(config.load, defaults,
    settings_rel_path)
if not _ok_settings or type(settings) ~= 'table' then
    settings = config.load(defaults)
end
-- v1.3.7: bigger, cleaner font. Saved settings would otherwise keep
-- Consolas 10 forever, so migrate once (font_ver stamp).
if settings.font_ver ~= 2 then
    settings.font_ver = 2
    settings.text = settings.text or {}
    settings.text.font = 'Segoe UI'
    settings.text.size = 12
    settings.padding = 8
    settings:save()
end

-- v1.9 feature toggles: every analysis feature can be turned
-- off individually; defaults all on, persisted in settings.
local FEATURES = {
    {key = 'bosshp', label = 'Boss HP% timeline'},
    {key = 'mechanics', label = 'Mechanic timeline'},
    {key = 'bestkill', label = 'Compare best kill (site)'},
    {key = 'partyuptime', label = 'Party buff/debuff uptime'},
    {key = 'wseff', label = 'WS efficiency'},
    {key = 'deathrecap', label = 'Death recap'},
    {key = 'parse', label = 'Parse stats (per-player acc/crit/multi/defense)'},
}
local FEATURE_ALIAS = {boss='bosshp', hp='bosshp', bosshp='bosshp',
    mech='mechanics', mechanics='mechanics', mechanic='mechanics',
    best='bestkill', bestkill='bestkill', compare='bestkill',
    party='partyuptime', buffs='partyuptime', uptime='partyuptime',
    partyuptime='partyuptime', ws='wseff', wseff='wseff',
    efficiency='wseff', death='deathrecap', recap='deathrecap',
    deathrecap='deathrecap',
    parse='parse', parser='parse'}
settings.features = type(settings.features) == 'table'
    and settings.features or {}
for _, f in ipairs(FEATURES) do
    if settings.features[f.key] == nil then
        settings.features[f.key] = true
    end
end
local function feature_on(key)
    return settings.features[key] ~= false
end
local function feature_snapshot()
    local out = {}
    for _, f in ipairs(FEATURES) do out[f.key] = feature_on(f.key) end
    return out
end
local function feature_list_lines()
    local lines = {'features (//vana feature <name> on|off):'}
    for _, f in ipairs(FEATURES) do
        lines[#lines + 1] = string.format('  %-14s %-4s %s', f.key,
            feature_on(f.key) and 'on' or 'off', f.label)
    end
    return lines
end

settings.font_size = math.max(8, math.min(20,
    math.floor(tonumber(settings.font_size) or 12)))
local box = texts.new('${body}', settings)
box.body = 'VanaLogs'

-- 188/189 are the weapon-skill miss/no-effect messages; 324 is
-- an ABILITY miss (see JA_MSG below), not a WS miss.
local WS_MISS = {[188]=true, [189]=true, [659]=true}
local DEATH_MSG = {[6]=true, [20]=true, [113]=true, [406]=true,
                   [605]=true, [646]=true}
local WEAR_MSG = {[64]=true, [204]=true, [206]=true, [350]=true,
                  [531]=true, [341]=true, [342]=true}
local ENFEEBLE_LAND = {[236]=true, [237]=true, [268]=true, [271]=true}
local RESIST_MSG = {[75]=true, [85]=true, [284]=true,
                    [653]=true, [654]=true}

-- Status effects worth flagging when they land on you.
local BAD_STATUS = {}
for _, n in ipairs({
    'Silence', 'Amnesia', 'Paralysis', 'Petrification', 'Sleep',
    'Stun', 'Terror', 'Charm', 'Doom', 'Curse', 'Plague',
    'Disease', 'Slow', 'Elegy', 'Blindness', 'Poison', 'Bio',
    'Dia', 'Weight', 'Bind', 'Accuracy Down', 'Attack Down',
    'Defense Down', 'Evasion Down', 'Magic Def. Down',
}) do BAD_STATUS[n:lower()] = true end

-- Enemy self-buffs that make Dispel / Finale worth a slot.
local DISPEL_WORTHY = {}
for _, n in ipairs({
    'Protect', 'Shell', 'Haste', 'Stoneskin', 'Phalanx', 'Regen',
    'Refresh', 'Blink', 'Aquaveil', 'Ice Spikes', 'Shock Spikes',
    'Blaze Spikes', 'Enfire', 'Enblizzard', 'Enaero', 'Enstone',
    'Enthunder', 'Enwater', 'Barfire', 'Barblizzard', 'Baraero',
    'Barstone', 'Barthunder', 'Barwater', 'Barsleep', 'Barparalyze',
    'Barblind', 'Barsilence', 'Barpetrify', 'Barpoison',
    'Shellra', 'Protectra', 'Hastega', 'Regen II', 'Regen III',
    'Regen IV', 'Regen V', 'Protect II', 'Protect III',
    'Protect IV', 'Protect V', 'Shell II', 'Shell III',
    'Shell IV', 'Shell V', 'Haste II',
}) do DISPEL_WORTHY[n:lower()] = true end

-- Buffs whose uptime actually moves your damage / survival.
local KEY_BUFF = {}
for _, n in ipairs({
    'Haste', 'March', 'Minuet', 'Madrigal', 'Chaos Roll',
    'Samurai Roll', 'Fighter\'s Roll', 'Rogue\'s Roll',
    'Corsair\'s Roll', 'Magus\'s Roll', 'Gallant\'s Roll',
    'Protect', 'Shell', 'Stoneskin', 'Phalanx', 'Regen',
    'Refresh', 'Berserk', 'Last Resort', 'Hasso', 'Seigan',
    'Counterstance', 'Innundation', 'Dia', 'Geo-Haste',
    'Indi-Haste', 'Boost-STR', 'Boost-DEX', 'Boost-AGI',
    'Boost-VIT', 'Boost-INT', 'Boost-MND', 'Boost-CHR',
    'Sublimation: Activated', 'Composure', 'Temper',
    'Enfire', 'Enblizzard', 'Enaero', 'Enstone', 'Enthunder',
    'Enwater', 'Endark', 'Enlight', 'Auspice', 'Stalwart',
    'Bravera', 'Fighter\'s Roll',
}) do KEY_BUFF[n:lower()] = true end

local F
local last_fight = nil
local EP = nil -- v1.7 Exemplar session aggregate
local tp_cache, tp_cache_at = 0, 0

local function new_fight(now)
    return {
        active = false, start = now or os.time(), ended = nil,
        last_combat = 0, last_action = 0,
        target_name = nil, target_id = nil,
        events = {}, dealt = 0, taken = 0, healed = 0,
        melee_hit = 0, melee_miss = 0, ranged_hit = 0,
        ranged_miss = 0, ws = {}, ws_all = {}, ws_count = 0, ws_all_count = 0,
        ws_miss = 0, ws_tp_sum = 0,
        tp_overcap_secs = 0, tp_full_secs = 0,
        by_dealt = {}, by_taken = {}, enemy_moves = {},
        enemy_spells = {}, enemy_buff_casts = 0,
        enemy_buff_names = {}, debuffs_on_me = {},
        debuff_resisted = 0, buff_secs = {}, party_buffs = {}, sample_secs = 0,
        last_sample = 0, deaths = {}, hate_flips = 0,
        hate_holder = nil, hate_src = nil, hate_mob_id = nil,
        hate_on_me_secs = 0, hate_obs = {}, last_enemy_id = nil,
        last_enemy_at = 0,
        max_hit_taken = 0, max_hit_name = nil,
        low_hp_secs = 0, min_hpp = 100, dispels = 0,
        silences = 0, stuns = 0, cures_cast = 0,
        interrupts = 0, skillchains = 0, sc_damage = 0,
        -- v1.12.8: skillchains are separate from personal
        -- dealt/DPS. skillchains/sc_damage = chains YOU
        -- closed; sc_party_* = whole-party totals.
        sc_party_damage = 0, sc_party_count = 0,
        mobs = {}, -- enemy ids involved in THIS fight
        party = {}, -- v1.4 graph: per-friendly buckets
        dot_segs = {}, dot_active = {}, -- v1.14 DoT estimates
        phases = {}, graph_events = {}, -- Aminon analysis
        enemies = {}, category = nil, zone = nil, zone_id = nil,
        difficulty = nil,
        important = false,
        boss_hp = {}, boss_name = nil, last_boss_at = -99,
        last_boss_hpp = nil, party_debuffs = {}, recent = {},
        last_ws_at = nil, features = nil, jobs = {}, self_job = nil,
    }
end
F = new_fight()

local function chat(msg)
    windower.add_to_chat(207, 'VanaLogs: ' .. msg)
end

-- Live-fight snapshot: an auto-update reload (or any reload) mid-
-- fight must not lose the fight. The active fight table is plain
-- data, so it is serialized every ~10s while fighting and on
-- unload, and restored on load when fresh (<10 min). Cleared
-- when the fight ends or is reset.
-- v1.12.2 multibox: the snapshot file is PER CHARACTER
-- (data/live_fight_snapshot_<character>.lua) and stamped with
-- the character name inside. The old shared
-- data/live_fight_snapshot.lua let one client restore (and
-- report) another client's fight after a reload; that legacy
-- file is deleted on load and never restored. A snapshot whose
-- stamp does not match this character is refused and discarded.
local legacy_snapshot_path = (windower.addon_path or '')
    .. 'data/live_fight_snapshot.lua'
local function self_character_name()
    local ok, me = pcall(windower.ffxi.get_player)
    if ok and me and type(me.name) == 'string' and me.name ~= '' then
        return me.name
    end
    return nil
end
local function char_file_tag(name)
    return (name or 'unknown'):gsub('[^%w_%-]+', '_')
end
local function snapshot_path()
    local name = self_character_name()
    if not name then return nil end
    return (windower.addon_path or '')
        .. 'data/live_fight_snapshot_' .. char_file_tag(name)
        .. '.lua'
end
local last_snapshot_at = 0
local function serialize_value(v, depth, out)
    local tv = type(v)
    if tv == 'number' then
        if v ~= v or v == math.huge or v == -math.huge then
            out[#out + 1] = '0'
        else out[#out + 1] = tostring(v) end
    elseif tv == 'string' then
        out[#out + 1] = string.format('%q', v)
    elseif tv == 'boolean' then
        out[#out + 1] = tostring(v)
    elseif tv == 'table' and depth < 12 then
        out[#out + 1] = '{'
        for k, val in pairs(v) do
            local tk = type(k)
            if tk == 'number' or tk == 'string' then
                out[#out + 1] = '['
                serialize_value(k, depth + 1, out)
                out[#out + 1] = ']='
                serialize_value(val, depth + 1, out)
                out[#out + 1] = ','
            end
        end
        out[#out + 1] = '}'
    else
        out[#out + 1] = 'nil'
    end
end
-- v1.12.5 freeze fix: the 10s full-fight snapshot was the only
-- heavy synchronous job on a 10s cadence (380KB on PC after a
-- long session, x3 multibox clients, hundreds of thousands of
-- string fragments for the Lua 5.1 GC every write). Now: 60s
-- interval, per-character stagger so clients do not write in
-- the same second, and a slim copy - timeline/WS/graph tails
-- capped, party buckets coarsened to 15s in the snapshot only.
-- Totals/counters stay exact; only old-tail resolution drops
-- if a reload restores from it. Unload still persists at once.
local persist_fight_snapshot
do
local function tail_copy(list, cap)
    if type(list) ~= 'table' then return list end
    local n = #list
    if n <= cap then return list end
    local out = {}
    for i = n - cap + 1, n do out[#out + 1] = list[i] end
    return out
end
local function snapshot_fight_copy(f)
    local copy = {}
    for k, v in pairs(f) do
        if type(k) ~= 'string' or k:sub(1, 1) ~= '_' then
            copy[k] = v
        end
    end
    copy.events = tail_copy(f.events, 150)
    copy.graph_events = tail_copy(f.graph_events, 200)
    copy.boss_hp = tail_copy(f.boss_hp, 300)
    copy.ws = tail_copy(f.ws, 250)
    copy.ws_all = tail_copy(f.ws_all, 500)
    copy.recent = nil -- death-recap ring, rebuilds in seconds
    if type(f.party) == 'table' then
        local party = {}
        local horizon = math.max(0, os.time() - (f.start or 0)
            - 300)
        for id, e in pairs(f.party) do
            if type(e) == 'table' then
                local ec = {}
                for k, v in pairs(e) do ec[k] = v end
                for _, key in ipairs({'dealt_b', 'taken_b',
                                      'healed_b'}) do
                    local b = e[key]
                    if type(b) == 'table' then
                        local nb = {}
                        for sec, val in pairs(b) do
                            if type(sec) == 'number' then
                                if sec < horizon then
                                    local a = math.floor(sec / 60)
                                        * 60
                                    if key == 'active_b' then
                                        nb[a] = true
                                    else
                                        nb[a] = (nb[a] or 0) + val
                                    end
                                else
                                    nb[sec] = val
                                end
                            end
                        end
                        nb._r15 = math.max(b._r15 or 0, horizon)
                        nb._r60 = math.max(b._r60 or 0,
                            math.floor(horizon / 60) * 60)
                        ec[key] = nb
                    end
                end
                party[id] = ec
            else
                party[id] = e
            end
        end
        copy.party = party
    end
    return copy
end
persist_fight_snapshot = function()
    if not F or not F.active then return false end
    local name = self_character_name()
    local path = snapshot_path()
    if not name or not path then return false end
    if _addon._trim_memory then pcall(_addon._trim_memory, false) end
    pcall(function()
        if windower.create_dir then
            windower.create_dir((windower.addon_path or '')
                .. 'data')
        end
    end)
    local fh = io.open(path, 'w')
    if not fh then return false end
    -- Stream in chunks: one giant fragment table + concat was a
    -- transient allocation spike on long EP chains.
    local out = {'return {saved_at=', tostring(os.time()),
                 ',character=', string.format('%q', name),
                 ',fight='}
    local ok = pcall(function()
        serialize_value(snapshot_fight_copy(F), 0, out)
        out[#out + 1] = '}\n'
        for i = 1, #out, 4096 do
            fh:write(table.concat(out, '', i,
                math.min(#out, i + 4095)))
        end
    end)
    fh:close()
    if not ok then os.remove(path) return false end
    last_snapshot_at = os.time()
    return true
end
end
local function clear_fight_snapshot()
    -- Own snapshot only; other clients' files are theirs.
    local path = snapshot_path()
    if path then os.remove(path) end
end
local function restore_fight_snapshot()
    -- Legacy shared snapshot: never restore, always discard.
    os.remove(legacy_snapshot_path)
    local name = self_character_name()
    local path = snapshot_path()
    if not name or not path then return false end
    local fh = io.open(path, 'r')
    if not fh then return false end
    local body = fh:read('*a') or ''
    fh:close()
    local chunk = loadstring and loadstring(body)
    if not chunk then clear_fight_snapshot() return false end
    if setfenv then setfenv(chunk, {}) end
    local ok, snap = pcall(chunk)
    local now = os.time()
    if not ok or type(snap) ~= 'table'
        or type(snap.fight) ~= 'table'
        or not snap.fight.active
        or type(snap.character) ~= 'string'
        or snap.character:lower() ~= name:lower()
        or type(snap.saved_at) ~= 'number'
        or now - snap.saved_at >= 600
        or snap.saved_at > now + 60
        or type(snap.fight.start) ~= 'number' then
        clear_fight_snapshot()
        return false
    end
    local restored = new_fight(snap.fight.start)
    for k, v in pairs(snap.fight) do restored[k] = v end
    if snap.fight.sc_party_damage == nil then
        -- Pre-v1.12.8 snapshot: dealt included skillchain
        -- damage. Back it out of the totals so personal DPS
        -- stays personal after the update reload; per-second
        -- buckets keep the old SC (timing unknown), totals
        -- and the party SC row reconcile from here.
        local sc_dmg, sc_cnt = 0, 0
        for _, e in pairs(restored.party or {}) do
            if type(e) == 'table' then
                sc_dmg = sc_dmg + (e.sc_damage or 0)
                sc_cnt = sc_cnt + (e.sc_count or 0)
                e.dealt = math.max(0,
                    (e.dealt or 0) - (e.sc_damage or 0))
            end
        end
        restored.dealt = math.max(0,
            (restored.dealt or 0) - (restored.sc_damage or 0))
        restored.sc_party_damage = sc_dmg
        restored.sc_party_count = sc_cnt
    end
    restored.active = true
    restored.ended = nil
    -- Grace period: do not quiet-end on the first sample just
    -- because the reload took a while. Duration still ends at
    -- last_action if no more combat happens.
    restored.last_combat = now
    F = restored
    chat('restored live fight'
        .. (F.target_name and (' vs ' .. F.target_name) or '')
        .. ' after reload (snapshot '
        .. math.max(0, now - snap.saved_at)
        .. 's old). //vana reset to discard it.')
    return true
end

-- v1.2 live coaching: chat alert + flashing panel banner,
-- per-trigger cooldowns so it coaches instead of spamming.
local log_event -- forward (defined below)
local alert_at = {}
local flash_text, flash_until = nil, 0
local function live_alert(key, msg, cooldown)
    if not settings.live or not F.active then return end
    local now = os.clock()
    if alert_at[key] and now - alert_at[key] < (cooldown or 15) then
        return
    end
    alert_at[key] = now
    flash_text, flash_until = msg, now + 4
    windower.add_to_chat(123, '>> VanaLogs LIVE: ' .. msg)
    log_event('LIVE: ' .. msg)
end

local function buff_name(id)
    local b = res and res.buffs and res.buffs[id]
    return (b and (b.en or b.english)) or ('buff ' .. tostring(id))
end

local function mob_name(id)
    if not id then return '?' end
    local ok, mob = pcall(windower.ffxi.get_mob_by_id, id)
    if ok and mob and mob.name then return mob.name end
    return 'mob ' .. tostring(id)
end

local function get_mob(id)
    if not id then return nil end
    local ok, mob = pcall(windower.ffxi.get_mob_by_id, id)
    if ok then return mob end
    return nil
end

local function get_mob_by_index_safe(index)
    if not index then return nil end
    local ok, mob = pcall(windower.ffxi.get_mob_by_index, index)
    if ok then return mob end
    return nil
end


-- v1.9.1 job capture: self from get_player(); party/alliance jobs
-- are NOT in get_party() (HP/MP/TP only), they ride 0x0DD (party
-- member update) / 0x0DF (char update, job change/zone-in) packets.
-- Cache by member id + name; same-zone members only (FFXI limit).
local party_jobs = {} -- [id] = {job,sub_job,job_level,sub_job_level,name}
-- Party buff cache from incoming 0x076. get_party() members do NOT
-- carry a buffs field (that was the empty party_buffs bug); the
-- client sends 0x076 whenever a party member gains/loses a buff.
-- Layout (verified against Windower-community 0x076 parsers):
-- 244 bytes = 4-byte header + 5 records x 48 bytes, one per OTHER
-- party member (self rides 0x037/get_player().buffs; alliance
-- members are not in this packet). Record: +0 u32 member id (LE),
-- +4 u16 index, +6 u16 pad, +8..15 packed high 2 bits of the 32
-- buff ids (4 buffs per byte, low pair first), +16..47 low byte
-- of each buff id. buff_id = low + 256 * high2; 255 = empty slot.
-- Trusts appear only if the client includes them as party members.
local party_buff_cache = {} -- [member_id] = {buffs={ids}, at=}
local current_buffs = {} -- [member_id|name] = {buff_name=true}
local function parse_party_buff_packet(data)
    if type(data) ~= 'string' or #data < 4 then return end
    local cache = {}
    for k = 0, 4 do
        local base = 4 + k * 48 -- 0-based record start
        if #data < base + 48 then break end
        local id = data:byte(base + 1)
            + data:byte(base + 2) * 256
            + data:byte(base + 3) * 65536
            + data:byte(base + 4) * 16777216
        if id ~= 0 then
            local buffs, set = {}, {}
            for i = 1, 32 do
                local low = data:byte(base + 16 + i)
                local hb = data:byte(base + 9
                    + math.floor((i - 1) / 4))
                local high = math.floor(hb
                    / 4 ^ ((i - 1) % 4)) % 4
                local bid = low + 256 * high
                if bid ~= 0 and bid ~= 255 then
                    buffs[#buffs + 1] = bid
                    set[buff_name(bid)] = true
                end
            end
            cache[id] = {buffs = buffs, at = os.time()}
            current_buffs[id] = set
        end
    end
    -- Snapshot semantics: members absent from the packet left the
    -- party (or lost all slots); drop their cached buffs.
    for key in pairs(current_buffs) do
        if type(key) == 'number' and not cache[key] then
            current_buffs[key] = nil
        end
    end
    party_buff_cache = cache
end
local party_jobs_by_name = {}
-- v1.12.4 perf: party cache. get_party() was scanned on EVERY
-- action packet (friendly_ids + is_party_member inside is_enemy
-- + pet_owner x3 per sub-action), x3 clients multibox. Cache
-- member ids/names/pets once, refresh at most 1x/sec (the 1s
-- sample tick naturally drives it), and invalidate on zone /
-- party change. Packet handlers read the cache only.
local party_cache = {at = -10, members = {}, ids = {},
    names = {}, friendly = {}, pet_owner = {}}
party_cache.refresh = function(force)
    local now = os.clock()
    if not force and now - party_cache.at < 1 then
        return party_cache
    end
    party_cache.at = now
    local members, ids, names, friendly, owners =
        {}, {}, {}, {}, {}
    local me = windower.ffxi.get_player()
    if me and me.id then
        friendly[me.id] = true
        if me.pet_index then
            local pet = get_mob_by_index_safe(me.pet_index)
            if pet and pet.id then
                friendly[pet.id] = true
                owners[pet.id] = me.id
            end
        end
    end
    local ok, party = pcall(windower.ffxi.get_party)
    if ok and type(party) == 'table' then
        local function scan(tbl)
            for _, m in pairs(tbl) do
                if type(m) == 'table' then
                    if m.name or m.mob then
                        local mid = m.mob and m.mob.id
                        members[#members + 1] =
                            {name = m.name, id = mid,
                             mob = m.mob, raw = m}
                        if m.name then names[m.name] = true end
                        if mid then
                            ids[mid] = true
                            friendly[mid] = true
                            if m.mob.pet_index then
                                local pet =
                                    get_mob_by_index_safe(
                                        m.mob.pet_index)
                                if pet and pet.id then
                                    friendly[pet.id] = true
                                    owners[pet.id] = mid
                                end
                            end
                        end
                    else scan(m) end -- alliance nests one level
                end
            end
        end
        scan(party)
    end
    party_cache.members, party_cache.ids = members, ids
    party_cache.names, party_cache.friendly = names, friendly
    party_cache.pet_owner = owners
    return party_cache
end
party_cache.invalidate = function()
    party_cache.at = -10
end
local function job_code(v)
    if v == nil then return '' end
    if type(v) == 'number' then
        if v <= 0 then return '' end
        local j = res and res.jobs and res.jobs[v]
        return (j and (j.ens or j.en)) or ''
    end
    v = tostring(v):upper()
    if v == 'NONE' or v == 'NON' then return '' end
    return v
end
local function job_info_from(src)
    if type(src) ~= 'table' then return nil end
    local job = job_code(src.main_job_id or src.main_job or src.job)
    if job == '' then return nil end
    return {job = job,
        sub_job = job_code(src.sub_job_id or src.sub_job),
        job_level = tonumber(src.main_job_level or src.job_level
            or src.level) or 0,
        sub_job_level = tonumber(src.sub_job_level) or 0}
end
local function self_job_info()
    local ok, me = pcall(windower.ffxi.get_player)
    if not ok or not me then return nil end
    local info = job_info_from(me)
    if info then info.name = me.name end
    return info
end
local function job_label(info)
    if not info or not info.job or info.job == '' then return '' end
    local s = info.job .. ((info.job_level or 0) > 0
        and tostring(info.job_level) or '')
    if info.sub_job and info.sub_job ~= '' then
        s = s .. '/' .. info.sub_job ..
            ((info.sub_job_level or 0) > 0
                and tostring(info.sub_job_level) or '')
    end
    return s
end
-- Coach role gating: only call SILENCE?/STUN? when YOUR main/sub
-- can actually do it (party members may still cover it - the
-- post-fight count is party-wide). Approximate spell/JA access:
-- Silence/Addle casters vs stun spells/JAs/pet stuns. Unknown job
-- (packet not seen yet) allows the alert rather than hiding it.
local SILENCE_JOBS = {RDM=true, WHM=true, SCH=true, BLU=true}
local STUN_JOBS = {DRK=true, BLM=true, WAR=true, PLD=true,
    BLU=true, DNC=true, MNK=true, SMN=true, BST=true, PUP=true}
local TANK_JOBS = {PLD=true, RUN=true, NIN=true, WAR=true,
    MNK=true}
local function self_can(jobs)
    local info = self_job_info()
    if not info or not info.job or info.job == '' then
        return true -- unknown: do not hide the alert
    end
    return jobs[info.job] or jobs[info.sub_job] or false
end
-- Tanking = tank job, or hate has sat on you sustained (de facto
-- tank). Coach wording softens instead of "dump hate".
local function is_tanking(f, dur)
    local info = (f and f.self_job) or self_job_info()
    if info and TANK_JOBS[info.job] then return true end
    local on_me = (f and f.hate_on_me_secs) or 0
    if on_me >= 30 and dur and dur > 0
       and on_me >= dur * 0.4 then
        return true
    end
    return on_me >= 60
end

-- Prune cached party jobs to the CURRENT party/alliance. Entries
-- learned from people who have since left (previous party, other
-- content) must not leak into the next fight's jobs map. Called
-- at fight start; jobs learned DURING the fight are kept (the
-- 0x0DD/0x0DF handler adds them and capture_jobs picks them up).
-- If the party cannot be read at all, keep everything (unknown
-- is not the same as empty).
local function rebuild_party_jobs()
    local cache = party_cache.refresh(true)
    local ids, names = cache.ids, cache.names
    local seen = #cache.members
    local me = self_job_info()
    if me and me.name then names[me.name] = true seen = seen + 1 end
    if seen == 0 then return end
    for id, info in pairs(party_jobs) do
        if not ids[id] and not (info.name and names[info.name]) then
            party_jobs[id] = nil
        end
    end
    for name in pairs(party_jobs_by_name) do
        if not names[name] then party_jobs_by_name[name] = nil end
    end
end

-- Refresh jobs map (name -> info) + self_job on a fight/session
-- table, and stamp job fields onto its party buckets.
local function capture_jobs(store)
    if not store then return end
    store.jobs = store.jobs or {}
    local me = self_job_info()
    if me then
        store.self_job = me
        if me.name then store.jobs[me.name] = me end
    end
    for _, m in ipairs(party_cache.refresh().members) do
        if m.name then
            local info = job_info_from(m.raw)
                or job_info_from(m.mob)
                or (m.id and party_jobs[m.id])
                or party_jobs_by_name[m.name]
            if info then
                info = {job = info.job,
                    sub_job = info.sub_job,
                    job_level = info.job_level,
                    sub_job_level = info.sub_job_level,
                    name = m.name}
                store.jobs[m.name] = info
            end
        end
    end
    for id, info in pairs(party_jobs) do
        if info.name and not store.jobs[info.name] then
            store.jobs[info.name] = info
        end
    end
    if store.party then
        for id, e in pairs(store.party) do
            local info = (e.name and store.jobs[e.name])
                or party_jobs[id]
            if info then
                e.job, e.sub_job = info.job, info.sub_job
                e.job_level = info.job_level
                e.sub_job_level = info.sub_job_level
            end
        end
    end
end
-- Difficulty detection (verified signals, no guessing from mob
-- stats): the game states the battlefield difficulty on entry.
-- Chat: exact system line "Current difficulty level: Very
-- difficult." (sentence case; title-case variants on the WoE
-- HTBF entry line "Entering <star>A Stygian Pact: Very Easy.").
-- Packet 0x005C GP_SERV_COMMAND_PENDINGNUM is authoritative:
-- 8x int32 from offset 0x04; num[0]=2 standard HTBF entry with
-- difficulty int32 at 0x0C (1=VD 2=D 3=N 4=E 5=VE, 0=BCNM,
-- >5 unrelated e.g. Sortie 0xFF); num[0]=1 or 4 is the pre-entry
-- WoE form, held until the Entering line / fight start.
-- (Community addon SQLCommit/LootScope tracker.lua; SE known-
-- issues Nov 2013 confirms the party difficulty message.)
local DIFF_BY_PACKET = {[1]='VD', [2]='D', [3]='N', [4]='E',
    [5]='VE'}
local DIFF_BY_CHAT = {['Very difficult']='VD', ['Difficult']='D',
    ['Normal']='N', ['Easy']='E', ['Very easy']='VE',
    ['Very Difficult']='VD', ['Very Easy']='VE'}
local pending_woe_difficulty = nil -- {code=, at=} from 0x005C 1/4
local canon_difficulty, difficulty_label -- defined with diff tag below
local function apply_detected_difficulty(code, source)
    if not code then return end
    local changed = canon_difficulty(settings.difficulty) ~= code
    settings.difficulty = code
    if F and F.active then F.difficulty = code end
    pcall(function() settings:save() end)
    if changed then
        chat('difficulty detected: ' .. code .. ' - '
            .. (difficulty_label(code) or code)
            .. ' (' .. source .. '; //vana diff off to clear)')
    end
end
local function u32le(data, offset) -- offset is 0-based
    local a, b, c, d = data:byte(offset + 1, offset + 4)
    if not d then return nil end
    return a + b * 256 + c * 65536 + d * 16777216
end
local function handle_pending_num(data)
    if type(data) ~= 'string' or #data < 36 then return end
    local num0 = u32le(data, 0x04)
    local diff = u32le(data, 0x0C)
    if num0 == 1 or num0 == 4 then
        if DIFF_BY_PACKET[diff] then
            pending_woe_difficulty = {
                code = DIFF_BY_PACKET[diff], at = os.time()}
        end
        return
    end
    if num0 ~= 2 then return end
    if DIFF_BY_PACKET[diff] then
        pending_woe_difficulty = nil
        apply_detected_difficulty(DIFF_BY_PACKET[diff],
            'battlefield entry')
    end
    -- diff 0 = BCNM (no difficulty), >5 = unrelated: ignore both.
end

windower.register_event('incoming chunk', function(id, data)
    if id == 0x005C then
        handle_pending_num(data)
        return
    end
    if id == 0x076 then
        parse_party_buff_packet(data)
        return
    end
    if id ~= 0x0DD and id ~= 0x0DF then return end
    if not packets or not packets.parse then return end
    local ok, packet = pcall(packets.parse, 'incoming', data)
    if not ok or not packet then return end
    local mid = packet['ID']
    local info = job_info_from({
        main_job_id = packet['Main job'],
        main_job_level = packet['Main job level'],
        sub_job_id = packet['Sub job'],
        sub_job_level = packet['Sub job level']})
    if not info or (info.job_level or 0) <= 0 then return end
    info.name = packet['Name']
    if mid and mid > 0 then party_jobs[mid] = info end
    if info.name then party_jobs_by_name[info.name] = info end
    if F and F.active then capture_jobs(F) end
    if EP then capture_jobs(EP) end
end)

local function is_party_member(id)
    return party_cache.refresh().ids[id] == true
end

-- Trusts are NPCs (spawn_type 14, in_party) - never enemies.
-- Pets / charmed mobs fighting for you are not enemies either.
local function is_enemy(id)
    local mob = get_mob(id)
    if not mob or not mob.is_npc then return false end
    if mob.spawn_type == 14 or mob.in_party or mob.in_alliance then
        return false
    end
    if mob.charmed then return false end
    if is_party_member(id) then return false end
    local me = windower.ffxi.get_player()
    if me and me.pet_index and mob.index == me.pet_index then
        return false
    end
    return true
end

local function is_npc(id) return is_enemy(id) end

-- v1.3.5: only OUR fights. A mob counts as involved when it is
-- claimed by me/party/alliance, is my engaged (battle) target, is
-- already tracked in this fight, is looking at a friendly, or just
-- hit / was hit by me, party, trusts or pets. Someone else's mob
-- doing its thing nearby is ignored completely.
local function friendly_ids()
    return party_cache.refresh().friendly
end

local function is_friendly(id, ids)
    if not id then return false end
    if ids and ids[id] then return true end
    local mob = get_mob(id)
    if mob and (mob.in_party or mob.in_alliance) then return true end
    return false
end

-- Owner of a pet (wyvern/avatar/luopan) via party pet_index.
-- A skillchain a pet closes is recorded as closed by its
-- owner (separate from personal dealt since v1.12.8):
-- the breath packet often lands before the master's WS packet
-- carrying the same SC, and first-wins dedupe alone diverted
-- the chain to the wyvern (Rygor, Dec 26).
local function pet_owner(id)
    if not id then return nil end
    return party_cache.refresh().pet_owner[id]
end

local function engaged_target_id()
    local ok, bt = pcall(windower.ffxi.get_mob_by_target, 'bt')
    if ok and bt and bt.id and is_enemy(bt.id) then return bt.id end
    local me = windower.ffxi.get_player()
    if me and me.status == 1 then
        local ok2, t = pcall(windower.ffxi.get_mob_by_target, 't')
        if ok2 and t and t.id and is_enemy(t.id) then return t.id end
    end
    return nil
end

local function mob_involved(id, ids)
    if not id or not is_enemy(id) then return false end
    if F.active and F.mobs and F.mobs[id] then return true end
    local mob = get_mob(id)
    if mob and mob.claim_id and mob.claim_id ~= 0
       and ids and ids[mob.claim_id] then
        return true
    end
    if engaged_target_id() == id then return true end
    if mob and mob.target_index and mob.target_index > 0 then
        local holder = get_mob_by_index_safe(mob.target_index)
        if holder and is_friendly(holder.id, ids) then return true end
    end
    return false
end

-- Credit gate for every damage/parse/coach path. mob_involved is
-- the strong form (claimed by friendly / engaged / tracked /
-- targeting a friendly). Beyond that: a mob claimed by an outsider
-- is someone else's fight - never credit it, even if a party member
-- helps or its AoE splashes us. An unclaimed mob hitting a friendly
-- is aggro/an add (involved). An unclaimed mob a friendly hits
-- while NO fight is active is a pull (starts the fight); during an
-- active fight an untracked unclaimed mob is a separate fight and
-- must not merge into this one just because F.active is true.
local function credit_involved(enemy_id, ids, enemy_attacking)
    if not enemy_id or not is_enemy(enemy_id) then return false end
    if mob_involved(enemy_id, ids) then return true end
    local mob = get_mob(enemy_id)
    if mob and mob.claim_id and mob.claim_id ~= 0 then
        return false -- claimed by an outsider
    end
    if enemy_attacking then return true end
    return not F.active
end

-- v1.3 AoE visual tracker module (aoe.lua beside this file).
local aoe_mod = nil
do
    local ok, mod = pcall(dofile,
        (windower.addon_path or '') .. 'aoe.lua')
    if ok and type(mod) == 'table' then
        aoe_mod = mod
        aoe_mod.init({settings = settings, chat = chat,
                      is_enemy = is_enemy})
    end
end

-- v1.4 FFLogs-style party graph module (graph.lua beside this file).
local graph_mod = nil
do
    local ok, mod = pcall(dofile,
        (windower.addon_path or '') .. 'graph.lua')
    if ok and type(mod) == 'table' then graph_mod = mod end
end

-- v1.8 GitHub auto-update (updater.lua beside this file, shared with
-- melodiel/stats). Lua files only - config, keys, data and the upload
-- helper are never auto-updated. Stub keeps //vana update answering
-- if updater.lua is missing.
local updater_mod = select(2, pcall(dofile,
    (windower.addon_path or '') .. 'updater.lua'))
if type(updater_mod) ~= 'table' or not updater_mod.init then
    updater_mod = {
        init = function() end,
        command = function()
            chat('updater.lua is missing from addons/vanalogs/ - '
                .. 'reinstall it to enable updates.')
        end,
    }
end

local function clock()
    if not F.active then return 0 end
    return math.max(0, os.time() - F.start)
end

local function stamp()
    local s = clock()
    return string.format('%d:%02d', math.floor(s / 60), s % 60)
end

-- Batch-trim capped lists: table.remove(list, 1) on every
-- insert past the cap shifts the whole array each time.
local function trim_tail(list, cap)
    if type(list) ~= 'table' then return list end
    local n = #list
    if n > cap + 32 then
        local drop = n - cap
        for i = 1, cap do list[i] = list[i + drop] end
        for i = cap + 1, n do list[i] = nil end
    end
    return list
end
log_event = function(text)
    F.events[#F.events + 1] = stamp() .. ' ' .. text
    trim_tail(F.events, 300)
end

local function add_to(tbl, name, dmg)
    local e = tbl[name]
    if not e then e = {count = 0, total = 0, max = 0}; tbl[name] = e end
    e.count = e.count + 1
    e.total = e.total + (dmg or 0)
    if (dmg or 0) > e.max then e.max = dmg end
    return e
end

-- v1.4: per-friendly (you/party/trust/pet) damage buckets.
local function party_entry(id)
    local name = mob_name(id)
    local e = F.party[id]
    if not e then
        e = {name = name, dealt = 0, taken = 0, healed = 0,
             dealt_b = {}, taken_b = {}, healed_b = {},
             sc_damage = 0, sc_count = 0, dot_est = 0,
             active_secs = 0, active_b = {}, deaths = 0}
        F.party[id] = e
    end
    e.name = name
    -- v1.14.1: tag pets (luopan/avatar/jug/automaton/wyvern)
    -- via owner pet_index so the site never obscures them.
    -- Sticky: cache refresh may lag a resummon.
    if pet_owner(id) then e.pet = true end
    local info = (F.jobs and F.jobs[name]) or party_jobs[id]
    if info then
        e.job, e.sub_job = info.job, info.sub_job
        e.job_level, e.sub_job_level =
            info.job_level, info.sub_job_level
    end
    return e
end
-- v1.12.4 perf: per-second buckets bounded. A 2-hour EP session
-- kept 7200 sparse keys x3 metrics x party in memory, in every
-- 10s snapshot serialization, and in graph JSON building.
-- Seconds older than 10 minutes roll up into 5s buckets
-- (aligned key holds the 5s total, bucket._r = rollup horizon);
-- graph.lua spreads a rolled bucket evenly over its 5 seconds,
-- so graph/report/JSON totals are unchanged, resolution only
-- drops for the old tail. Active-second buckets roll the same
-- way (active_secs counter itself is exact and untouched).
party_cache.rollup = function(e, sec)
    -- v1.12.9 memory fix: 5s buckets after 10min still meant
    -- ~3,360 keys/metric/entry at 4h, duplicated in fight +
    -- EP party tables. Tiered now: 1s for 5min, 15s to 30min,
    -- 60s beyond (~640 keys/metric/entry max at 4h, and the
    -- count grows by 1/min after that, not 12/min).
    if sec <= 300 then return end
    if sec - (e._rolled_until or 0) < 30 then return end
    e._rolled_until = sec
    local h15 = math.floor((sec - 300) / 15) * 15
    local h60 = math.floor(math.max(0, sec - 1800) / 60) * 60
    for _, key in ipairs({'dealt_b', 'taken_b', 'healed_b'}) do
        local b = e[key]
        if b then
            local old = {}
            for k in pairs(b) do
                if type(k) == 'number' and k < h15
                   and not (k >= h60 and k % 15 == 0)
                   and not (k < h60 and k % 60 == 0) then
                    old[#old + 1] = k
                end
            end
            for _, k in ipairs(old) do
                local w = k < h60 and 60 or 15
                local a = math.floor(k / w) * w
                b[a] = (b[a] or 0) + b[k]
                b[k] = nil
            end
            b._r15, b._r60, b._r = h15, h60, nil
        end
    end
    e.active_b = {} -- v1.12.9: no longer populated
end
local function ep_party_entry(id)
    local e = EP.party[id]
    if not e then
        e = {name = mob_name(id), dealt = 0, taken = 0, healed = 0,
             dealt_b = {}, taken_b = {}, healed_b = {},
             sc_damage = 0, sc_count = 0, dot_est = 0,
             active_secs = 0, active_b = {}, deaths = 0}
        EP.party[id] = e
    end
    e.name = mob_name(id)
    if pet_owner(id) then e.pet = true end
    local info = (EP.jobs and EP.jobs[e.name]) or party_jobs[id]
    if info then
        e.job, e.sub_job = info.job, info.sub_job
        e.job_level, e.sub_job_level =
            info.job_level, info.sub_job_level
    end
    return e
end
local function ep_party_add(id, metric, amt)
    local e = ep_party_entry(id)
    local sec = math.max(0, os.time() - EP.start)
    party_cache.rollup(e, sec)
    e[metric] = e[metric] + amt
    local b = e[metric .. '_b']
    b[sec] = (b[sec] or 0) + amt
    if metric ~= 'taken' and e._last_active ~= sec then
        e._last_active = sec
        e.active_secs = e.active_secs + 1
    end
    if metric == 'dealt' and EP._last_dealt_sec ~= sec then
        local gap = EP._last_dealt_sec
            and (sec - EP._last_dealt_sec - 1) or sec
        if gap > (EP.longest_gap or 0) then
            EP.longest_gap = gap
        end
        EP._last_dealt_sec = sec
        EP.active_secs = (EP.active_secs or 0) + 1
    end
end
local function party_add(id, metric, amt)
    if not id or not amt or amt <= 0 then return end
    if EP then ep_party_add(id, metric, amt) end
    if not F.active then return end
    local e = party_entry(id)
    local sec = math.max(0, os.time() - F.start)
    party_cache.rollup(e, sec)
    e[metric] = e[metric] + amt
    local b = e[metric .. '_b']
    b[sec] = (b[sec] or 0) + amt
    if metric ~= 'taken' and e._last_active ~= sec then
        e._last_active = sec
        e.active_secs = e.active_secs + 1
    end
end

-- v1.12.9: one place that caps/prunes every long-session
-- structure. Called before snapshots and on any handler
-- error; aggressive=true also drops dedupe rings/caches.
_addon._trim_memory = function(aggressive)
    local now = os.time()
    trim_tail(F.events, 300)
    trim_tail(F.graph_events, 300)
    trim_tail(F.boss_hp, 1000)
    trim_tail(F.ws, 500)
    trim_tail(F.ws_all, 1000)
    trim_tail(F.deaths, 100)
    trim_tail(F.phases, 100)
    local fsec = math.max(0, now - (F.start or now))
    for _, e in pairs(F.party or {}) do
        if type(e) == 'table' then
            e._rolled_until = 0
            party_cache.rollup(e, fsec)
        end
    end
    for id, at in pairs(F.mobs or {}) do
        if id ~= F.target_id
           and (type(at) ~= 'number' or now - at > 180) then
            F.mobs[id] = nil
        end
    end
    for id, o in pairs(F.hate_obs or {}) do
        local seen = math.max(o.victim_at or 0,
            o.attacker_at or 0)
        if id ~= F.target_id and now - seen > 180 then
            F.hate_obs[id] = nil
        end
    end
    if EP then
        trim_tail(EP.graph_events, 300)
        trim_tail(EP.ws, 500)
        trim_tail(EP.ws_all, 1000)
        trim_tail(EP.deaths, 100)
        local esec = math.max(0, now - EP.start)
        for _, e in pairs(EP.party or {}) do
            if type(e) == 'table' then
                e._rolled_until = 0
                party_cache.rollup(e, esec)
            end
        end
    end
    if aggressive then
        party_cache.rec = {fight = nil, sig = nil, recs = nil}
        if collectgarbage then
            pcall(collectgarbage, 'step', 200)
        end
    end
end
party_cache.guard_error = function(err)
    pcall(_addon._trim_memory, true)
    local now = os.time()
    if now - (party_cache._guard_chat or 0) >= 60 then
        party_cache._guard_chat = now
        chat('trimmed session data after an error (' ..
            tostring(err):sub(1, 60) ..
            '). If this repeats, //lua reload vanalogs.')
    end
end


-- v1.14 DoT estimation. The game sends no tick packets, so
-- ticks are estimated from documented potency and labelled
-- est. everywhere. Helix: tick = initial hit (cap 9999),
-- every 10s, duration capped at 180s (90s base at 99 +
-- Dark Arts/Ebullience headroom; resist unknown). Others
-- tick every 3s at conservative flat values: elemental
-- debuffs 5 (150+ INT tier), Dia 1/2/3, Bio 3/8/9 (dark
-- skill caps), Poison 25 / Poison II 50 (below the
-- 500-skill documented 55/82; caster skill unknown).
-- Durations are base spell durations; gear/merits/Saboteur
-- extension is not modelled. Segments close on overwrite,
-- fight end (graph export), or duration cap.
party_cache.dot_spells = {
    ['Dia'] = {slot='diabio', tick=1, dur=60, prio=1},
    ['Bio'] = {slot='diabio', tick=3, dur=60, prio=2},
    ['Dia II'] = {slot='diabio', tick=2, dur=120, prio=3},
    ['Bio II'] = {slot='diabio', tick=8, dur=120, prio=4},
    ['Dia III'] = {slot='diabio', tick=3, dur=150, prio=5},
    ['Bio III'] = {slot='diabio', tick=9, dur=150, prio=6},
    ['Poison'] = {slot='poison', tick=25, dur=90, prio=1},
    ['Poison II'] = {slot='poison', tick=50, dur=90, prio=2},
    ['Burn'] = {slot='elem_Burn', tick=5, dur=90, neg='Frost'},
    ['Frost'] = {slot='elem_Frost', tick=5, dur=90, neg='Choke'},
    ['Choke'] = {slot='elem_Choke', tick=5, dur=90, neg='Rasp'},
    ['Rasp'] = {slot='elem_Rasp', tick=5, dur=90, neg='Shock'},
    ['Shock'] = {slot='elem_Shock', tick=5, dur=90, neg='Drown'},
    ['Drown'] = {slot='elem_Drown', tick=5, dur=90, neg='Burn'},
}
party_cache.note_dot = function(actor_id, target_id, name, dmg)
    if not F.active or not name then return end
    local spec, tick, interval, prio
    local lower = name:lower()
    if lower:find('helix') then
        if not dmg or dmg <= 0 then return end
        local tier = lower:find('helix ii') and 2 or 1
        spec = {slot='helix', dur=180}
        tick = math.min(dmg, 9999)
        interval, prio = 10, tier
    else
        spec = party_cache.dot_spells[name]
        if not spec then return end
        tick, interval, prio = spec.tick, 3, spec.prio or 1
    end
    F.dot_segs = F.dot_segs or {}
    F.dot_active = F.dot_active or {}
    local by_target = F.dot_active[target_id]
    if not by_target then
        by_target = {}
        F.dot_active[target_id] = by_target
    end
    local now = math.max(0, os.time() - F.start)
    local cur = by_target[spec.slot]
    if cur and (cur.prio or 1) > prio then return end
    if cur then cur.end_at = now end
    if spec.neg then
        local neg = by_target['elem_' .. spec.neg]
        if neg then
            neg.end_at = now
            by_target['elem_' .. spec.neg] = nil
        end
    end
    local seg = {who = mob_name(actor_id), spell = name,
        tick = tick, interval = interval, prio = prio,
        start_at = now, dur = spec.dur}
    F.dot_segs[#F.dot_segs + 1] = seg
    by_target[spec.slot] = seg
    party_entry(actor_id) -- ensure caster row exists
end

-- v1.10 Parse stats: per-player offensive/defensive breakdown.
-- Message/reaction/add-effect classification tables adapted from
-- Parse v1.64 by Flippant (F.R), BSD 3-Clause (Copyright
-- 2013-2016, F.R): redistribution with attribution, no
-- endorsement implied. Aggregates only, keyed by player id
-- (Parse truncated names to 10 chars and used a pseudo-player
-- for skillchains; Coach keeps full names and records SC
-- closed per player, separate from personal dealt since
-- v1.12.8). Toggle: //vana feature parse on|off.
local is_skillchain_msg -- forward (defined with action handler)
local PARSE_MSG = {
    melee_hit = {[1]=true}, melee_crit = {[67]=true},
    melee_miss = {[15]=true, [63]=true},
    ranged_hit = {[352]=true, [576]=true, [577]=true},
    ranged_crit = {[353]=true}, ranged_miss = {[354]=true},
    ws_hit = {[185]=true, [197]=true, [187]=true},
    ja_hit = {[110]=true, [317]=true, [522]=true, [802]=true,
              [157]=true, [77]=true},
    ja_miss = {[158]=true, [324]=true, [658]=true},
    spell = {[2]=true, [227]=true},
    mb = {[252]=true, [265]=true, [274]=true, [379]=true,
          [747]=true, [748]=true},
    enf_land = {[82]=true, [236]=true, [754]=true, [755]=true},
    enf_resist = {[85]=true, [284]=true, [653]=true, [654]=true,
                  [655]=true, [656]=true},
    add_effect = {[161]=true, [163]=true, [229]=true},
    evade = {[15]=true, [282]=true},
    intimidate = {[106]=true}, absorb = {[373]=true},
    retaliation = {[535]=true, [536]=true},
}
-- v1.10.5: damaging job abilities (Jump/High Jump/Spirit Jump/
-- Soul Jump, Weapon/Shield Bash, Quick Draw, Chi Blast, ...)
-- arrive as category 3, same as weapon skills, but act.param
-- is a JOB ABILITY id. Looking it up in weapon_skills /
-- monster_abilities first misnames them by ID collision:
-- Jump 66 = Gale Axe, High Jump 67 = Avalanche Axe,
-- Spirit Jump 260 = Lamb Chop, Soul Jump 293 = Whistle Call
-- (Darksyn AATT logs, Dec 25 2026). The action message is the
-- tell: ${ability} messages vs ${weapon_skill} messages
-- (185/187/188/197...). JA_MSG = ability messages that can
-- ride a category 3 (or 7 readying) packet.
local JA_MSG = {}
for _, m in ipairs({
    77, 100, 102, 108, 110, 115, 116, 117, 118, 119, 120, 121,
    122, 123, 125, 126, 127, 129, 131, 133, 134, 136, 137, 138,
    139, 140, 141, 143, 144, 146, 148, 150, 153, 156, 157, 158,
    306, 317, 318, 319, 320, 321, 322, 323, 324, 326, 364, 414,
    417, 420, 421, 422, 424, 425, 426, 427, 435, 437, 439, 441,
    451, 452, 453, 519, 520, 521, 522, 526, 527, 528, 529, 532,
    560, 585, 591, 593, 594, 595, 596, 597, 598, 599, 602, 608,
    644, 645, 646, 657, 658, 663, 664, 667, 668, 670, 671, 672,
    674, 730, 734, 736, 737, 738, 743, 746, 798, 799, 802, 803,
    804,
}) do JA_MSG[m] = true end
-- True when a category 3/7 packet is a job ability, not a WS.
local function packet_is_ja(act)
    if act.category ~= 3 and act.category ~= 7 then return false end
    for _, t in ipairs(act.targets or {}) do
        for _, a in ipairs(t.actions or {}) do
            if JA_MSG[a.message] then return true end
        end
    end
    return false
end
local function new_parse()
    local function swing() return {hit=0, miss=0, crit=0,
        damage=0, crit_damage=0, max=0} end
    local function abil() return {tally=0, damage=0, miss=0,
        max=0, abilities={}} end
    local function multi() return {rounds=0, swings=0,
        counts={}} end
    return {
        melee = swing(), melee_main = swing(),
        melee_off = swing(), ranged = swing(),
        multi_main = multi(), multi_off = multi(),
        ws = abil(), ja = abil(), spell = abil(), mb = abil(),
        enfeeble = {land=0, resist=0, abilities={}},
        add_effect = {tally=0, damage=0, max=0},
        spike = {tally=0, damage=0, max=0},
        skillchain = {tally=0, damage=0, max=0},
        defense = {incoming=0, hit=0, evade=0, block=0,
            parry=0, intimidate=0, absorb=0, damage=0,
            retaliation=0, retaliation_damage=0,
            retaliation_denom=0},
    }
end
-- Entries to update: fight party + EP party (both when EP runs
-- inside a fight chain). Creates entries even for miss-only or
-- defense-only players (party_add returns early on amt<=0).
local function parse_entries(id)
    if not feature_on('parse') or not id then return nil end
    local out = {}
    if F.active then
        local e = party_entry(id)
        e.parse = e.parse or new_parse()
        out[#out + 1] = e.parse
    end
    if EP then
        local e = ep_party_entry(id)
        e.parse = e.parse or new_parse()
        out[#out + 1] = e.parse
    end
    if #out == 0 then return nil end
    return out
end
local function parse_ability(bucket, name, dmg, miss)
    bucket.tally = bucket.tally + 1
    if miss then bucket.miss = bucket.miss + 1
    else
        bucket.damage = bucket.damage + dmg
        if dmg > bucket.max then bucket.max = dmg end
    end
    local a = bucket.abilities[name]
    if not a then
        a = {tally=0, damage=0, miss=0, max=0}
        bucket.abilities[name] = a
    end
    a.tally = a.tally + 1
    if miss then a.miss = a.miss + 1
    else
        a.damage = a.damage + dmg
        if dmg > a.max then a.max = dmg end
    end
end
-- Buff-up check for the Retaliation denominator (incoming while
-- buff up). Self from get_player().buffs; non-self from the 0x076
-- cache (live at packet time, not just at the 1s sample).
local function buff_up(id, name)
    local me = windower.ffxi.get_player()
    if me and id == me.id and me.buffs then
        for _, bid in pairs(me.buffs) do
            if buff_name(bid) == name then return true end
        end
        return false
    end
    local entry = party_buff_cache[id]
    if entry then
        for _, bid in ipairs(entry.buffs) do
            if buff_name(bid) == name then return true end
        end
        return false
    end
    local set = current_buffs[id] or current_buffs[mob_name(id)]
    return set and set[name] and true or false
end
-- One action packet target group: multi-attack rounds per hand
-- (animation 0=main, 1=off). Caveats inherited from Parse:
-- blinked/parried strikes and kicks are not counted, and a
-- killing blow truncates the round.
local function parse_multi(actor_id, actions)
    local entries = parse_entries(actor_id)
    if not entries then return end
    local main, off = 0, 0
    for _, a in ipairs(actions or {}) do
        if PARSE_MSG.melee_hit[a.message]
           or PARSE_MSG.melee_crit[a.message]
           or PARSE_MSG.melee_miss[a.message] then
            if a.animation == 1 then off = off + 1
            else main = main + 1 end
        end
    end
    for _, pr in ipairs(entries) do
        local function note(m, n)
            if n <= 0 then return end
            m.rounds = m.rounds + 1
            m.swings = m.swings + n
            local k = tostring(math.min(n, 8))
            m.counts[k] = (m.counts[k] or 0) + 1
        end
        note(pr.multi_main, main)
        note(pr.multi_off, off)
    end
end
-- Classify one action (actor friendly -> enemy, or enemy ->
-- friendly for defense/spike). name = resolved action name.
-- credit = {involved, sc_dup, sc_credit_id, add_dup,
-- add_credit_id, spike_dup, spike_credit_id} from the handler's
-- involvement/dedupe/pet-owner pass. No involvement, no Parse row
-- (bystanders and other people's mobs create nothing).
local function parse_action(act, t, a, name, actor_friendly,
                            actor_npc, ids, credit)
    if not feature_on('parse') then return end
    credit = credit or {}
    if not credit.involved then return end
    local sc_dup, sc_credit_id = credit.sc_dup, credit.sc_credit_id
    local dmg = a.param or 0
    local msg = a.message
    if actor_friendly and is_enemy(t.id) then
        local entries = parse_entries(act.actor_id)
        if not entries then return end
        for _, pr in ipairs(entries) do
            if act.category == 1 then
                local hand = a.animation == 1
                    and pr.melee_off or pr.melee_main
                for _, sw in ipairs({pr.melee, hand}) do
                    if PARSE_MSG.melee_crit[msg] then
                        sw.crit = sw.crit + 1
                        sw.hit = sw.hit + 1
                        sw.damage = sw.damage + dmg
                        sw.crit_damage = sw.crit_damage + dmg
                        if dmg > sw.max then sw.max = dmg end
                    elseif PARSE_MSG.melee_hit[msg] then
                        sw.hit = sw.hit + 1
                        sw.damage = sw.damage + dmg
                        if dmg > sw.max then sw.max = dmg end
                    elseif PARSE_MSG.melee_miss[msg] then
                        sw.miss = sw.miss + 1
                    end
                end
            elseif act.category == 2 then
                local sw = pr.ranged
                if PARSE_MSG.ranged_crit[msg] then
                    sw.crit = sw.crit + 1; sw.hit = sw.hit + 1
                    sw.damage = sw.damage + dmg
                    sw.crit_damage = sw.crit_damage + dmg
                    if dmg > sw.max then sw.max = dmg end
                elseif PARSE_MSG.ranged_hit[msg] then
                    sw.hit = sw.hit + 1
                    sw.damage = sw.damage + dmg
                    if dmg > sw.max then sw.max = dmg end
                elseif PARSE_MSG.ranged_miss[msg] then
                    sw.miss = sw.miss + 1
                end
            elseif act.category == 3 then
                -- Damaging JAs share category 3 (v1.10.5):
                -- ability messages tally as JA, not WS.
                if PARSE_MSG.ja_hit[msg] then
                    parse_ability(pr.ja, name, dmg, false)
                elseif PARSE_MSG.ja_miss[msg] then
                    parse_ability(pr.ja, name, 0, true)
                elseif PARSE_MSG.ws_hit[msg] then
                    parse_ability(pr.ws, name, dmg, false)
                elseif WS_MISS[msg] then
                    parse_ability(pr.ws, name, 0, true)
                end
            elseif act.category == 6 or act.category == 14
                   or act.category == 15 then
                if PARSE_MSG.ja_hit[msg] then
                    parse_ability(pr.ja, name, dmg, false)
                elseif PARSE_MSG.ja_miss[msg] then
                    parse_ability(pr.ja, name, 0, true)
                end
            elseif act.category == 4 then
                if PARSE_MSG.mb[msg] then
                    parse_ability(pr.mb, name, dmg, false)
                elseif PARSE_MSG.spell[msg] then
                    parse_ability(pr.spell, name, dmg, false)
                elseif PARSE_MSG.enf_land[msg]
                       or PARSE_MSG.enf_resist[msg] then
                    local land = PARSE_MSG.enf_land[msg]
                    if land then pr.enfeeble.land =
                        pr.enfeeble.land + 1
                    else pr.enfeeble.resist =
                        pr.enfeeble.resist + 1 end
                    local e = pr.enfeeble.abilities[name]
                    if not e then
                        e = {land=0, resist=0}
                        pr.enfeeble.abilities[name] = e
                    end
                    if land then e.land = e.land + 1
                    else e.resist = e.resist + 1 end
                end
            end
            if a.has_add_effect
               and (a.add_effect_param or 0) > 0 then
                if is_skillchain_msg(a.add_effect_message)
                   and not sc_dup then
                    -- pet-closed chain: owner's Parse row
                    if not sc_credit_id
                       or sc_credit_id == act.actor_id then
                        pr.skillchain.tally =
                            pr.skillchain.tally + 1
                        pr.skillchain.damage =
                            pr.skillchain.damage
                            + a.add_effect_param
                        if a.add_effect_param
                           > pr.skillchain.max then
                            pr.skillchain.max =
                                a.add_effect_param
                        end
                    end
                elseif PARSE_MSG.add_effect[
                        a.add_effect_message]
                       and not credit.add_dup
                       and (not credit.add_credit_id
                            or credit.add_credit_id
                               == act.actor_id) then
                    pr.add_effect.tally =
                        pr.add_effect.tally + 1
                    pr.add_effect.damage =
                        pr.add_effect.damage + a.add_effect_param
                    if a.add_effect_param > pr.add_effect.max then
                        pr.add_effect.max = a.add_effect_param
                    end
                end
            end
        end
        if a.has_add_effect and not sc_dup
           and is_skillchain_msg(a.add_effect_message)
           and (a.add_effect_param or 0) > 0
           and sc_credit_id and sc_credit_id ~= act.actor_id then
            local centries = parse_entries(sc_credit_id)
            if centries then
                for _, pr in ipairs(centries) do
                    pr.skillchain.tally = pr.skillchain.tally + 1
                    pr.skillchain.damage = pr.skillchain.damage
                        + a.add_effect_param
                    if a.add_effect_param > pr.skillchain.max then
                        pr.skillchain.max = a.add_effect_param
                    end
                end
            end
        end
        if a.has_add_effect and not credit.add_dup
           and PARSE_MSG.add_effect[a.add_effect_message]
           and (a.add_effect_param or 0) > 0
           and credit.add_credit_id
           and credit.add_credit_id ~= act.actor_id then
            local centries = parse_entries(credit.add_credit_id)
            if centries then
                for _, pr in ipairs(centries) do
                    pr.add_effect.tally = pr.add_effect.tally + 1
                    pr.add_effect.damage = pr.add_effect.damage
                        + a.add_effect_param
                    if a.add_effect_param > pr.add_effect.max then
                        pr.add_effect.max = a.add_effect_param
                    end
                end
            end
        end
    elseif actor_npc and is_friendly(t.id, ids) then
        local entries = parse_entries(t.id)
        if not entries then return end
        for _, pr in ipairs(entries) do
            if act.category == 1 then
                local d = pr.defense
                d.incoming = d.incoming + 1
                if PARSE_MSG.evade[msg] then
                    d.evade = d.evade + 1
                elseif PARSE_MSG.intimidate[msg] then
                    d.intimidate = d.intimidate + 1
                elseif a.reaction == 11 then
                    d.parry = d.parry + 1
                elseif a.reaction == 12 then
                    d.block = d.block + 1
                    d.hit = d.hit + 1
                    d.damage = d.damage + dmg
                else
                    d.hit = d.hit + 1
                    d.damage = d.damage + dmg
                end
                if PARSE_MSG.absorb[msg] then
                    d.absorb = d.absorb + 1
                end
                if buff_up(t.id, 'Retaliation') then
                    d.retaliation_denom =
                        d.retaliation_denom + 1
                end
            end
            if a.has_spike_effect and not credit.spike_dup
               and (a.spike_effect_param or 0) > 0 then
                if not credit.spike_credit_id
                   or credit.spike_credit_id == t.id then
                    pr.spike.tally = pr.spike.tally + 1
                    pr.spike.damage = pr.spike.damage
                        + a.spike_effect_param
                    if a.spike_effect_param > pr.spike.max then
                        pr.spike.max = a.spike_effect_param
                    end
                end
                if PARSE_MSG.retaliation[
                        a.spike_effect_message] then
                    pr.defense.retaliation =
                        pr.defense.retaliation + 1
                    pr.defense.retaliation_damage =
                        pr.defense.retaliation_damage
                        + a.spike_effect_param
                end
            end
        end
        -- Pet spike/counter damage credits the owner (like SC);
        -- the defense/retaliation tally stays on the pet.
        if a.has_spike_effect and not credit.spike_dup
           and (a.spike_effect_param or 0) > 0
           and credit.spike_credit_id
           and credit.spike_credit_id ~= t.id then
            local centries = parse_entries(credit.spike_credit_id)
            if centries then
                for _, pr in ipairs(centries) do
                    pr.spike.tally = pr.spike.tally + 1
                    pr.spike.damage = pr.spike.damage
                        + a.spike_effect_param
                    if a.spike_effect_param > pr.spike.max then
                        pr.spike.max = a.spike_effect_param
                    end
                end
            end
        end
    end
end

-- v1.8.2 EP kill detection: HP 0 / entity death is primary.
-- The death action-message alone missed kills: by the time it
-- lands the mob entity can already be gone, so is_enemy() failed
-- and the kill never counted. Track every enemy the party is
-- fighting, poll its hpp/status, count hpp==0 or status 2/3
-- (dead / engaged-dead) once, and let the death message act as
-- a deduped fallback for mobs that despawn between polls.
local ep_last_poll = 0
local function ep_count_kill(id, name, cause)
    if not EP or not id then return false end
    local now = os.time()
    if EP.recent_kills[id] and now - EP.recent_kills[id] < 15 then
        EP.tracked[id] = nil
        return false -- HP poll and death message both saw it
    end
    EP.recent_kills[id] = now
    local tracked = EP.tracked[id]
    EP.tracked[id] = nil
    name = name or (tracked and tracked.name) or mob_name(id)
    EP.kills = EP.kills + 1
    EP.kill_names[name] = (EP.kill_names[name] or 0) + 1
    if #EP.graph_events < 300 then
        EP.graph_events[#EP.graph_events + 1] = {
            at = math.max(0, now - EP.start), kind = 'kill',
            who = name, detail = cause or 'HP 0', amt = 0}
    end
    return true
end
local function ep_track(id)
    if not EP or not id or not is_enemy(id) then return end
    local mob = get_mob(id)
    if not mob then return end
    if mob.hpp == 0 or mob.status == 2 or mob.status == 3 then
        ep_count_kill(id, mob.name, 'HP 0')
        return
    end
    local e = EP.tracked[id]
    if not e then e = {}; EP.tracked[id] = e end
    e.name = mob.name or e.name
    e.hpp = mob.hpp
    e.last_seen = os.time()
    e.last_damage = os.time()
end
local function ep_poll(force)
    if not EP then return end
    local nowc = os.clock()
    if not force and nowc - ep_last_poll < 0.25 then return end
    ep_last_poll = nowc
    local now = os.time()
    for id, e in pairs(EP.tracked) do
        local mob = get_mob(id)
        if mob and (mob.hpp == 0 or mob.status == 2
                    or mob.status == 3) then
            ep_count_kill(id, mob.name or e.name, 'HP 0')
        elseif mob then
            e.name = mob.name or e.name
            e.hpp = mob.hpp
            e.last_seen = now
            if now - (e.last_damage or now) > 180 then
                EP.tracked[id] = nil -- stale, fight moved on
            end
        elseif now - (e.last_seen or now) > 10 then
            EP.tracked[id] = nil -- despawned unseen; death msg
                                 -- fallback had its chance
        end
    end
    for id, at in pairs(EP.recent_kills) do
        if now - at > 60 then EP.recent_kills[id] = nil end
    end
end

local function graph_event(kind, who, detail, amt, tp)
    if kind == 'mechanic' and not feature_on('mechanics') then
        return
    end
    if not F.active then return end
    -- v1.13.8: condense AoE enemy moves - one action packet
    -- hits every friendly, logging the same mechanic per hit
    -- (Havoc Spiral x6). Merge into the previous event when
    -- same who+move within 2s: amount summed, hits counted,
    -- "casts X on Y" target dropped once merged.
    if kind == 'mechanic' then
        local last = F.graph_events[#F.graph_events]
        local base = (detail or ''):gsub(' on .+$', '')
        if last and last.kind == 'mechanic'
           and last.who == (who or '')
           and (last.detail or ''):gsub(' on .+$', '') == base
           and math.abs(os.time() - F.start - last.at) <= 2 then
            last.amt = (last.amt or 0) + (amt or 0)
            last.hits = (last.hits or 1) + 1
            last.detail = base
            return last
        end
    end
    local ev = {
        at = math.max(0, os.time() - F.start), kind = kind,
        who = who or '', detail = detail or '', amt = amt or 0,
        tp = tp or 0}
    F.graph_events[#F.graph_events + 1] = ev
    trim_tail(F.graph_events, 300)
    return ev
end


-- v1.12.8 skillchain separation: SC damage is NOT personal
-- dealt/DPS (other parsers either fold it into the closer or
-- show a pseudo-player; Coach does the latter). note_sc only
-- records who closed it (per-player sc_damage/sc_count, the
-- "SC closed" column) plus whole-party totals for the
-- Skillchain row / report / JSON. Fight + EP session.
local function note_sc(id, amt, detail)
    if F.active then
        local e = party_entry(id)
        e.sc_damage = (e.sc_damage or 0) + amt
        e.sc_count = (e.sc_count or 0) + 1
        F.sc_party_damage = (F.sc_party_damage or 0) + amt
        F.sc_party_count = (F.sc_party_count or 0) + 1
    end
    if EP then
        local e = ep_party_entry(id)
        e.sc_damage = (e.sc_damage or 0) + amt
        e.sc_count = (e.sc_count or 0) + 1
        EP.sc_party_damage = (EP.sc_party_damage or 0) + amt
        EP.sc_party_count = (EP.sc_party_count or 0) + 1
        EP.graph_events[#EP.graph_events + 1] = {
            at = math.max(0, os.time() - EP.start),
            kind = 'skillchain', who = mob_name(id),
            detail = detail or '', amt = amt}
        trim_tail(EP.graph_events, 300)
    end
    graph_event('skillchain', mob_name(id), detail or '', amt)
end

-- v1.9 mechanic timeline: enemy ready/cast/use, self-buffs,
-- debuffs landing, hate flips - one kind the site can filter.
local function mechanic_event(who, detail, amt)
    graph_event('mechanic', who, detail, amt or 0)
end
-- v1.9 boss HP% timeline: sample current target HP% on change
-- (or every 5s), so the chart can overlay HP% on DPS.
local function boss_hp_note(id)
    if not feature_on('bosshp') or not F.active then return end
    id = id or F.target_id
    -- v1.13.9: boss HP follows the fight's titled target only.
    -- Sampling whatever mob was last touched let adds/pets
    -- (Malicious Spire, Ark Angel's Tiger) overwrite boss_name
    -- and pollute the HP timeline.
    if F.target_id and id ~= F.target_id then return end
    local mob = id and get_mob(id)
    if not mob or mob.hpp == nil then return end
    local at = math.max(0, os.time() - F.start)
    if mob.name and mob.name ~= F.boss_name then
        F.boss_name = mob.name
        F.last_boss_hpp = nil
    end
    if mob.hpp ~= F.last_boss_hpp or at - F.last_boss_at >= 5 then
        F.boss_hp[#F.boss_hp + 1] = {at = at, hpp = mob.hpp,
            name = mob.name or F.target_name or ''}
        trim_tail(F.boss_hp, 1000)
        F.last_boss_at, F.last_boss_hpp = at, mob.hpp
    end
end
-- v1.9 death recap: ring of recent damage/heals per friendly,
-- snapshotted into the death record (last 15s, max 12 lines).
local function recap_note(id, kind, detail, amt)
    if not feature_on('deathrecap') or not id then return end
    local at = F.active and math.max(0, os.time() - F.start)
        or (EP and math.max(0, os.time() - EP.start) or 0)
    local function push(store)
        store[id] = store[id] or {}
        local list = store[id]
        list[#list + 1] = {at = at, kind = kind,
            detail = detail or '', amt = amt or 0}
        trim_tail(list, 30)
    end
    if F.active then push(F.recent) end
    if EP then push(EP.recent) end
end
local function death_recap(id, store, now_at)
    if not feature_on('deathrecap') then return nil end
    local list = store and store[id]
    if not list or #list == 0 then return nil end
    local out = {}
    for _, e in ipairs(list) do
        if now_at - e.at <= 15 then
            out[#out + 1] = string.format('%d:%02d %s %s%s',
                math.floor(e.at / 60), e.at % 60, e.kind,
                e.detail,
                e.amt and e.amt > 0 and (' ' .. e.amt) or '')
        end
    end
    while #out > 12 do table.remove(out, 1) end
    if #out == 0 then return nil end
    return out
end
-- v1.9 WS efficiency summary (your WS only; TP is only
-- observable for yourself). v1.12.8: total/avg/dmg-per-TP
-- are personal WS damage only; the sc field stays on each
-- WS row for reference but never inflates efficiency.
local function ws_efficiency(f)
    local n = #(f.ws or {})
    if n == 0 then return nil end
    local total, hits, held, intervals, int_n = 0, 0, 0, 0, 0
    for _, w in ipairs(f.ws) do
        total = total + (w.dmg or 0)
        if not w.miss then hits = hits + 1 end
        if (w.tp or 0) >= 2000 then held = held + 1 end
        if w.interval then
            intervals = intervals + w.interval; int_n = int_n + 1
        end
    end
    return {count = n, hits = hits, misses = f.ws_miss or 0,
        total = total, avg_dmg = total / n,
        avg_tp = (f.ws_tp_sum or 0) / n,
        dmg_per_1000tp = (f.ws_tp_sum or 0) > 0
            and total / ((f.ws_tp_sum) / 1000) or 0,
        held_2000 = held,
        avg_interval = int_n > 0 and intervals / int_n or 0}
end

-- v1.6 categories + auto-upload filter. Auto-upload only important
-- named bosses / arena content; EP/trash chains stay local unless
-- //vana upload forces them. Manual //vana category <name> tags
-- (and auto-uploads) until //vana category auto.
local CATEGORIES = {'Ambuscade','Dynamis Divergence','Geas Fete',
    'High Tier BF','Limbus','Master Trials','Odyssey','Omen',
    'Sortie','Exemplar','Other'}
local CAT_ALIAS = {sortie='Sortie', dynamis='Dynamis Divergence',
    dyna='Dynamis Divergence', divergence='Dynamis Divergence',
    omen='Omen', geas='Geas Fete', geasfete='Geas Fete',
    escha='Geas Fete', aeonic='Geas Fete', limbus='Limbus',
    odyssey='Odyssey', htmb='High Tier BF', hightier='High Tier BF',
    hightierbf='High Tier BF', ambuscade='Ambuscade',
    ambu='Ambuscade', master='Master Trials',
    mastertrials='Master Trials', mt='Master Trials',
    other='Other', ep='Exemplar', exemplar='Exemplar',
    trash='Other', domain='Other'}
local function canon_category(name)
    if not name then return nil end
    local k = tostring(name):lower():gsub('[^%a]+','')
    for alias, cat in pairs(CAT_ALIAS) do
        if k == alias:gsub('[^%a]+','') then return cat end
    end
    for _, cat in ipairs(CATEGORIES) do
        if k == cat:lower():gsub('[^%a]+','') then return cat end
    end
    return nil
end
-- v1.10.6/7 HTMB + Ambuscade difficulty: sticky manual tag
-- (//vana diff d; retags current/last fight for re-upload),
-- auto-detected on entry from the exact system chat line /
-- 0x005C packet when the game states it (see detection block
-- above). Manual tag remains the override; an untagged HTMB/
-- Ambuscade fight prompts once at start as fallback. Panel +
-- report show it, //vana diff off clears. Only exported on
-- High Tier BF / Ambuscade fights.
local DIFF_LABEL = {VE='Very Easy', E='Easy', N='Normal',
    D='Difficult', VD='Very Difficult'}
local DIFF_ALIAS = {ve='VE', veryeasy='VE', e='E', easy='E',
    n='N', normal='N', d='D', difficult='D', hard='D',
    vd='VD', verydifficult='VD'}
canon_difficulty = function(name)
    if not name then return nil end
    local k = tostring(name):lower():gsub('[^%a]+','')
    return DIFF_ALIAS[k]
end
difficulty_label = function(code)
    return code and DIFF_LABEL[code] or nil
end
-- Stamp f from the sticky tag (current fight at start, or a
-- retag). Returns the code stamped, or nil.
local function stamp_difficulty(f)
    if not f then return nil end
    local code = canon_difficulty(settings.difficulty)
    f.difficulty = code
    return code
end
-- Named bosses by category (lowercase). Several bosses appear in
-- more than one content type (Ark Angels: HTMB + Escha Geas Fete +
-- Crystal Paradise Master Trial; Arch-Ultima/Omega: Limbus +
-- Sealed Fate; Shadow Lord: HTMB + Unafraid of the Dark;
-- Alexander/Odin/Bahamut: HTMB + Master Trials), so classify
-- checks Master Trial combos first, then the arena zone, and only
-- then boss names. Boss-name-only matching misfiled Ark Angel TT
-- (La'Loff HTMB) as a Master Trial before v1.10.4.
local BOSSES = {
 ['Sortie'] = {'aminon','dhartok','gartell','triboulex','aita',
  'degei','skomora','leshonn','ghatjot'},
 ['Odyssey'] = {'bumba','ngai','kalunga','mboze','ongo','xevioso',
  'arebati','gogmagog','dealan-dhe','marmorkrebs','henwen',
  'uragnite','sengann','bztavian'},
 ['Dynamis Divergence'] = {'disjoined galka','disjoined elvaan',
  'disjoined hume','disjoined mithra','disjoined tarutaru',
  'aurix','obstatrix','halphas','arch archon'},
 ['Omen'] = {'kei','kyou','gin','fu','ou','glassy craver',
  'glassy gorger','glassy thinker','sweetwater','caturae'},
 ['Geas Fete'] = {'schah','albuch','vinipata','zerde','yakshi',
  'duke vepar','pazuzu','warder of courage','kouryu',
  'maju','yakushi','naga raja','syou','azeban','mireu',
  'sarsaok','tumult curator','erythros','neak','jailer of love',
  'absolute virtue','pandemonium warden','ark angel','kirin',
  'genbu','seiryu','suzaku','byakko'},
 ['Limbus'] = {'proto-ultima','proto-omega','arch-ultima',
  'arch-omega','arch ultima','arch omega','ultima','omega'},
 ['High Tier BF'] = {'ark angel','divine might','shadow lord',
  'kam\'lanaut','eald\'narche','odin','alexander','lilith',
  'cait sith','fenrir','diabolos','bahamut','omega','ultima',
  'tenzen','shantotto','maat','avesta','lady lilith','promathia',
  'ifrit prime','shiva prime','garuda prime','titan prime',
  'ramuh prime','leviathan prime','cloud of darkness','shinryu',
  'high tier'},
 -- Only names unique to Master Trials; shared bosses are caught
 -- by the combo rules in is_master_trial below.
 ['Master Trials'] = {'brunhilde','gerhilde','grimgerde',
  'helmwige','ortlinde','rossweisse','schwertleite','siegrune',
  'waltraute','tzee xicu','bloodcrown brradhod',
  'za\'dha adamantking'},
}
-- HTMB bosses that appear in NO Master Trial. Their arena can
-- still be a Master Trial zone (Cloud of Darkness HTMB is in
-- Reisenjima Sanctorium, Heroines' Combat II's arena; Lady
-- Lilith HTMB is in Walk of Echoes, an Odyssey zone), so these
-- names outrank the zone rule below. Shared bosses (Ark Angels,
-- Alexander, Odin, Bahamut, Shadow Lord, Kam'lanaut/Eald'narche,
-- Omega/Ultima) are deliberately NOT here: combo + zone rules
-- decide those.
local HTBF_UNIQUE = {'cloud of darkness','shinryu','lady lilith',
 'lilith ascendant','cait sith','fenrir','diabolos','tenzen',
 'shantotto','maat','avesta','promathia','ifrit prime',
 'shiva prime','garuda prime','titan prime','ramuh prime',
 'leviathan prime'}
-- Arena zones, most specific first (Ra'Kaznar Inner Court is the
-- Oathsworn Blade Master Trial, not Sortie; Reisenjima Sanctorium
-- is Heroines' Combat II, not Omen/Geas Fete).
local ZONE_CAT = {
 {'ra\'kaznar inner court','Master Trials'},
 {'reisenjima sanctorium','Master Trials'},
 {'garden of ru\'hmet','Master Trials'},
 {'reisenjima henge','Omen'},
 {'maquette abdhaljs','Ambuscade'},
 {'la\'loff','High Tier BF'}, {'celestial nexus','High Tier BF'},
 {'stellar fulcrum','High Tier BF'}, {'throne room','High Tier BF'},
 {'qu\'bia arena','High Tier BF'}, {'balga','High Tier BF'},
 {'waughroom','High Tier BF'}, {'horlais peak','High Tier BF'},
 {'sealion','High Tier BF'}, {'empyreal paradox','High Tier BF'},
 {'monarch linn','High Tier BF'}, {'jade sepulcher','High Tier BF'},
 {'talacca cove','High Tier BF'}, {'cloister','High Tier BF'},
 {'full moon fountain','High Tier BF'},
 {'temenos','Limbus'}, {'apollyon','Limbus'},
 {'walk of echoes','Odyssey'},
 {'dynamis','Dynamis Divergence'},
 {'escha','Geas Fete'},
 {'ra\'kaznar','Sortie'},
}
local ARENA_CAT = {Omen=true, ['High Tier BF']=true,
    Ambuscade=true, ['Master Trials']=true}
local function current_zone()
    local ok, info = pcall(windower.ffxi.get_info)
    local zid = ok and info and info.zone or nil
    local zname = nil
    if zid and res and res.zones then
        local ok2, z = pcall(function() return res.zones[zid] end)
        if ok2 and z then zname = z.en or z.english end
    end
    return zid, zname
end
-- Word-boundary name match: 'ou' must not match inside 'courage',
-- 'gin' must not match inside other names, etc.
local function name_match(name, pat)
    local i = 1
    while true do
        local a, b = name:find(pat, i, true)
        if not a then return false end
        local before = a > 1 and name:sub(a - 1, a - 1) or ''
        local after = name:sub(b + 1, b + 1)
        if not before:match('[a-z]') and not after:match('[a-z]') then
            return true
        end
        i = a + 1
    end
end
local function has_boss(names, pat)
    for _, n in ipairs(names) do
        if name_match(n, pat) then return true end
    end
    return false
end
local function has_any_boss(names, pats)
    for _, pat in ipairs(pats) do
        if has_boss(names, pat) then return true end
    end
    return false
end
local function count_bosses(names, pats)
    local n = 0
    for _, pat in ipairs(pats) do
        if has_boss(names, pat) then n = n + 1 end
    end
    return n
end
-- The seven Master Trials reuse HTMB/Limbus/Geas bosses, so they
-- are identified by the combination (or their unique adds), never
-- by a single shared boss name.
local function is_master_trial(names, zone)
    local valkyries = BOSSES['Master Trials']
    if has_any_boss(names, valkyries) then return true end
    -- Crystal Paradise: Ark Angels WITH the Zilart brothers.
    -- Ark Angels alone are HTMB (La'Loff) or Geas Fete (Escha).
    if has_boss(names, 'ark angel') and has_any_boss(names,
        {'kam\'lanaut', 'eald\'narche'}) then return true end
    -- Black and White: Alexander + Odin (either alone is HTMB).
    if has_boss(names, 'alexander') and has_boss(names, 'odin') then
        return true
    end
    if zone:find('alzadaal', 1, true) and has_any_boss(names,
        {'alexander', 'odin'}) then return true end
    -- Unafraid of the Dark: Shadow Lord + a Beastmen leader.
    if has_boss(names, 'shadow lord') and has_any_boss(names,
        {'tzee xicu', 'bloodcrown brradhod',
         'za\'dha adamantking'}) then return true end
    -- Sealed Fate: Arch-Ultima AND Arch-Omega together (each
    -- alone is Limbus), or either in the Garden of Ru'Hmet.
    local arch_u = has_any_boss(names, {'arch-ultima', 'arch ultima'})
    local arch_o = has_any_boss(names, {'arch-omega', 'arch omega'})
    if arch_u and arch_o then return true end
    if zone:find('ru\'hmet', 1, true) and (arch_u or arch_o) then
        return true
    end
    -- Wings of War: Chaos + Bahamut (Bahamut alone is HTMB).
    if has_boss(names, 'chaos') and has_boss(names, 'bahamut') then
        return true
    end
    if zone:find('throne room', 1, true)
        and has_boss(names, 'chaos') then return true end
    -- Oathsworn Blade: August + Teodor (Naakuals join them; a
    -- lone Naakual is Wildskeeper/Odyssey, and the Inner Court
    -- zone rule below catches the trial itself).
    if has_boss(names, 'august') and has_boss(names, 'teodor') then
        return true
    end
    -- Heroines' Combat II: several heroines together (the
    -- Sanctorium zone rule below also catches it).
    if count_bosses(names, {'iroha','lion','prishe','nashmeira',
        'lilisette','arciela'}) >= 2 then return true end
    return false
end
local function zone_category(zone)
    for _, zc in ipairs(ZONE_CAT) do
        if zone:find(zc[1], 1, true) then
            -- Old Dynamis is not Dynamis Divergence.
            if zc[1] == 'dynamis'
                and not zone:find('[d]', 1, true)
                and not zone:find('divergence', 1, true) then
                return nil
            end
            return zc[2]
        end
    end
    return nil
end
local function boss_in_category(names, cat)
    return has_any_boss(names, BOSSES[cat] or {})
end
-- Returns category, important(bool). Manual tag wins + important.
local function classify_fight(f)
    local manual = canon_category(settings.category)
    if manual then return manual,
        manual ~= 'Other' and manual ~= 'Exemplar' end
    local names = {}
    for n in pairs(f.enemies or {}) do names[#names+1] = n:lower() end
    if f.target_name then names[#names+1] = f.target_name:lower() end
    local zone = (f.zone or ''):lower()
    if is_master_trial(names, zone) then
        return 'Master Trials', true
    end
    -- Unique HTMB boss beats arena zone (Cloud of Darkness in
    -- Reisenjima Sanctorium is High Tier BF, not Heroines' MT).
    if has_any_boss(names, HTBF_UNIQUE) then
        return 'High Tier BF', true
    end
    for _, n in ipairs(names) do
        if n:sub(1, 6) == 'locus ' or n:sub(1, 5) == 'apex ' then
            return 'Exemplar', false
        end
    end
    -- Arena zone beats boss name: the same boss is different
    -- content in different arenas (Ark Angel TT in La'Loff is
    -- High Tier BF, in Escha Ru'Aun it is Geas Fete).
    local zcat = zone_category(zone)
    if zcat then
        return zcat, ARENA_CAT[zcat] == true
            or boss_in_category(names, zcat)
    end
    for _, cat in ipairs({'Sortie','Odyssey','Omen',
        'Dynamis Divergence','High Tier BF','Geas Fete','Limbus',
        'Master Trials'}) do
        if boss_in_category(names, cat) then
            return cat, true
        end
    end
    return 'Other', false
end
local function note_enemy(f, id)
    if not id then return end
    local n = mob_name(id)
    if not n or n:match('^mob %d+$') then return end
    f.enemies[n] = true
    -- v1.13.9: a known boss promotes over an add/pet title.
    -- Fights often start on (or swap to) an add - Triboulex
    -- logged as Malicious Spire, Ark Angel MR as Ark Angel's
    -- Tiger - so when a named boss shows up and the current
    -- title is not one, the boss takes the title. Possessive
    -- pet names never count as the boss ('ark angel' matches
    -- inside "Ark Angel's Tiger").
    if f.target_name and f.target_name ~= n
        and not n:find("'s ", 1, true) then
        local function known(name)
            if name:find("'s ", 1, true) then return false end
            local names = {name:lower()}
            if has_any_boss(names, HTBF_UNIQUE) then
                return true
            end
            for cat in pairs(BOSSES) do
                if boss_in_category(names, cat) then
                    return true
                end
            end
            return false
        end
        if known(n) and not known(f.target_name) then
            f.target_id = id
            f.target_name = n
            f.boss_name = n
            f.last_boss_hpp = nil
            -- Drop HP samples taken while the add held the
            -- title; the timeline is the boss's, not the add's.
            local kept = {}
            for _, hp in ipairs(f.boss_hp or {}) do
                if hp.name == n then kept[#kept + 1] = hp end
            end
            f.boss_hp = kept
        end
    end
end

local function start_fight(target_id)
    if F.active then
        if target_id and is_enemy(target_id) then
            F.mobs[target_id] = os.time()
            note_enemy(F, target_id)
            if not F.target_id then
                F.target_id = target_id
                F.target_name = mob_name(target_id)
            end
        end
        return
    end
    local keep_auto = settings.auto_report
    F = new_fight(os.time())
    settings.auto_report = keep_auto
    F.active = true
    F.last_combat = os.time()
    F.last_action = os.time()
    F.target_id = target_id
    F.target_name = target_id and mob_name(target_id) or nil
    F.zone_id, F.zone = current_zone()
    if pending_woe_difficulty
        and os.time() - pending_woe_difficulty.at < 300 then
        apply_detected_difficulty(pending_woe_difficulty.code,
            'battlefield entry')
    end
    pending_woe_difficulty = nil
    stamp_difficulty(F)
    rebuild_party_jobs()
    capture_jobs(F)
    if target_id and is_enemy(target_id) then
        F.mobs[target_id] = os.time()
        note_enemy(F, target_id)
    end
    log_event('fight start' ..
        (F.target_name and (' vs ' .. F.target_name) or ''))
    boss_hp_note(target_id)
    -- Fallback only: entry detection normally tags HTMB/
    -- Ambuscade before the fight starts. If still untagged in
    -- one of those categories/zones, prompt once for this fight.
    if not F.difficulty and settings.diff_prompt ~= false
        and not F.diff_prompted then
        local cat = classify_fight(F)
        local zcat = zone_category((F.zone or ''):lower())
        if cat == 'High Tier BF' or cat == 'Ambuscade'
            or zcat == 'High Tier BF' or zcat == 'Ambuscade' then
            F.diff_prompted = true
            chat('difficulty untagged for this '
                .. ((cat == 'Ambuscade' or zcat == 'Ambuscade')
                    and 'Ambuscade' or 'HTMB')
                .. ' fight - tag it: //vana diff ve|e|n|d|vd'
                .. ' (sticky; //vana diff prompt off to silence)')
        end
    end
    persist_fight_snapshot()
end

-- Callers must have verified involvement (see mob_involved);
-- touch_combat itself trusts that and tracks the mob.
local function touch_combat(target_id)
    if not F.active then start_fight(target_id) end
    F.last_combat = os.time()
    F.last_action = os.time()
    if target_id and is_npc(target_id) then
        ep_track(target_id)
        F.mobs[target_id] = os.time()
        note_enemy(F, target_id)
        if not F.target_id then
            F.target_id = target_id
            F.target_name = mob_name(target_id)
        end
        boss_hp_note(target_id)
    end
end

local function pct(n, d)
    if not d or d <= 0 then return 0 end
    return n * 100 / d
end

local function sorted_rows(tbl, limit)
    local rows = {}
    for name, e in pairs(tbl) do
        rows[#rows + 1] = {name = name, count = e.count,
                           total = e.total, max = e.max}
    end
    table.sort(rows, function(a, b)
        if a.total ~= b.total then return a.total > b.total end
        return a.count > b.count
    end)
    while #rows > (limit or 5) do table.remove(rows) end
    return rows
end

-- Recommendation rules. Every line is tied to an observed number;
-- nothing here guesses hidden rates.
-- v1.12.7 threshold scaling: counts that grow with fight length
-- are judged as rates/shares, not absolutes, so a 3-minute and a
-- 12-minute fight at the same rate get the same verdict. Each
-- scaled rule keeps a small minimum count/sample so a 20-second
-- fight cannot trip a rate on one event. Anchors are the old
-- absolute thresholds read as a ~3-minute fight (e.g. 3 enemy
-- casts = 1.0/min). Deaths and biggest-hit-%-of-HP stay absolute:
-- one death / one 25%-of-HP hit matters at any duration.
-- Party size enters where the fair share depends on it: damage
-- taken share and hate time share vs the 1/N even split.
local function trunc_names(t)
    if #t > 40 then return t:sub(1, 38) .. '..' end
    return t
end
local function recommendations_uncached(f)
    local recs = {}
    local dur = math.max(1, (f.ended or os.time()) - f.start)
    local me = windower.ffxi.get_player()
    local max_hp = (me and me.vitals and me.vitals.max_hp) or 0
    local mins = dur / 60
    -- count >= rate/min, with a minimum-count floor for short fights
    local function rate_hit(count, per_min, floor)
        return count >= (floor or 1) and count >= per_min * mins
    end
    -- seconds >= share of fight, with a minimum-seconds floor
    local function share_hit(secs, share, floor)
        return secs >= (floor or 0) and secs >= share * dur
    end
    -- Rate text only once a minute of fight backs it; shorter
    -- fights would extrapolate absurd per-minute numbers.
    local function rate_txt(count)
        if dur < 60 then return '' end
        return string.format('%.1f/min, ', count / mins)
    end
    -- Party size for fair-share context: recorded jobs first
    -- (same-zone party), else friendly buckets that took/dealt.
    local party_n = 0
    for _ in pairs(f.jobs or {}) do party_n = party_n + 1 end
    if party_n == 0 then
        for _ in pairs(f.party or {}) do party_n = party_n + 1 end
    end
    party_n = math.max(1, math.min(18, party_n))
    local party_taken = 0
    for _, e in pairs(f.party or {}) do
        party_taken = party_taken + (e.taken or 0)
    end
    -- Your share of all friendly damage taken (nil when unknown:
    -- no party buckets, or buckets do not cover your intake).
    local taken_share = nil
    if party_taken > 0 and party_taken >= f.taken then
        taken_share = pct(f.taken, party_taken)
    end

    if #f.deaths > 0 then
        for _, d in ipairs(f.deaths) do
            if d.me then
                recs[#recs + 1] = 'You died (' .. d.cause ..
                    '). Swap DT earlier, keep reraise up, check ' ..
                    'biggest hits below.'
            end
        end
    end
    local tanking = is_tanking(f, dur)
    if max_hp > 0 and f.max_hit_taken >= max_hp * 0.25 then
        recs[#recs + 1] = string.format(tanking
            and 'Biggest hit %d (%s) = %.0f%% of your HP ' ..
                'while tanking. DT/hybrid; check healer.'
            or 'Biggest hit %d (%s) = %.0f%% of your HP. ' ..
                'DT/hybrid set for that move, or stun it.',
            f.max_hit_taken, f.max_hit_name or '?',
            pct(f.max_hit_taken, max_hp))
    elseif dur >= 30 and f.taken / dur >= (taken_share
            and not tanking and party_n >= 3
            and taken_share >= 250 / party_n and 100
            or taken_share and not tanking and party_n >= 3
            and taken_share <= 50 / party_n and 200 or 150) then
        -- Sustained intake is a rate already; party share moves
        -- the bar: eating 2.5x your even share flags at 100/sec,
        -- half your even share (party-wide AoE) needs 200/sec.
        local share_txt = taken_share and string.format(
            ' (%.0f%% of party taken)', taken_share) or ''
        recs[#recs + 1] = string.format(tanking
            and 'Damage taken %.0f/sec sustained%s while ' ..
                'tanking. Stay in hybrid/DT; intake is the job.'
            or 'Damage taken %.0f/sec sustained%s. Hybrid/DT ' ..
                'set will beat a glass TP set here.',
            f.taken / dur, share_txt)
    end
    if share_hit(f.low_hp_secs, 0.05, 10) then
        recs[#recs + 1] = string.format(tanking
            and 'Spent %ds (%.0f%% of fight) under 30%% HP ' ..
                '(low %d%%) while tanking. DT + healer check.'
            or 'Spent %ds (%.0f%% of fight) under 30%% HP ' ..
                '(low %d%%). Earlier DT swap / dedicated healer.',
            f.low_hp_secs, pct(f.low_hp_secs, dur), f.min_hpp)
    end

    local spell_total, spell_dmg = 0, 0
    for _, e in pairs(f.enemy_spells) do
        spell_total = spell_total + e.count
        spell_dmg = spell_dmg + e.total
    end
    if rate_hit(spell_total, 1.0, 3) and f.silences == 0 then
        recs[#recs + 1] = string.format(
            'Enemy cast %d spells (%s%d dmg), nobody ' ..
            'silenced/Addled. Silence/Addle/stun, or MDB/MEVA.',
            spell_total, rate_txt(spell_total), spell_dmg)
    end
    local move_total, move_dmg, worst_move, worst_dmg = 0, 0, nil, 0
    for name, e in pairs(f.enemy_moves) do
        move_total = move_total + e.count
        move_dmg = move_dmg + e.total
        if e.max > worst_dmg then worst_dmg, worst_move = e.max, name end
    end
    if rate_hit(move_total, 4 / 3, 4) and f.stuns == 0
       and move_dmg > 0 then
        recs[#recs + 1] = string.format(
            '%d enemy TP moves (%s%d dmg, worst %s %d), ' ..
            'nobody stunned. Stun rotation / TP denial.',
            move_total, rate_txt(move_total), move_dmg,
            worst_move or '?', worst_dmg)
    end
    if rate_hit(f.enemy_buff_casts, 2 / 3, 2)
       and f.dispels == 0 then
        local names = {}
        for n in pairs(f.enemy_buff_names) do names[#names + 1] = n end
        table.sort(names)
        recs[#recs + 1] = string.format(
            'Enemy buffed %dx (%s%s), nobody ' ..
            'dispelled. Dispel / Finale slot.',
            f.enemy_buff_casts, rate_txt(f.enemy_buff_casts),
            trunc_names(table.concat(names, ', ')))
    end
    -- Hate: flips as a rate, and time-on-you as a share vs the
    -- 1/N even split (solo/duo: share is meaningless, rate only).
    local hate_share = pct(f.hate_on_me_secs, dur)
    if rate_hit(f.hate_flips, 1.0, 3)
       and (tanking or party_n < 3
            or hate_share >= math.max(10, 150 / party_n)) then
        recs[#recs + 1] = string.format(tanking
            and 'Hate flipped %d times (%son you %.0f%%, ' ..
                'tanking). Enmity tools / DT to hold it.'
            or 'Hate flipped %d times (%son you %.0f%%). Let ' ..
                'tank build, dump hate, -enmity set.',
            f.hate_flips, rate_txt(f.hate_flips), hate_share)
    end

    local swings = f.melee_hit + f.melee_miss
    if swings >= 20 and pct(f.melee_hit, swings) < 85 then
        recs[#recs + 1] = string.format(
            'Melee accuracy %.0f%% (%d/%d). Accuracy TP tier, ' ..
            'Madrigal / Hunter\'s Roll, or food swap.',
            pct(f.melee_hit, swings), f.melee_hit, swings)
    end
    if (f.ws_count or #f.ws) >= 3 then
        local avg_tp = f.ws_tp_sum / (f.ws_count or #f.ws)
        if avg_tp >= 2200 then
            recs[#recs + 1] = string.format(
                'Average WS at %.0f TP. WS closer to 1000 unless ' ..
                'the WS scales hard; held TP is lost WS count.',
                avg_tp)
        end
    end
    if share_hit(f.tp_overcap_secs, 0.05, 15) then
        recs[#recs + 1] = string.format(
            'Sat at 3000 TP for %ds (%.0f%% of fight). WS ' ..
            'earlier, or spend on a skillchain partner.',
            f.tp_overcap_secs, pct(f.tp_overcap_secs, dur))
    end
    local ws_total = f.ws_count or #f.ws
    if f.ws_miss >= 2 and ws_total > 0
       and pct(f.ws_miss, ws_total) >= 15 then
        -- Misses as a share of WS fired: 2/6 is a set problem,
        -- 2/40 over a long fight is noise.
        recs[#recs + 1] = string.format(
            '%d/%d weapon skills missed (%.0f%%). WS accuracy ' ..
            'set / acc food before more attack.',
            f.ws_miss, ws_total, pct(f.ws_miss, ws_total))
    end

    if f.sample_secs >= 30 and f.sample_secs >= dur * 0.5 then
        local weak = {}
        for name, secs in pairs(f.buff_secs) do
            if KEY_BUFF[name:lower()] then
                local p = pct(secs, f.sample_secs)
                if p >= 20 and p < 70 then
                    weak[#weak + 1] = string.format('%s %.0f%%', name, p)
                end
            end
        end
        table.sort(weak)
        if #weak > 0 then
            while #weak > 3 do table.remove(weak) end
            recs[#recs + 1] = 'Key buff uptime low: ' ..
                table.concat(weak, ', ') ..
                '. Reapply sooner / ask support to refresh.'
        end
    end

    for name, e in pairs(f.debuffs_on_me) do
        if rate_hit(e.count, 2 / 3, 2)
           or share_hit(e.secs, 0.10, 20) then
            recs[#recs + 1] = string.format(
                '%s landed on you %dx (%ds, %.0f%% of fight). ' ..
                'Erase/-na, barspell, Panacea, or MEVA swap.',
                name, e.count, e.secs, pct(e.secs, dur))
        end
    end
    if rate_hit(f.debuff_resisted, 1.0, 3) then
        recs[#recs + 1] = string.format(
            'Your debuffs resisted %d times (%s). MAcc set / ' ..
            'Languor / Frazzle before re-casting.',
            f.debuff_resisted,
            dur >= 60 and string.format('%.1f/min',
                f.debuff_resisted / mins) or 'short fight')
    end
    if dur >= 60 and f.dealt > 0 and f.dealt / dur < 300
       and swings >= 20 then
        recs[#recs + 1] = string.format(
            'Your DPS %.0f over %ds. Check buff uptime and WS ' ..
            'rate above before changing gear.',
            f.dealt / dur, dur)
    end
    if #recs == 0 then
        recs[#recs + 1] = 'Clean fight. No red flags in damage ' ..
            'taken, hate, buffs, or WS timing.'
    end
    return recs
end

-- v1.12.4 perf: recommendations were recomputed on every 10Hz
-- panel render. Cache per fight table, keyed by every input the
-- rules read (duration second included: thresholds/DPS text use
-- it). Unchanged inputs = same table back, no recompute.
party_cache.rec = {fight = nil, sig = nil, recs = nil}
local function recommendations(f)
    local dur = math.max(1, (f.ended or os.time()) - f.start)
    local parts = {dur, #f.deaths, f.max_hit_taken,
        f.max_hit_name or '', f.taken, f.low_hp_secs, f.min_hpp,
        f.silences, f.stuns, f.dispels, f.enemy_buff_casts,
        f.hate_flips, f.hate_on_me_secs, f.melee_hit,
        f.melee_miss, f.ws_count or #f.ws, f.ws_tp_sum, f.tp_overcap_secs,
        f.ws_miss, f.sample_secs, f.debuff_resisted, f.dealt}
    -- v1.12.7: party size / taken share feed scaled thresholds.
    local pn, pb, pt = 0, 0, 0
    for _ in pairs(f.jobs or {}) do pn = pn + 1 end
    for _, e in pairs(f.party or {}) do
        pb = pb + 1
        pt = pt + (e.taken or 0)
    end
    if pn == 0 then pn = pb end
    parts[#parts + 1] = pn .. ':' .. pt
    for name, e in pairs(f.enemy_spells) do
        parts[#parts + 1] = name .. e.count .. ':' .. e.total
    end
    for name, e in pairs(f.enemy_moves) do
        parts[#parts + 1] = name .. e.count .. ':' .. e.total
            .. ':' .. e.max
    end
    for name in pairs(f.enemy_buff_names) do
        parts[#parts + 1] = name
    end
    for name, secs in pairs(f.buff_secs) do
        if KEY_BUFF[name:lower()] then
            parts[#parts + 1] = name .. secs
        end
    end
    for name, e in pairs(f.debuffs_on_me) do
        parts[#parts + 1] = name .. e.count .. ':' .. e.secs
    end
    for _, d in ipairs(f.deaths) do
        parts[#parts + 1] = d.name .. d.cause
    end
    local sig = table.concat(parts, '|')
    if party_cache.rec.fight == f and party_cache.rec.sig == sig then
        return party_cache.rec.recs
    end
    local recs = recommendations_uncached(f)
    party_cache.rec.fight, party_cache.rec.sig, party_cache.rec.recs = f, sig, recs
    return recs
end

local function report_lines(f)
    local dur = math.max(1, (f.ended or os.time()) - f.start)
    local lines = {}
    lines[#lines + 1] = string.format(
        '=== VanaLogs report: %s%s, %ds ===',
        f.target_name or 'fight',
        f.difficulty and (' [' .. f.difficulty .. ' - ' ..
            (difficulty_label(f.difficulty) or '') .. ']') or '',
        dur)
    lines[#lines + 1] = string.format(
        'Dealt %d (%.0f dps) | Taken %d (%.0f/sec) | Healed %d',
        f.dealt, f.dealt / dur, f.taken, f.taken / dur, f.healed)
    local swings = f.melee_hit + f.melee_miss
    if swings > 0 then
        lines[#lines + 1] = string.format(
            'Melee %d/%d = %.0f%% acc', f.melee_hit, swings,
            pct(f.melee_hit, swings))
    end
    if (f.ws_count or #f.ws) > 0 then
        local parts = {}
        for _, w in ipairs(f.ws) do
            parts[#parts + 1] = string.format('%s %d%s', w.name,
                w.dmg, w.miss and ' MISS' or '')
        end
        lines[#lines + 1] = string.format(
            'WS x%d (avg TP %.0f): %s', f.ws_count or #f.ws,
            f.ws_tp_sum / (f.ws_count or #f.ws), table.concat(parts, ', '))
    end
    if feature_on('wseff') and (f.ws_count or #f.ws) > 0 then
        local e = ws_efficiency(f)
        if e then
            lines[#lines + 1] = string.format(
                'WS efficiency: avg %d dmg, %d dmg/1000 TP, ' ..
                'miss %.0f%%, held 2000+ TP x%d, avg interval %.1fs',
                e.avg_dmg, e.dmg_per_1000tp,
                pct(e.misses, e.count), e.held_2000,
                e.avg_interval)
        end
    end
    if feature_on('bosshp') and f.boss_hp and #f.boss_hp > 0 then
        local first, last = f.boss_hp[1], f.boss_hp[#f.boss_hp]
        lines[#lines + 1] = string.format(
            'Boss HP%%: %s %d%% -> %d%% (%d samples)',
            f.boss_name or f.target_name or 'target',
            first.hpp, last.hpp, #f.boss_hp)
    end
    local sc_party_count = f.sc_party_count
    local sc_party_damage = f.sc_party_damage
    if sc_party_count == nil or sc_party_damage == nil then
        -- Older/restored fight without party totals: sum the
        -- per-player SC closed counters.
        sc_party_count, sc_party_damage = 0, 0
        for _, e in pairs(f.party or {}) do
            sc_party_count = sc_party_count + (e.sc_count or 0)
            sc_party_damage = sc_party_damage
                + (e.sc_damage or 0)
        end
    end
    if sc_party_count > 0 then
        lines[#lines + 1] = string.format(
            'Party skillchains x%d for %d '
            .. '(separate from personal DPS)',
            sc_party_count, sc_party_damage)
    end
    if feature_on('parse') then
        local me = windower.ffxi.get_player()
        local mine = me and f.party[me.id]
            and f.party[me.id].parse
        if mine then
            local m = mine.melee
            local swings = m.hit + m.miss
            if swings > 0 then
                lines[#lines + 1] = string.format(
                    'Parse melee: acc %.1f%% crit %.1f%% ' ..
                    'avg %d (crit avg %d) multi %.2f/round ' ..
                    'main, %.2f off',
                    pct(m.hit, swings), pct(m.crit, m.hit),
                    m.hit > 0 and m.damage / m.hit or 0,
                    m.crit > 0 and m.crit_damage / m.crit or 0,
                    mine.multi_main.rounds > 0 and
                        mine.multi_main.swings
                        / mine.multi_main.rounds or 0,
                    mine.multi_off.rounds > 0 and
                        mine.multi_off.swings
                        / mine.multi_off.rounds or 0)
            end
            local d = mine.defense
            if d.incoming > 0 then
                lines[#lines + 1] = string.format(
                    'Parse defense: incoming %d evade %.1f%% ' ..
                    'parry %.1f%% block %.1f%% intimidate %d ' ..
                    'absorb %d retaliation %d/%d',
                    d.incoming, pct(d.evade, d.incoming),
                    pct(d.parry, d.incoming - d.evade),
                    pct(d.block,
                        d.incoming - d.evade - d.parry),
                    d.intimidate, d.absorb, d.retaliation,
                    d.retaliation_denom)
            end
        end
    end
    local taken_rows = sorted_rows(f.by_taken, 5)
    if #taken_rows > 0 then
        lines[#lines + 1] = '-- Damage taken by source --'
        for _, r in ipairs(taken_rows) do
            lines[#lines + 1] = string.format(
                '  %-24s x%-3d total %-7d max %d',
                r.name:sub(1, 24), r.count, r.total, r.max)
        end
    end
    local move_rows = sorted_rows(f.enemy_moves, 5)
    if #move_rows > 0 then
        lines[#lines + 1] = '-- Enemy TP moves --'
        for _, r in ipairs(move_rows) do
            lines[#lines + 1] = string.format(
                '  %-24s x%-3d dmg %-7d max %d',
                r.name:sub(1, 24), r.count, r.total, r.max)
        end
    end
    local spell_rows = sorted_rows(f.enemy_spells, 5)
    if #spell_rows > 0 then
        lines[#lines + 1] = '-- Enemy spells --'
        for _, r in ipairs(spell_rows) do
            lines[#lines + 1] = string.format(
                '  %-24s x%-3d dmg %-7d max %d',
                r.name:sub(1, 24), r.count, r.total, r.max)
        end
    end
    if f.hate_flips > 0 or f.hate_on_me_secs > 0 then
        lines[#lines + 1] = string.format(
            'Hate flips %d, on you %ds', f.hate_flips,
            f.hate_on_me_secs)
    end
    if #f.deaths > 0 then
        lines[#lines + 1] = '-- Deaths --'
        for _, d in ipairs(f.deaths) do
            lines[#lines + 1] = '  ' .. d.at .. ' ' .. d.name ..
                ' (' .. d.cause .. ')'
            if d.recap then
                lines[#lines + 1] = '    last 15s:'
                for _, r in ipairs(d.recap) do
                    lines[#lines + 1] = '      ' .. r
                end
            end
        end
    end
    lines[#lines + 1] = '-- Coach says --'
    for _, r in ipairs(recommendations(f)) do
        lines[#lines + 1] = '  * ' .. r
    end
    lines[#lines + 1] = 'Timeline: //vana log'
    return lines
end

local function save_report(f)
    local ok, files = pcall(require, 'files')
    if not ok or not files then return end
    local ok2, file = pcall(files.new,
        'data/last_fight_' .. char_file_tag(self_character_name())
        .. '.txt', true)
    if not ok2 or not file then return end
    local body = table.concat(report_lines(f), '\n') ..
        '\n\n-- Timeline --\n' .. table.concat(f.events, '\n') .. '\n'
    pcall(function() file:write(body) end)
end

-- Fight-end JSON was built twice in one frame (save_graph +
-- queue_upload), each a full encode of every bucket/WS row.
-- Cache per fight, keyed by the totals that change while live.
graph_mod.fight_json = function(f)
    if not graph_mod or not graph_mod.json then return nil end
    local jobs = {}
    if f.self_job then
        jobs[#jobs + 1] = (f.self_job.job or '') .. '/'
            .. (f.self_job.sub_job or '')
    end
    for name, e in pairs(f.jobs or {}) do
        jobs[#jobs + 1] = name .. '=' .. (e.job or '')
            .. '/' .. (e.sub_job or '')
    end
    for _, e in pairs(f.party or {}) do
        jobs[#jobs + 1] = (e.name or '') .. ':'
            .. (e.job or '') .. '/' .. (e.sub_job or '')
    end
    table.sort(jobs)
    local key = table.concat({f.ended or 0, f.dealt or 0,
        table.concat(jobs, ','),
        f.taken or 0, f.healed or 0, f.ws_count or #(f.ws or {}),
        f.ws_all_count or #(f.ws_all or {}),
        #(f.events or {}), f.category or '',
        f.difficulty or ''}, '|')
    if f._json_key == key and f._json_body then
        return f._json_body
    end
    local body = graph_mod.json(f)
    f._json_key, f._json_body = key, body
    return body
end
local function save_graph(f)
    if f then
        f.features = feature_snapshot()
        if not f.session then
            f.category, f.important = classify_fight(f)
        end
        if not f.difficulty then stamp_difficulty(f) end
        capture_jobs(f)
    end
    if not graph_mod then return nil end
    local ok, files = pcall(require, 'files')
    if not ok or not files then return nil end
    local tag = char_file_tag(self_character_name())
    -- fight_<character>.json is the single data source: the
    -- graph HTML fetches it, the site upload reads the same
    -- shape from the queue. Write it first, then the HTML shell.
    local ok4, jfile = pcall(files.new,
        'data/fight_' .. tag .. '.json', true)
    if ok4 and jfile and graph_mod.json then
        pcall(function() jfile:write(graph_mod.fight_json(f)) end)
    end
    -- v1.13.6: archive important fights so a missed auto-upload
    -- (toggle off, under gate, broken config) is recoverable by
    -- copying the file into data/upload_queue/ instead of being
    -- overwritten by the next boss. Newest 30 kept.
    if f and f.important and graph_mod.json then
        pcall(function()
            local base = windower.addon_path or 'addons/vanalogs/'
            if windower.create_dir then
                windower.create_dir(base .. 'data')
                windower.create_dir(base .. 'data/fight_archive')
            end
            local who = (self_character_name() or 'unknown')
                :gsub('[^%w]+', '_')
            local target = (f.target_name or 'Fight')
                :gsub('[^%w]+', '_')
            local name = string.format('fight_%d_%s_%s.json',
                f.start or os.time(), who, target)
            local fh = io.open(base .. 'data/fight_archive/'
                .. name, 'w')
            if fh then
                fh:write(graph_mod.fight_json(f)); fh:close()
            end
            if windower.get_dir then
                local list = windower.get_dir(
                    base .. 'data/fight_archive') or {}
                local names = {}
                for k, v in pairs(list) do
                    local n = type(v) == 'string' and v
                        or (type(k) == 'string' and k or '')
                    if n:match('^fight_%d+_.*%.json$') then
                        names[#names + 1] = n
                    end
                end
                table.sort(names)
                while #names > 30 do
                    os.remove(base .. 'data/fight_archive/'
                        .. table.remove(names, 1))
                end
            end
        end)
    end
    local ok2, file = pcall(files.new,
        'data/graph_' .. tag .. '.html', true)
    if not ok2 or not file then return nil end
    local ok3 = pcall(function()
        file:write(graph_mod.html(f, 'fight_' .. tag .. '.json'))
    end)
    if not ok3 then return nil end
    return (windower.addon_path or 'addons/vanalogs/') ..
        'data/graph_' .. tag .. '.html'
end

-- v1.5 auto-upload to the VanaLogs site. Lua never touches
-- the network (an Apps Script cold start would freeze the
-- client); it queues fight.json in data/upload_queue/ and
-- launches start_upload.vbs, which runs Upload-VanaLogs.ps1
-- hidden. The helper reads the private per-character keys and
-- the receiver url from VanaLogs's own
-- data/upload_config.json on this PC only and POSTs to the
-- VanaLogs Apps Script receiver, which checks the key
-- server-side. The key never leaves the PC except to Google.
-- v1.12.6: fully decoupled from XIchecklist - the old
-- xichecklist_config pointer is no longer read anywhere.

-- v1.8.3 local prune: uploaded fights live in
-- data/upload_queue/_sent/ after the helper sends them. Delete
-- _sent fight files older than settings.prune_days (default 5;
-- 0 = keep forever) so the folder does not grow forever. Age
-- comes from the fight-start epoch in the filename
-- (fight_<epoch>_<target>.json). ONLY _sent is touched - queued/
-- pending fights are never pruned, they still need to upload.
local last_prune = nil -- {count=, at=}
local function prune_sent()
    local days = tonumber(settings.prune_days) or 5
    if days <= 0 then return 0 end
    local base = windower.addon_path or 'addons/vanalogs/'
    local dir = base .. 'data/upload_queue/_sent/'
    local entries = nil
    if windower.get_dir then
        local ok, list = pcall(windower.get_dir, dir)
        if ok and type(list) == 'table' then entries = list end
    end
    if not entries then return 0 end
    local cutoff = os.time() - days * 86400
    local removed = 0
    for k, v in pairs(entries) do
        local name = type(v) == 'string' and v
            or (type(k) == 'string' and k or nil)
        if name then
            name = name:match('([^/\\]+)$') or name
            local epoch = tonumber(name:match('^fight_(%d+)_.*%.json$'))
            if epoch and epoch < cutoff then
                if os.remove(dir .. name) then
                    removed = removed + 1
                end
            end
        end
    end
    if removed > 0 then
        last_prune = {count = removed, at = os.time()}
    end
    return removed
end

-- Auto-upload on but no usable config/key: say so in game ONCE
-- per load, with the exact fix, instead of silently queueing
-- fights the helper can never send. Loose JSON field scan only;
-- key values are never printed or stored.
local upload_notice = {} -- .config / .auto_off shown flags
-- VanaLogs's own config only (v1.12.6 decouple):
-- data/upload_config.json carries "url" (the VanaLogs
-- receiver URL Darthjohnboy gives you), "player" (fallback name for
-- old unstamped fights) and per-character keys in a "keys"
-- map: {"CharacterName": "key", ...} - one entry per
-- character that uploads from this PC (multibox included).
-- The legacy single "player" + "key" pair still works for a
-- one-character setup. A non-empty "xichecklist_config" is a
-- pre-decouple leftover: it is never read, and its presence
-- means the migration below still needs doing, so it counts
-- as not configured even if keys/url look fine.
-- Returns true, or false + 'missing'|'legacy'.
local function upload_configured()
    local base = windower.addon_path or 'addons/vanalogs/'
    local fh = io.open(base .. 'data/upload_config.json', 'r')
    if not fh then return false, 'missing' end
    local body = fh:read('*a') or ''
    fh:close()
    local function field(k)
        return body:match('"' .. k .. '"%s*:%s*"([^"]*)"') or ''
    end
    local function usable_key(k)
        return k ~= '' and not k:find('^PASTE%-')
    end
    local legacy = field('xichecklist_config') ~= ''
    local url = field('url')
    if url == '' or url:find('RECEIVER-NOT-SET', 1, true) then
        return false, legacy and 'legacy' or 'missing'
    end
    -- Who is THIS client? Its own key must be present, or an
    -- alt would look configured here and fail in the helper.
    local me = self_character_name()
    local function covers(who)
        return not me or who == me
    end
    local keys_body = body:match('"keys"%s*:%s*{(.-)}') or ''
    for name, k in keys_body:gmatch(
            '"([^"]+)"%s*:%s*"([^"]*)"') do
        if name ~= 'YourCharacterName'
           and name ~= 'YourAltName'
           and usable_key(k) and covers(name) then
            if legacy then return false, 'legacy' end
            return true
        end
    end
    local player, key = field('player'), field('key')
    if player ~= '' and player ~= 'YourCharacterName'
       and usable_key(key) and covers(player) then
        if legacy then return false, 'legacy' end
        return true
    end
    return false, legacy and 'legacy' or 'missing'
end
local function maybe_upload_notice()
    if not settings.upload_auto then
        if upload_notice.auto_off then return end
        -- Sanity: a working standalone config but auto-upload
        -- off on an existing install usually means the toggle
        -- was lost in a settings migration, not a choice to
        -- stop uploading. Say so once; never flip it ourselves
        -- (uploads stay opt-in).
        -- v1.13.6: warn even if the config is also broken; gating
        -- this on upload_configured() meant a lost toggle + lost
        -- config together stayed silent through a whole Sortie run.
        if had_saved_settings then
            upload_notice.auto_off = true
            chat('auto-upload is OFF ' ..
                'for this character - fights will not upload. ' ..
                '//vana upload auto on to resume.')
        end
        return
    end
    if upload_notice.config then return end
    local ok, why = upload_configured()
    if ok then return end
    upload_notice.config = true
    local me = self_character_name() or 'YourCharacterName'
    if why == 'legacy' then
        chat('upload not configured: xichecklist_config in ' ..
            'data/upload_config.json is no longer read ' ..
            '(VanaLogs has its own config now). Fix: ' ..
            '1) move your key(s) into that file as "keys": ' ..
            '{"' .. me .. '": "your key"} - one entry per ' ..
            'character that uploads from this PC; ' ..
            '2) set "url" to the new VanaLogs receiver ' ..
            'url Darthjohnboy gives you; ' ..
            '3) remove the xichecklist_config line. ' ..
            'Then //vana upload. Or //vana upload auto off.')
    else
        chat('upload not configured: auto-upload is on but ' ..
            'data/upload_config.json is missing or incomplete. ' ..
            'Fix: copy upload_config.example.json to ' ..
            'data/upload_config.json, then set "player" to ' ..
            'your character, "keys": {"' .. me .. '": ' ..
            '"the key Darthjohnboy issued you"} (add an entry per ' ..
            'alt that uploads from this PC; the old single ' ..
            '"key" field also works for one character), and ' ..
            '"url" to the VanaLogs receiver url Darthjohnboy ' ..
            'gives you. Or //vana upload auto off.')
    end
end

-- v1.13.7: one launcher for every path that can start the
-- (Hung off upload_notice: the main chunk is at Lua's
-- 200-local limit, so no new top-level local here.)
-- helper. Before this, only queue_upload launched it, so fights
-- already sitting in upload_queue/ (recovered from the archive,
-- queued while auto-upload was off, or left by a failed run)
-- never auto-started: turning auto-upload on, reloading the
-- addon, and //vana upload status all left them stranded until
-- the next fight queued or start_upload.vbs was run by hand.
function upload_notice.launch()
    if not windower.execute then return false end
    local base = windower.addon_path or 'addons/vanalogs/'
    local launcher = (base:gsub('/', '\\')) .. 'start_upload.vbs'
    local ok = pcall(windower.execute, launcher)
    if not ok then
        ok = pcall(windower.execute, launcher, {})
    end
    return ok and true or false
end
function upload_notice.queued()
    local base = windower.addon_path or 'addons/vanalogs/'
    if not windower.get_dir then return 0 end
    local ok, list = pcall(windower.get_dir,
        base .. 'data/upload_queue/')
    if not ok or type(list) ~= 'table' then return 0 end
    local n = 0
    for k, v in pairs(list) do
        local name = type(v) == 'string' and v
            or (type(k) == 'string' and k or nil)
        if name then
            name = name:match('([^/\\]+)$') or name
            if name:match('^fight_.*%.json$') then n = n + 1 end
        end
    end
    return n
end
-- Start the helper iff fights are already queued. Returns
-- launched, count. Config gate: with no usable config the
-- helper can only write a failure status, and
-- maybe_upload_notice already tells the user the fix.
function upload_notice.flush()
    local n = upload_notice.queued()
    if n == 0 then return false, 0 end
    if not upload_configured() then return false, n end
    return upload_notice.launch(), n
end

local function queue_upload(f, force)
    prune_sent()
    if not force then maybe_upload_notice() end
    if not f or not graph_mod or not graph_mod.json then
        return false, 'no fight/graph yet'
    end
    f.features = feature_snapshot()
    capture_jobs(f)
    -- v1.10.2 multibox: stamp WHO recorded this fight so the
    -- helper uploads it under that character (own key), not the
    -- single config player. DS/Pali fights were landing as DJB.
    if f.self_job and f.self_job.name and f.self_job.name ~= '' then
        f.uploader = f.self_job.name
    end
    local dur = math.max(0, (f.ended or os.time()) - (f.start or 0))
    if f.session then f.category, f.important = 'Exemplar', true
    else f.category, f.important = classify_fight(f) end
    if not f.difficulty then stamp_difficulty(f) end
    if dur < 10 then
        -- Receiver validation minimum is 10s; queueing shorter
        -- (even forced) only leaves a file retrying forever.
        return false, 'fight under 10s, not queued ' ..
            '(receiver minimum; nothing to upload)'
    end
    if not force then
        if not settings.upload_auto then
            return false, 'auto-upload off'
        end
        if not f.important then
            return false, f.category ..
                ' fight not auto-uploaded (//vana upload forces it)'
        end
        if dur < 30 then
            return false, 'fight under 30s, not uploaded ' ..
                '(//vana upload forces it)'
        end
    end
    local base = windower.addon_path or 'addons/vanalogs/'
    pcall(function()
        if windower.create_dir then
            windower.create_dir(base .. 'data')
            windower.create_dir(base .. 'data/upload_queue')
        end
    end)
    local target = (f.target_name or 'Fight'):gsub('[^%w]+', '_')
    -- Uploader in the filename: multibox clients recording the
    -- same fight share this queue folder and would otherwise
    -- overwrite each other's file (same epoch + target).
    local who = (f.uploader or 'unknown'):gsub('[^%w]+', '_')
    local name = string.format('fight_%d_%s_%s.json',
        f.start or os.time(), who, target)
    local fh = io.open(base .. 'data/upload_queue/' .. name, 'w')
    if not fh then return false, 'could not write upload queue' end
    fh:write(graph_mod.fight_json(f))
    fh:close()
    local launched = upload_notice.launch()
    if launched then
        return true, 'upload queued [' .. (f.category or 'Other') ..
            ((f.category == 'High Tier BF' or f.category == 'Ambuscade')
             and f.difficulty
             and (' ' .. f.difficulty) or '') .. ']: ' .. name
    end
    return true, 'upload queued: ' .. name ..
        ' (helper not launched - run Upload-VanaLogs.ps1)'
end

local function upload_status()
    local base = windower.addon_path or 'addons/vanalogs/'
    local fh = io.open(base .. 'data/upload_status.txt', 'r')
    if not fh then
        return 'no upload yet (auto ' ..
            (settings.upload_auto and 'on' or 'off') .. ', min ' ..
            '30s)'
    end
    local line = fh:read('*l') or ''
    fh:close()
    -- Receiver Drive scope not authorized yet: the raw Apps Script
    -- exception is long and cryptic in chat; say what to do instead.
    -- Fights stay queued and upload once Drive is allowed.
    if line:find('DriveApp', 1, true)
        and line:find('permission', 1, true) then
        line = 'upload blocked: receiver Drive not authorized - ' ..
            'in Apps Script run listFights once and allow Drive, ' ..
            'then //vana upload (queued fights retry)'
    end
    local days = tonumber(settings.prune_days) or 5
    local prune = days > 0
        and ('prune _sent >' .. days .. 'd')
        or 'prune off'
    if last_prune then
        prune = prune .. ', last removed ' .. last_prune.count
    end
    return line .. ' (auto ' ..
        (settings.upload_auto and 'on' or 'off') .. ', ' ..
        prune .. ')'
end

-- Fight duration ends at the last combat/death action, not at
-- whenever the close trigger fires (15s quiet timer, manual stop
-- minutes later, upload command) - that padded every duration/DPS.
local function fight_end_stamp(f)
    local last = f and f.last_action or 0
    if last and last > 0 then
        return math.max(f.start or last,
            math.min(os.time(), last))
    end
    return f and f.start or os.time()
end
local function end_fight(reason)
    if not F.active then return end
    -- v1.13.9: final title check before classify/upload. A
    -- known boss among the enemies beats an add title even if
    -- promotion never fired live (snapshot restore, boss only
    -- seen in packets); a possessive pet title with no boss
    -- seen resolves to its owner.
    do
        local function known(name)
            if not name or name:find("'s ", 1, true) then
                return false
            end
            local names = {name:lower()}
            if has_any_boss(names, HTBF_UNIQUE) then
                return true
            end
            for cat in pairs(BOSSES) do
                if boss_in_category(names, cat) then
                    return true
                end
            end
            return false
        end
        if not known(F.target_name) then
            for n in pairs(F.enemies or {}) do
                if known(n) then
                    F.target_name = n
                    F.boss_name = n
                    local kept = {}
                    for _, hp in ipairs(F.boss_hp or {}) do
                        if hp.name == n then
                            kept[#kept + 1] = hp
                        end
                    end
                    F.boss_hp = kept
                    break
                end
            end
        end
        if F.target_name then
            local owner = F.target_name:match("^(.+)'s .+$")
            if owner then F.target_name = owner end
        end
    end
    F.active = false
    F.ended = fight_end_stamp(F)
    log_event('fight end (' .. (reason or 'done') .. ')')
    last_fight = F
    F.category, F.important = classify_fight(F)
    save_report(F)
    save_graph(F)
    local up_ok, up_msg = queue_upload(F, false)
    if up_ok then
        chat(up_msg)
    elseif F.important then
        -- v1.13.6: never silently drop a boss/arena fight. Six of
        -- eight Sortie bosses vanished this way (auto-upload off,
        -- no message, last_fight overwritten by the next boss).
        chat('NOT uploaded: ' .. tostring(up_msg))
    end
    if settings.auto_report then
        for _, line in ipairs(report_lines(F)) do chat(line) end
    else
        chat('fight logged. //vana report')
    end
    F = new_fight()
    clear_fight_snapshot()
end

-- v1.7 Exemplar session: EP is trash chains, so aggregate the
-- whole session (party DPS buckets, kills, EP from chat gain
-- lines, downtime = seconds with no party damage dealt) and
-- upload ONE Exemplar session instead of per-mob fights.
local function ep_stats()
    ep_poll(true)
    local dur = math.max(1, os.time() - EP.start)
    local dealt = 0
    for _, e in pairs(EP.party) do dealt = dealt + e.dealt end
    -- v1.12.9: downtime tracked incrementally in
    -- ep_party_add; rebuilding an active-second table and
    -- looping every session second each panel tick was pure
    -- allocation churn on multi-hour sessions.
    local active_secs = math.min(dur, EP.active_secs or 0)
    local tail_gap = EP._last_dealt_sec
        and math.max(0, dur - 1 - EP._last_dealt_sec) or dur
    local longest = math.max(EP.longest_gap or 0, tail_gap)
    local hrs = dur / 3600
    return {duration = dur, dealt = dealt,
        dps = dealt / dur,
        sc_damage = EP.sc_party_damage or 0,
        sc_count = EP.sc_party_count or 0,
        kills = EP.kills,
        kills_per_hour = EP.kills / hrs, ep = EP.ep,
        ep_per_hour = EP.ep / hrs,
        downtime_secs = dur - active_secs,
        downtime_pct = (dur - active_secs) * 100 / dur,
        longest_gap_secs = longest, active_secs = active_secs}
end
local function ep_status_line()
    local st = ep_stats()
    return string.format(
        'EP session %d:%02d | kills %d (%.0f/hr) | EP %d ' ..
        '(%.0f/hr) | party DPS %.0f | downtime %ds (%.0f%%, ' ..
        'longest %ds)',
        math.floor(st.duration / 60), st.duration % 60,
        st.kills, st.kills_per_hour, st.ep, st.ep_per_hour,
        st.dps, st.downtime_secs, st.downtime_pct,
        st.longest_gap_secs)
end
local function ep_panel_line()
    local st = ep_stats()
    return string.format(
        'EP %d:%02d kills %d (%.0f/hr) EP %d (%.0f/hr) DPS %.0f',
        math.floor(st.duration / 60), st.duration % 60,
        st.kills, st.kills_per_hour, st.ep, st.ep_per_hour,
        st.dps)
end
local function ep_start()
    if EP then chat('EP session already running. ' ..
        ep_status_line()); return end
    local zid, zname = current_zone()
    EP = {start = os.time(), party = {}, kills = 0, ep = 0,
          sc_party_damage = 0, sc_party_count = 0,
          deaths = {}, graph_events = {}, kill_names = {},
          tracked = {}, recent_kills = {}, buff_secs = {},
          party_buffs = {}, party_debuffs = {}, recent = {},
          sample_secs = 0, last_sample = 0, jobs = {},
          ws = {}, ws_all = {}, ws_count = 0, ws_all_count = 0,
        ws_miss = 0, ws_tp_sum = 0, last_ws_at = nil,
          active_secs = 0, longest_gap = 0,
          self_job = nil, zone = zname, zone_id = zid}
    rebuild_party_jobs()
    capture_jobs(EP)
    chat('EP session started' ..
        (zname and (' in ' .. zname) or '') ..
        '. //vana ep status | //vana ep stop uploads it.')
end
local function ep_stop()
    if not EP then chat('no EP session running ' ..
        '(//vana ep start)'); return end
    local st = ep_stats()
    local S = new_fight(EP.start)
    S.ended = os.time()
    S.target_name = 'Exemplar session'
    S.category, S.important, S.session = 'Exemplar', true, st
    S.zone, S.zone_id = EP.zone, EP.zone_id
    S.party, S.deaths = EP.party, EP.deaths
    S.sc_party_damage = EP.sc_party_damage or 0
    S.sc_party_count = EP.sc_party_count or 0
    -- v1.10.3: WS efficiency was always empty on EP sessions:
    -- self WS landed in the per-mob fight (reset each chain)
    -- and the session export carried a fresh empty ws list.
    S.ws_all = EP.ws_all or {}
    S.ws_count = EP.ws_count or #(EP.ws or {})
    S.ws_all_count = EP.ws_all_count or #S.ws_all
    S.ws, S.ws_miss, S.ws_tp_sum = EP.ws or {}, EP.ws_miss or 0,
        EP.ws_tp_sum or 0
    S.buff_secs, S.party_buffs = EP.buff_secs, EP.party_buffs
    S.party_debuffs = EP.party_debuffs
    capture_jobs(EP)
    S.jobs, S.self_job = EP.jobs, EP.self_job
    S.graph_events = EP.graph_events
    S.sample_secs = st.duration
    local top, topn = nil, 0
    for n, c in pairs(EP.kill_names) do
        if c > topn then top, topn = n, c end
    end
    st.top_mob, st.top_mob_kills = top, topn
    -- ASCII hyphens: target prints to FFXI chat (Shift-JIS).
    S.target_name = 'Exemplar' ..
        (EP.zone and (' - ' .. EP.zone) or '') ..
        (top and (' - ' .. top .. ' x' .. topn) or '')
    chat(ep_status_line())
    EP = nil
    save_graph(S)
    local ok, msg = queue_upload(S, true)
    chat(msg)
end

local function res_lookup(tbl, id)
    if not tbl or not id then return nil end
    local e = tbl[id]
    if e then return e end
    if tbl.with then
        local ok, found = pcall(function()
            return tbl:with('id', id) end)
        if ok then return found end
    end
    return nil
end

local function entry_name(e)
    return e and (e.en or e.english) or nil
end

-- Category 7/8 (readying / cast start): act.param is a start code
-- (e.g. 24931/28787), the real ability/spell id rides in
-- targets[1].actions[1].param.
local function action_id(act)
    if act.category == 7 or act.category == 8 then
        local t = act.targets and act.targets[1]
        local a = t and t.actions and t.actions[1]
        if a and a.param then return a.param end
    end
    return act.param
end

local function action_name(act)
    local id = action_id(act)
    local name
    if act.category == 3 or act.category == 7 then
        if packet_is_ja(act) then
            -- Damaging JA in WS clothing: param is a job
            -- ability id (Jump 66, not Gale Axe).
            name = entry_name(res_lookup(res.job_abilities, id))
                or entry_name(res_lookup(res.weapon_skills, id))
                or entry_name(res_lookup(res.monster_abilities, id))
            return name or ('JA ' .. tostring(id))
        end
        name = entry_name(res_lookup(res.weapon_skills, id))
            or entry_name(res_lookup(res.monster_abilities, id))
            or entry_name(res_lookup(res.job_abilities, id))
        return name or ('WS ' .. tostring(id))
    elseif act.category == 4 or act.category == 8 then
        name = entry_name(res_lookup(res.spells, id))
            or entry_name(res_lookup(res.job_abilities, id))
        return name or ('spell ' .. tostring(id))
    elseif act.category == 11 or act.category == 13 then
        name = entry_name(res_lookup(res.monster_abilities, id))
            or entry_name(res_lookup(res.weapon_skills, id))
            or entry_name(res_lookup(res.job_abilities, id))
        return name or ('TP move ' .. tostring(id))
    elseif act.category == 6 or act.category == 14 or act.category == 15 then
        name = entry_name(res_lookup(res.job_abilities, id))
            or entry_name(res_lookup(res.weapon_skills, id))
        return name or ('JA ' .. tostring(id))
    end
    return 'action ' .. tostring(id)
end

-- Fallback names from action_name when resources has no entry
-- ('WS 0', 'spell 123', ...). ID 0 on a readying/cast-start packet
-- is an interrupted or death-cancelled action, not a real move.
local function unresolved_name(name)
    return name and (name:match('^WS %d+$') or name:match('^spell %d+$')
        or name:match('^TP move %d+$') or name:match('^JA %d+$')
        or name:match('^action %d+$')) ~= nil
end

local SC_NAMES = {'Light','Darkness','Gravitation',
    'Fragmentation','Distortion','Fusion','Compression',
    'Liquefaction','Induration','Reverberation','Transfixion',
    'Scission','Detonation','Impaction'}
local function skillchain_name(m)
    if m and m >= 288 and m <= 301 then
        return SC_NAMES[m - 287] end
    if m and m >= 385 and m <= 397 then
        return SC_NAMES[m - 384] end
    if m == 302 or m == 398 then
        return 'Cosmic Elucidation' end
    if m == 732 then return 'Universal Enlightenment' end
    if m == 767 or m == 769 then return 'Radiance' end
    if m == 768 or m == 770 then return 'Umbra' end
    return 'Skillchain'
end
-- v1.10.8: the same skillchain add-effect rides every
-- participant's action packet (closer's WS AND the wyvern
-- breath that opened it, same target/amount/message, ~1s
-- apart - Darksyn/Rygor AATT Dec 26). Credit it once.
local recent_sc = {}
local function sc_is_duplicate(target_id, amt, msg)
    local now = os.clock()
    for i = #recent_sc, 1, -1 do
        if now - recent_sc[i].at > 10 then
            table.remove(recent_sc, i) end
    end
    for _, r in ipairs(recent_sc) do
        -- Fight-scoped: same SC in a later fight is not a dup.
        -- An entry recorded on the pull (fight not yet started)
        -- adopts into the fight it started.
        if r.target == target_id and r.amt == amt
           and r.msg == msg and now - r.at <= 3
           and (r.fight == F or (not r.active and F.active)) then
            return true, r
        end
    end
    local entry = {target = target_id, amt = amt, msg = msg,
        at = now, fight = F, active = F.active,
        ws_attached = false, self_attached = false}
    recent_sc[#recent_sc + 1] = entry
    return false, entry
end
-- Same ride-along problem for additional-effect and spike
-- (counter/Reprisal/Retaliation) damage: one proc can appear on
-- more than one participant's packet (owner + pet), same
-- target/amount/message, near-simultaneously. Credit once.
-- Window is shorter than SC's 3s and same-packet multi-swing
-- procs (one actor, several actions in one packet - enspell on
-- every swing of a multi-attack round) are legit repeats, not
-- duplicates. Spike key target = the enemy taking spike damage.
local recent_proc = {}
local proc_packet_seq = 0
local function proc_is_duplicate(kind, target_id, amt, msg,
                                 actor_id)
    local now = os.clock()
    for i = #recent_proc, 1, -1 do
        if now - recent_proc[i].at > 10 then
            table.remove(recent_proc, i) end
    end
    for _, r in ipairs(recent_proc) do
        if r.kind == kind and r.target == target_id
           and r.amt == amt and r.msg == msg
           and now - r.at <= 1.0
           and (r.fight == F
                or (not r.active and F.active)) then
            if r.packet == proc_packet_seq
               and r.actor == actor_id then
                return false -- multi-swing proc, same packet
            end
            return true
        end
    end
    recent_proc[#recent_proc + 1] = {kind = kind,
        target = target_id, amt = amt, msg = msg,
        actor = actor_id, packet = proc_packet_seq, at = now,
        fight = F, active = F.active}
    return false
end
is_skillchain_msg = function(m)
    -- 302 Cosmic Elucidation, 398, 732 Universal Enlightenment
    -- were missing before v1.10 (Parse table check).
    return m and ((m >= 288 and m <= 302) or (m >= 385 and m <= 398)
        or m == 732 or (m >= 767 and m <= 770))
end

party_cache.on_action = function(act)
    if not act or not act.targets then return end
    proc_packet_seq = proc_packet_seq + 1
    local me = windower.ffxi.get_player()
    if not me then return end
    local actor_is_me = act.actor_id == me.id
    local actor_is_npc = is_npc(act.actor_id)
    local ids = friendly_ids()
    local actor_friendly = is_friendly(act.actor_id, ids)
    local name = action_name(act)
    local act_is_ja = packet_is_ja(act)
    local function any_target_friendly()
        for _, t in ipairs(act.targets) do
            if is_friendly(t.id, ids) then return true end
        end
        return false
    end

    if actor_is_me and act.category == 7 then
        -- WS readying: TP not spent yet, capture pre-fire TP.
        tp_cache = (me.vitals and me.vitals.tp) or 0
        tp_cache_at = os.time()
        return
    end
    -- Enemy starts casting: log it, coach can call silence/stun.
    if act.category == 8 and actor_is_npc then
        local aid = action_id(act)
        if not aid or aid == 0 then return end -- interrupted cast
        -- v1.13.5: a cast at nobody friendly (boss self-buffing
        -- Protect pre-pull) must not START a fight; credit_involved
        -- treats any unclaimed mob as a pull while idle, which made
        -- 1s phantom fights. Tracked/claimed mobs still count.
        if not any_target_friendly()
           and not mob_involved(act.actor_id, ids) then
            return -- not our fight (yet)
        end
        local disp_name = unresolved_name(name) and 'a spell' or name
        touch_combat(act.actor_id)
        log_event(mob_name(act.actor_id) .. ' starts casting ' .. disp_name)
        mechanic_event(mob_name(act.actor_id), 'starts casting ' .. disp_name, 0)
        if not DISPEL_WORTHY[name:lower()]
           and self_can(SILENCE_JOBS) then
            live_alert('silence:' .. name, 'SILENCE? ' ..
                mob_name(act.actor_id) .. ' casting ' .. disp_name, 12)
        end
        if aoe_mod then
            local t0 = act.targets and act.targets[1]
            aoe_mod.on_enemy_action(name, 8, act.actor_id,
                t0 and t0.id or nil)
        end
        return
    end
    if act.category == 7 and actor_is_npc then
        local aid = action_id(act)
        if not aid or aid == 0 then return end -- interrupted/death-cancelled
        if not any_target_friendly()
           and not mob_involved(act.actor_id, ids) then
            return -- not our fight (yet); see cast note above
        end
        local disp_name = unresolved_name(name) and 'a TP move' or name
        touch_combat(act.actor_id)
        log_event(mob_name(act.actor_id) .. ' readies ' .. disp_name)
        mechanic_event(mob_name(act.actor_id), 'readies ' .. disp_name, 0)
        if self_can(STUN_JOBS) then
            live_alert('stun:' .. name, 'STUN? ' ..
                mob_name(act.actor_id) .. ' readies ' ..
                disp_name, 10)
        end
        if aoe_mod then
            local t0 = act.targets and act.targets[1]
            aoe_mod.on_enemy_action(name, 7, act.actor_id,
                t0 and t0.id or nil)
        end
        return
    end

    -- One WS row per use, not per target hit: an AoE WS packet
    -- loops targets, and counting each as a WS (with TP already
    -- spent on the later ones) wrecked count/avg TP.
    local ws_packet_row, ep_ws_packet_row = nil, nil
    local ws_all_row, ep_ws_all_row, ws_event_row = nil, nil, nil
    local coach_counted = {} -- dispel/silence/stun once per packet
    for _, t in ipairs(act.targets) do
        local target_is_me = t.id == me.id
        -- Involvement for THIS target pair, decided before any
        -- touch_combat tracks the mob (which would make every
        -- mob "involved" after the fact).
        local enemy_id = actor_friendly and t.id
            or (actor_is_npc and act.actor_id or nil)
        local involved = enemy_id ~= nil
            and credit_involved(enemy_id, ids,
                actor_is_npc and is_friendly(t.id, ids))
            or false
        local skip_action = (actor_friendly and is_enemy(t.id)
                and not involved)
            or (actor_is_npc and is_friendly(t.id, ids)
                and not involved)
        -- v1.3.6 hate fallbacks: target_index is often 0 even on
        -- aggro'd mobs, so remember who each mob last acted on
        -- (its victim) and who last acted on it (last attacker).
        if actor_is_npc and is_friendly(t.id, ids)
           and involved then
            F.hate_obs[act.actor_id] = F.hate_obs[act.actor_id] or {}
            local o = F.hate_obs[act.actor_id]
            o.victim_id, o.victim_at = t.id, os.time()
            F.last_enemy_id, F.last_enemy_at = act.actor_id, os.time()
        elseif actor_friendly and is_enemy(t.id)
               and involved then
            F.hate_obs[t.id] = F.hate_obs[t.id] or {}
            local o = F.hate_obs[t.id]
            o.attacker_id, o.attacker_at = act.actor_id, os.time()
            F.last_enemy_id, F.last_enemy_at = t.id, os.time()
        end
        if act.category == 1 and actor_friendly
           and is_enemy(t.id) and involved then
            if not F.active then touch_combat(t.id) end
            parse_multi(act.actor_id, t.actions)
        end
        for _, a in ipairs(t.actions or {}) do
          if not skip_action then
            local dmg = a.param or 0
            local sc_dup, sc_entry = false, nil
            local sc_credit_id = act.actor_id
            if involved and actor_friendly and is_enemy(t.id)
               and a.has_add_effect
               and is_skillchain_msg(a.add_effect_message)
               and (a.add_effect_param or 0) > 0 then
                sc_dup, sc_entry = sc_is_duplicate(t.id,
                    a.add_effect_param, a.add_effect_message)
                sc_credit_id = pet_owner(act.actor_id)
                    or act.actor_id
            end
            -- Add-effect/spike: dedupe ride-alongs, pet procs
            -- credit the owner like skillchains do.
            local add_dup = false
            local add_credit_id = pet_owner(act.actor_id)
                or act.actor_id
            if involved and actor_friendly and is_enemy(t.id)
               and a.has_add_effect
               and PARSE_MSG.add_effect[a.add_effect_message]
               and (a.add_effect_param or 0) > 0 then
                add_dup = proc_is_duplicate('add', t.id,
                    a.add_effect_param, a.add_effect_message,
                    act.actor_id)
            end
            local spike_dup = false
            local spike_credit_id = pet_owner(t.id) or t.id
            if involved and actor_is_npc
               and is_friendly(t.id, ids)
               and a.has_spike_effect
               and (a.spike_effect_param or 0) > 0 then
                spike_dup = proc_is_duplicate('spike',
                    act.actor_id, a.spike_effect_param,
                    a.spike_effect_message, act.actor_id)
            end
            if involved and ((actor_friendly and is_enemy(t.id))
               or (actor_is_npc and is_friendly(t.id, ids))) then
                if not F.active then
                    touch_combat(actor_friendly and t.id
                        or act.actor_id)
                end
                parse_action(act, t, a, name, actor_friendly,
                    actor_is_npc, ids, {involved = involved,
                        sc_dup = sc_dup,
                        sc_credit_id = sc_credit_id,
                        add_dup = add_dup,
                        add_credit_id = add_credit_id,
                        spike_dup = spike_dup,
                        spike_credit_id = spike_credit_id})
                -- Additional-effect and spike (counter/Reprisal/
                -- Retaliation) damage is the friendly's own
                -- damage: credit personal dealt. Skillchains
                -- are separate (v1.12.8, see note_sc).
                if actor_friendly and not add_dup
                   and a.has_add_effect
                   and PARSE_MSG.add_effect[a.add_effect_message]
                   and (a.add_effect_param or 0) > 0 then
                    party_add(add_credit_id, 'dealt',
                        a.add_effect_param)
                    if add_credit_id == me.id then
                        F.dealt = F.dealt + a.add_effect_param
                        add_to(F.by_dealt, 'Add. effect',
                            a.add_effect_param)
                    end
                end
                if actor_is_npc and not spike_dup
                   and is_friendly(t.id, ids)
                   and a.has_spike_effect
                   and (a.spike_effect_param or 0) > 0 then
                    party_add(spike_credit_id, 'dealt',
                        a.spike_effect_param)
                    if spike_credit_id == me.id then
                        F.dealt = F.dealt + a.spike_effect_param
                        add_to(F.by_dealt, 'Spike/counter',
                            a.spike_effect_param)
                    end
                end
            end
            -- v1.4 graph capture (own fights only).
            if dmg > 0 and actor_friendly and is_enemy(t.id)
               and involved then
                if not F.active then touch_combat(t.id) end
                ep_track(t.id)
                party_add(act.actor_id, 'dealt', dmg)
                if act.category == 4 then
                    party_cache.note_dot(act.actor_id, t.id, name, dmg)
                end
            elseif dmg > 0 and actor_is_npc
                   and is_friendly(t.id, ids)
                   and involved then
                if not F.active then touch_combat(act.actor_id) end
                ep_track(act.actor_id)
                party_add(t.id, 'taken', dmg)
                recap_note(t.id, 'taken', name .. ' from ' ..
                    mob_name(act.actor_id), dmg)
            end
            if act.category == 4 and actor_friendly
               and is_enemy(t.id) and involved and F.active
               and PARSE_MSG.enf_land[a.message] then
                if not F.active then touch_combat(t.id) end
                party_cache.note_dot(act.actor_id, t.id, name, dmg)
            end
            if act.category == 3 and actor_friendly and is_enemy(t.id)
               and involved and F.active then
                if act_is_ja then
                    graph_event('ja', mob_name(act.actor_id),
                        name, dmg)
                else
                    -- v1.10.8: track EVERY friendly's WS, not
                    -- just the recording character's - the WS
                    -- tab was empty on the other client's
                    -- upload (Palisia copy of Darksyn's AATT).
                    -- TP is only observable for yourself.
                    local sc_amt = 0
                    if a.has_add_effect
                       and is_skillchain_msg(
                           a.add_effect_message)
                       and (a.add_effect_param or 0) > 0
                       and sc_entry
                       and not sc_entry.ws_attached then
                        -- also on the duplicate WS packet when
                        -- the breath landed first: chain shows
                        -- on the closing WS row, credited once
                        sc_amt = a.add_effect_param
                        sc_entry.ws_attached = true
                    end
                    local miss = WS_MISS[a.message] and true
                        or false
                    if ws_all_row then
                        ws_all_row.dmg = ws_all_row.dmg + dmg
                        ws_all_row.sc = ws_all_row.sc + sc_amt
                        if not miss then
                            ws_all_row.miss = false end
                        if ws_event_row then
                            ws_event_row.amt = ws_all_row.dmg
                        end
                        if ep_ws_all_row then
                            ep_ws_all_row.dmg =
                                ep_ws_all_row.dmg + dmg
                            ep_ws_all_row.sc =
                                ep_ws_all_row.sc + sc_amt
                            if not miss then
                                ep_ws_all_row.miss = false
                            end
                        end
                    else
                        local who = mob_name(act.actor_id)
                        local at = math.max(0,
                            os.time() - F.start)
                        local interval = nil
                        for i = #F.ws_all, 1, -1 do
                            if F.ws_all[i].who == who then
                                interval = at
                                    - F.ws_all[i].at
                                break
                            end
                        end
                        ws_all_row = {who = who, name = name,
                            dmg = dmg, sc = sc_amt, tp = 0,
                            miss = miss, at = at,
                            interval = interval}
                        F.ws_all[#F.ws_all + 1] = ws_all_row
                        F.ws_all_count = (F.ws_all_count or 0) + 1
                        trim_tail(F.ws_all, 1000)
                        ws_event_row = graph_event('ws', who,
                            name, dmg)
                        if EP then
                            EP.ws_all = EP.ws_all or {}
                            local ep_at = math.max(0,
                                os.time() - EP.start)
                            local ep_int = nil
                            for i = #EP.ws_all, 1, -1 do
                                if EP.ws_all[i].who == who then
                                    ep_int = ep_at
                                        - EP.ws_all[i].at
                                    break
                                end
                            end
                            ep_ws_all_row = {who = who,
                                name = name, dmg = dmg,
                                sc = sc_amt, tp = 0,
                                miss = miss, at = ep_at,
                                interval = ep_int}
                            EP.ws_all[#EP.ws_all + 1] =
                                ep_ws_all_row
                            EP.ws_all_count =
                                (EP.ws_all_count or 0) + 1
                            trim_tail(EP.ws_all, 1000)
                            EP.graph_events =
                                EP.graph_events or {}
                            EP.graph_events[
                                #EP.graph_events + 1] = {
                                at = ep_at, kind = 'ws',
                                who = who, detail = name,
                                amt = dmg, tp = 0}
                            trim_tail(EP.graph_events, 300)
                        end
                    end
                end
            end
            -- Coach counters are PARTY-wide: anyone dispelling /
            -- silencing / stunning counts, not just you (Addle
            -- counts as silence). Once per packet, involved mob.
            if act.category == 4 and actor_friendly and F.active
               and involved and is_enemy(t.id) then
                local ln3 = name:lower()
                if ln3:find('dispel') or ln3:find('finale') then
                    graph_event('dispel', mob_name(act.actor_id), name, 0)
                    if not coach_counted.dispel then
                        coach_counted.dispel = true
                        F.dispels = F.dispels + 1
                    end
                elseif ln3:find('silence') or ln3:find('addle') then
                    graph_event('silence', mob_name(act.actor_id), name, 0)
                    if not coach_counted.silence then
                        coach_counted.silence = true
                        F.silences = F.silences + 1
                    end
                elseif ln3:find('stun') then
                    graph_event('stun', mob_name(act.actor_id), name, 0)
                    if not coach_counted.stun then
                        coach_counted.stun = true
                        F.stuns = F.stuns + 1
                    end
                end
            end
            if actor_friendly and F.active and involved
               and is_enemy(t.id)
               and (act.category == 6 or act.category == 14
                    or act.category == 15
                    or (act.category == 3 and act_is_ja)
                    or act.category == 3) then
                local ln4 = name:lower()
                if (ln4:find('stun') or ln4:find('weapon bash')
                    or ln4:find('shield bash')
                    or ln4:find('flat blade')
                    or ln4:find('head butt'))
                   and not coach_counted.stun then
                    coach_counted.stun = true
                    F.stuns = F.stuns + 1
                end
            end
            if dmg > 0 and actor_is_npc and is_friendly(t.id, ids)
               and involved and F.active and dmg >= 800 then
                graph_event('spike', mob_name(t.id),
                    name .. ' from ' .. mob_name(act.actor_id), dmg)
            end
            if a.has_add_effect and not sc_dup
               and is_skillchain_msg(a.add_effect_message)
               and (a.add_effect_param or 0) > 0
               and actor_friendly and is_enemy(t.id)
               and involved then
                if not F.active then touch_combat(t.id) end
                -- v1.12.8: no party_add 'dealt' here - SC is
                -- not the closer's personal damage.
                note_sc(sc_credit_id, a.add_effect_param,
                    skillchain_name(a.add_effect_message)
                    .. ' (' .. name .. ')')
                if sc_credit_id == me.id then
                    F.skillchains = F.skillchains + 1
                    F.sc_damage = F.sc_damage + a.add_effect_param
                    -- F.dealt stays personal: no SC add.
                    -- category 3 attaches in the WS branch below,
                    -- after the current WS row exists
                    if actor_is_me
                        and (act.category == 1 or act.category == 2)
                        and F.ws[#F.ws] then
                        F.ws[#F.ws].sc = (F.ws[#F.ws].sc or 0)
                            + a.add_effect_param
                        if EP and EP.ws and EP.ws[#EP.ws] then
                            EP.ws[#EP.ws].sc =
                                (EP.ws[#EP.ws].sc or 0)
                                + a.add_effect_param
                        end
                    end
                    log_event('skillchain ' .. a.add_effect_param)
                end
            end

            if actor_is_me and (act.category == 1 or act.category == 2) then
                touch_combat(t.id)
                local hit = a.reaction == 8 or dmg > 0 or a.has_add_effect
                if act.category == 1 then
                    if hit then F.melee_hit = F.melee_hit + 1
                    else F.melee_miss = F.melee_miss + 1 end
                else
                    if hit then F.ranged_hit = F.ranged_hit + 1
                    else F.ranged_miss = F.ranged_miss + 1 end
                end
                if dmg > 0 then
                    F.dealt = F.dealt + dmg
                    add_to(F.by_dealt, act.category == 1 and
                        'Melee' or 'Ranged', dmg)
                end

            elseif actor_is_me and act.category == 3
                    and not act_is_ja then
                touch_combat(t.id)
                local miss = WS_MISS[a.message] and true or false
                if ws_packet_row then
                    -- Same WS, another target: fold damage/SC
                    -- into the one row; TP counted once.
                    ws_packet_row.dmg = ws_packet_row.dmg + dmg
                    if not miss then ws_packet_row.miss = false end
                    if ep_ws_packet_row then
                        ep_ws_packet_row.dmg =
                            ep_ws_packet_row.dmg + dmg
                        if not miss then
                            ep_ws_packet_row.miss = false
                        end
                    end
                else
                    local now_tp = (me.vitals and me.vitals.tp) or 0
                    local tp = now_tp
                    if tp_cache >= 1000
                       and os.time() - tp_cache_at <= 5
                       and tp_cache > tp then
                        tp = tp_cache
                    end
                    tp_cache, tp_cache_at = 0, 0
                    local ws_at = math.max(0, os.time() - F.start)
                    ws_packet_row = {name = name, dmg = dmg,
                        miss = miss, tp = tp, at = ws_at, sc = 0,
                        interval = F.last_ws_at
                            and (ws_at - F.last_ws_at) or nil}
                    F.ws[#F.ws + 1] = ws_packet_row
                    F.ws_count = (F.ws_count or 0) + 1
                    trim_tail(F.ws, 500)
                    F.last_ws_at = ws_at
                    F.ws_tp_sum = F.ws_tp_sum + tp
                    if miss then F.ws_miss = F.ws_miss + 1 end
                    if EP then
                        -- Mirror into the EP session aggregate
                        -- (session-relative time/interval), or
                        -- session WS efficiency exports empty.
                        EP.ws = EP.ws or {}
                        local ep_at = math.max(0,
                            os.time() - EP.start)
                        ep_ws_packet_row = {name = name,
                            dmg = dmg, miss = miss, tp = tp,
                            at = ep_at, sc = 0,
                            interval = EP.last_ws_at
                                and (ep_at - EP.last_ws_at) or nil}
                        EP.ws[#EP.ws + 1] = ep_ws_packet_row
                        EP.ws_count = (EP.ws_count or 0) + 1
                        trim_tail(EP.ws, 500)
                        EP.last_ws_at = ep_at
                        EP.ws_tp_sum = (EP.ws_tp_sum or 0) + tp
                        if miss then
                            EP.ws_miss = (EP.ws_miss or 0) + 1
                        end
                    end
                    if ws_all_row then ws_all_row.tp = tp end
                    if ws_event_row then
                        ws_event_row.tp = tp end
                    if ep_ws_all_row then
                        ep_ws_all_row.tp = tp end
                    log_event(string.format(
                        'WS %s %s on %s (TP %d)', name,
                        miss and 'MISS' or tostring(dmg),
                        mob_name(t.id), tp))
                end
                if dmg > 0 then
                    F.dealt = F.dealt + dmg
                    add_to(F.by_dealt, name, dmg)
                end
                if a.has_add_effect and sc_entry
                    and not sc_entry.self_attached
                    and is_skillchain_msg(a.add_effect_message)
                    and (a.add_effect_param or 0) > 0 then
                    sc_entry.self_attached = true
                    ws_packet_row.sc = (ws_packet_row.sc or 0)
                        + a.add_effect_param
                    if ep_ws_packet_row then
                        ep_ws_packet_row.sc =
                            (ep_ws_packet_row.sc or 0)
                            + a.add_effect_param
                    end
                end

            elseif actor_is_me and act.category == 4 then
                local spell = res_lookup(res.spells, act.param)
                local lname = name:lower()
                if lname:find('cure') or lname:find('curaga') then
                    F.cures_cast = F.cures_cast + 1
                end
                if is_npc(t.id) then
                    touch_combat(t.id)
                    if dmg > 0 and not ENFEEBLE_LAND[a.message] then
                        F.dealt = F.dealt + dmg
                        add_to(F.by_dealt, name, dmg)
                        log_event(string.format('%s %d on %s',
                            name, dmg, mob_name(t.id)))
                    elseif RESIST_MSG[a.message] then
                        F.debuff_resisted = F.debuff_resisted + 1
                        log_event(name .. ' resisted by ' ..
                            mob_name(t.id))
                    elseif spell and spell.status and spell.status > 0 then
                        log_event(name .. ' lands on ' .. mob_name(t.id))
                    end
                end

            elseif actor_is_me and (act.category == 6
                    or act.category == 14 or act.category == 15
                    or (act.category == 3 and act_is_ja)) then
                -- Damaging JAs (jumps etc.) land here, not in
                -- WS efficiency: no TP spent, no WS row.
                if is_enemy(t.id) then touch_combat(t.id) end
                if dmg > 0 and is_enemy(t.id)
                   and PARSE_MSG.ja_hit[a.message] then
                    F.dealt = F.dealt + dmg
                    add_to(F.by_dealt, name, dmg)
                end
                if F.active then log_event('JA ' .. name) end

            elseif actor_friendly and not actor_is_me
                    and is_enemy(t.id) then
                -- Party / trust / pet damage: our fight, their
                -- damage is not counted as mine.
                touch_combat(t.id)

            elseif actor_is_npc and target_is_me then
                touch_combat(act.actor_id)
                local src
                if act.category == 11 or act.category == 13 then
                    src = name
                    add_to(F.enemy_moves, name, math.max(dmg, 0))
                    log_event(string.format('%s uses %s: %d',
                        mob_name(act.actor_id), name, dmg))
                    mechanic_event(mob_name(act.actor_id),
                        'uses ' .. name, dmg)
                elseif act.category == 4 then
                    src = name
                    add_to(F.enemy_spells, name, math.max(dmg, 0))
                    log_event(string.format('%s casts %s: %d',
                        mob_name(act.actor_id), name, dmg))
                    mechanic_event(mob_name(act.actor_id),
                        'casts ' .. name, dmg)
                elseif act.category == 1 or act.category == 2 then
                    src = mob_name(act.actor_id) .. ' melee'
                else
                    src = name
                end
                if dmg > 0 then
                    F.taken = F.taken + dmg
                    add_to(F.by_taken, src, dmg)
                    if dmg > F.max_hit_taken then
                        F.max_hit_taken = dmg
                        F.max_hit_name = src
                    end
                    local max_hp = me.vitals and me.vitals.max_hp or 0
                    if max_hp > 0 and dmg >= max_hp * 0.20 then
                        live_alert('dt-spike', string.format(
                            is_tanking(F, math.max(1,
                                os.time() - F.start))
                            and 'DT! %s hit %d (%.0f%% HP) - ' ..
                                'tanking it, DT set / healer check'
                            or 'DT! %s hit %d (%.0f%% HP) - ' ..
                                'hybrid/DT set',
                            src, dmg, dmg * 100 / max_hp), 20)
                    end
                end

            elseif actor_is_npc and act.category == 4
                    and t.id == act.actor_id
                    and mob_involved(act.actor_id, ids) then
                -- Our enemy buffing itself.
                touch_combat(act.actor_id)
                if DISPEL_WORTHY[name:lower()] then
                    F.enemy_buff_casts = F.enemy_buff_casts + 1
                    F.enemy_buff_names[name] = true
                    log_event(mob_name(act.actor_id) ..
                        ' buffs itself: ' .. name)
                    mechanic_event(mob_name(act.actor_id),
                        'buffs itself: ' .. name, 0)
                    live_alert('dispel:' .. name, 'DISPEL ' ..
                        mob_name(act.actor_id) .. ': ' .. name ..
                        ' is up', 20)
                end

            elseif actor_is_npc and (act.category == 11
                    or act.category == 13)
                    and (is_friendly(t.id, ids)
                         or mob_involved(act.actor_id, ids)) then
                touch_combat(act.actor_id)
                add_to(F.enemy_moves, name, 0)
                log_event(mob_name(act.actor_id) .. ' uses ' .. name)
                mechanic_event(mob_name(act.actor_id),
                    'uses ' .. name, dmg)

            elseif actor_is_npc and act.category == 4
                    and is_friendly(t.id, ids) then
                -- Our enemy casting on party/trust (not me).
                touch_combat(act.actor_id)
                add_to(F.enemy_spells, name, 0)
                log_event(mob_name(act.actor_id) .. ' casts ' ..
                    name .. ' on ' .. mob_name(t.id))
                mechanic_event(mob_name(act.actor_id),
                    'casts ' .. name .. ' on ' .. mob_name(t.id), dmg)
            end

            if is_friendly(t.id, ids) and not target_is_me
               and act.category == 4 and actor_friendly and dmg > 0
               and F.active then
                local ln2 = name:lower()
                if ln2:find('cure') or ln2:find('curaga')
                   or ln2:find('waltz') then
                    party_add(act.actor_id, 'healed', dmg)
                    recap_note(t.id, 'healed', name .. ' from ' ..
                        mob_name(act.actor_id), dmg)
                end
            end
            -- Healing received (any caster, message-based is messy;
            -- cure spells targeting you with a positive param count).
            if target_is_me and act.category == 4 and actor_friendly
               and dmg > 0 then
                local lname = name:lower()
                if lname:find('cure') or lname:find('curaga')
                   or lname:find('waltz') then
                    if F.active then F.healed = F.healed + dmg end
                    party_add(act.actor_id, 'healed', dmg)
                    recap_note(t.id, 'healed', name .. ' from ' ..
                        mob_name(act.actor_id), dmg)
                    recap_note(t.id, 'healed', name .. ' from ' ..
                        mob_name(act.actor_id), dmg)
                end
            end
          end -- not skip_action
        end
    end
end
windower.register_event('action', function(act)
    local ok, err = pcall(party_cache.on_action, act)
    if not ok then party_cache.guard_error(err) end
end)

windower.register_event('action message',
    function(actor_id, target_id, actor_index, target_index,
             message_id, param_1)
        local me = windower.ffxi.get_player()
        if DEATH_MSG[message_id] then
            local who = mob_name(target_id)
            local is_me = me and target_id == me.id
            local ids = friendly_ids()
            local involved = is_me
                or (EP and EP.tracked[target_id] ~= nil)
                or (F.active and F.mobs and F.mobs[target_id])
                or (is_friendly(target_id, ids)
                    and (F.active or EP
                         or credit_involved(actor_id, ids, true)))
                or (is_friendly(actor_id, ids)
                    and credit_involved(target_id, ids, false))
                or (F.active and is_enemy(actor_id)
                    and F.mobs and F.mobs[actor_id])
            if involved then
                if is_enemy(actor_id)
                   and (is_me or is_friendly(target_id, ids)) then
                    touch_combat(actor_id)
                elseif is_enemy(target_id) then
                    touch_combat(target_id)
                elseif F.active then
                    F.last_combat = os.time()
                    F.last_action = os.time()
                end
                if is_friendly(target_id, ids) then
                    local pe = party_entry(target_id)
                    pe.deaths = pe.deaths + 1
                    if EP then
                        local ee = EP.party[target_id]
                        if ee then ee.deaths = ee.deaths + 1 end
                        EP.deaths[#EP.deaths + 1] = {
                            name = who, at = stamp(),
                            cause = 'killed by ' ..
                                mob_name(actor_id),
                            recap = death_recap(target_id,
                                EP.recent,
                                math.max(0, os.time() - EP.start))}
                    end
                end
                if EP and not is_friendly(target_id, ids)
                   and (EP.tracked[target_id]
                        or is_enemy(target_id)) then
                    -- Fallback only: HP poll usually counted it;
                    -- ep_count_kill dedupes. Tracked name survives
                    -- the entity despawning before this message.
                    local tname = EP.tracked[target_id]
                        and EP.tracked[target_id].name
                    ep_count_kill(target_id, tname or who,
                        'killed by ' .. mob_name(actor_id))
                end
                F.deaths[#F.deaths + 1] = {
                    name = who, me = is_me and true or false,
                    at = stamp(),
                    cause = 'killed by ' .. mob_name(actor_id),
                    recap = is_friendly(target_id, ids)
                        and death_recap(target_id, F.recent,
                            math.max(0, os.time() - F.start))
                        or nil}
                trim_tail(F.deaths, 100)
                log_event(who .. ' dies')
                graph_event('death', who, 'killed by ' .. mob_name(actor_id), 0)
                F.last_action = os.time() -- death = last action
                if F.target_id and target_id == F.target_id then
                    -- Give adds a few seconds before closing.
                    -- (last_combat is the close timer only;
                    -- ended stamps from last_action.)
                    F.last_combat = os.time() - 10
                end
            end
        end
        if WEAR_MSG[message_id] and param_1 and param_1 > 0
           and me and target_id == me.id and F.active then
            local wname = buff_name(param_1)
            log_event(wname .. ' wears off you')
            if KEY_BUFF[wname:lower()] then
                live_alert('wore:' .. wname,
                    'BUFF WORE: ' .. wname .. ' - reapply', 30)
            end
        end
    end)

-- EP gain lines: "<name> gains 504 exemplar points." plus the
-- campaign bonus line; both are real EP, so both count. Only
-- your own gains (party members' lines name them, not you).
windower.register_event('incoming text', function(original)
    if not original then return end
    local line = original:gsub('\30.', ''):gsub('\31.', '')
    -- HTMB/Ambuscade difficulty auto-detect from the exact
    -- system lines the game prints on entry (verified wording;
    -- anchored so player chat quoting the phrase cannot tag a
    -- fight). An optional leading timestamp is allowed.
    --   "Current difficulty level: Very difficult."
    --   "Entering <star>A Stygian Pact: Very Easy." (WoE HTBF)
    local stripped = line:gsub('^%[%d+:%d%d:%d%d%]%s*', '')
        :gsub('^%d+:%d%d:%d%d%s+', '')
    local diff_text = stripped:match(
        '^Current difficulty level: (.+)%.%s*$')
    if diff_text and DIFF_BY_CHAT[diff_text] then
        pending_woe_difficulty = nil
        apply_detected_difficulty(DIFF_BY_CHAT[diff_text],
            'entry message')
    else
        local entering = stripped:match('^Entering (.+)%.%s*$')
        if entering and (entering:byte(1) or 0) > 127 then
            local clean = entering:gsub('[^ -~]', '')
            local _, woe_diff = clean:match('^(.+):%s*(.+)$')
            local code = woe_diff and DIFF_BY_CHAT[woe_diff]
            -- 0x005C pre-entry packet overrides the chat text.
            if pending_woe_difficulty
                and os.time() - pending_woe_difficulty.at < 300 then
                code = pending_woe_difficulty.code
            end
            pending_woe_difficulty = nil
            if code then
                apply_detected_difficulty(code, 'entry message')
            end
        end
    end
    if not EP then return end
    local who, amt = line:match(
        '([%w]+) gains? ([%d,]+) exemplar points')
    if not amt then
        who, amt = line:match(
            '([%w]+) gains? ([%d,]+) BONUS exemplar points')
    end
    if not amt then return end
    local me = windower.ffxi.get_player()
    if who ~= 'You' and not (me and who == me.name) then return end
    EP.ep = EP.ep + (tonumber((amt:gsub(',', ''))) or 0)
end)

windower.register_event('gain buff', function(buff_id)
    local me = windower.ffxi.get_player()
    local name = buff_name(buff_id)
    if F.active and BAD_STATUS[name:lower()] then
        local e = F.debuffs_on_me[name] or {count = 0, secs = 0}
        e.count = e.count + 1
        F.debuffs_on_me[name] = e
        log_event(name .. ' lands on you')
        mechanic_event(mob_name(me and me.id), name .. ' lands', 0)
        if me then recap_note(me.id, 'debuff', name, 0) end
        live_alert('erase:' .. name,
            'ERASE/-na: ' .. name .. ' on you', 20)
    elseif F.active then
        log_event('buff gain: ' .. name)
    end
end)

windower.register_event('lose buff', function(buff_id)
    if F.active then
        local lname = buff_name(buff_id)
        log_event('buff lost: ' .. lname)
        if KEY_BUFF[lname:lower()] then
            live_alert('wore:' .. lname,
                'BUFF WORE: ' .. lname .. ' - reapply', 30)
        end
    end
end)

-- Buff uptime: self from get_player().buffs, party from the
-- 0x076 cache (get_party() has no buffs field). Dedupe by buff
-- NAME, not id: two Marches (different ids, same name) are one
-- uptime, not double. Clamp every buff's seconds to sample_secs
-- so uptime can never exceed 100%.
local function accum_buffs(store, buffs, dt, debuff_store, cap)
    if not buffs then return end
    local seen = {}
    for _, bid in pairs(buffs) do
        if type(bid) == 'number' and bid > 0 and bid ~= 255 then
            local name = buff_name(bid)
            if not seen[name] then
                seen[name] = true
                local target = (debuff_store
                    and BAD_STATUS[name:lower()])
                    and debuff_store or store
                target[name] = math.min(cap or math.huge,
                    (target[name] or 0) + dt)
            end
        end
    end
end
local function sample_party_buffs(party_buffs, dt, party_debuffs,
                                  cap)
    if not feature_on('partyuptime') then return end
    for _, m in ipairs(party_cache.refresh().members) do
        local entry = m.id and party_buff_cache[m.id]
        if m.name and entry then
            local set = {}
            for _, bid in ipairs(entry.buffs) do
                set[buff_name(bid)] = true
            end
            current_buffs[m.name] = set
            current_buffs[m.id] = set
            party_buffs[m.name] = party_buffs[m.name] or {}
            if party_debuffs then
                party_debuffs[m.name] =
                    party_debuffs[m.name] or {}
            end
            accum_buffs(party_buffs[m.name], entry.buffs,
                dt, party_debuffs
                    and party_debuffs[m.name], cap)
        end
    end
end
local function sample()
    local now = os.time()
    -- EP session buffs aggregate across chains, fight or not.
    if EP and now ~= EP.last_sample then
        local edt = EP.last_sample > 0 and
            math.min(now - EP.last_sample, 5) or 0
        EP.last_sample = now
        if edt > 0 then
            EP.sample_secs = EP.sample_secs + edt
            local me = windower.ffxi.get_player()
            if me then
                accum_buffs(EP.buff_secs, me.buffs, edt, nil,
                    EP.sample_secs)
            end
            sample_party_buffs(EP.party_buffs, edt,
                EP.party_debuffs, EP.sample_secs)
            capture_jobs(EP)
        end
    end
    if not F.active then return end
    if now == F.last_sample then return end
    local dt = F.last_sample > 0 and
        math.min(now - F.last_sample, 5) or 0
    F.last_sample = now
    if dt <= 0 then return end
    F.sample_secs = F.sample_secs + dt
    -- 60s + per-character stagger (0-19s): multibox clients
    -- must not serialize/write in the same second.
    local stagger = 0
    local cname = self_character_name()
    if cname then
        for i = 1, #cname do
            stagger = (stagger + cname:byte(i)) % 20
        end
    end
    if now - last_snapshot_at >= 60 + stagger then
        persist_fight_snapshot()
    end
    boss_hp_note(F.target_id)

    local me = windower.ffxi.get_player()
    if me then
        if me.buffs then
            local seen = {}
            for _, bid in pairs(me.buffs) do
                if type(bid) == 'number' and bid > 0 then
                    local name = buff_name(bid)
                    if not seen[name] then
                        seen[name] = true
                        F.buff_secs[name] = math.min(
                            F.sample_secs,
                            (F.buff_secs[name] or 0) + dt)
                        if BAD_STATUS[name:lower()] then
                            local e = F.debuffs_on_me[name] or
                                {count = 0, secs = 0}
                            e.secs = math.min(F.sample_secs,
                                e.secs + dt)
                            F.debuffs_on_me[name] = e
                        end
                    end
                end
            end
        end
        sample_party_buffs(F.party_buffs, dt, F.party_debuffs,
            F.sample_secs)
        capture_jobs(F)
        local hpp = me.vitals and me.vitals.hpp
        if hpp then
            if hpp < F.min_hpp then F.min_hpp = hpp end
            if hpp > 0 and hpp < 30 then
                F.low_hp_secs = F.low_hp_secs + dt
            end
            if hpp > 0 and hpp < 40 then
                live_alert('lowhp', string.format(
                    'LOW HP %d%% - DT set / cure / Panacea', hpp), 20)
            end
        end
        local tp = me.vitals and me.vitals.tp or 0
        if tp >= 3000 then
            F.tp_overcap_secs = F.tp_overcap_secs + dt
            F.tp_full_secs = F.tp_full_secs + dt
            if F.tp_full_secs >= 5 then
                live_alert('tpcap', 'TP 3000 - WS now', 30)
            end
        else
            F.tp_full_secs = 0
        end
    end

    -- Hate: who is the current mob actually looking at?
    -- v1.3.6: follow the CURRENT mob (engaged/target/last active),
    -- not the first mob of a long EP chain, and fall back when
    -- target_index is 0: last victim -> claim -> last attacker.
    do
        local function alive(id)
            local m = id and get_mob(id)
            return m and (m.hpp == nil or m.hpp > 0) and m or nil
        end
        local cur_id = engaged_target_id()
        if not alive(cur_id) then
            local ok, t = pcall(windower.ffxi.get_mob_by_target, 't')
            if ok and t and alive(t.id) and is_enemy(t.id)
               and mob_involved(t.id, friendly_ids()) then
                cur_id = t.id
            elseif F.last_enemy_id
                   and now - F.last_enemy_at <= 15
                   and alive(F.last_enemy_id) then
                cur_id = F.last_enemy_id
            elseif alive(F.target_id) then
                cur_id = F.target_id
            else
                cur_id = nil
                for id in pairs(F.mobs or {}) do
                    if alive(id) then cur_id = id break end
                end
            end
        end
        if cur_id then
            -- v1.13.9: hate follows the current mob, but the
            -- fight title does NOT. Overwriting target_id/name
            -- here renamed boss fights after whatever add/pet
            -- was engaged last. note_enemy still lets a known
            -- boss promote over an add title.
            F.mobs[cur_id] = os.time()
            note_enemy(F, cur_id)
            if F.hate_mob_id ~= cur_id then
                F.hate_holder, F.hate_src = nil, nil
            end
        end
        local mob = cur_id and alive(cur_id)
        if mob then
            local holder, src = nil, nil
            if mob.target_index and mob.target_index > 0 then
                holder = get_mob_by_index_safe(mob.target_index)
                if holder and holder.name then src = 'target' end
            end
            local obs = F.hate_obs[cur_id]
            if not holder and obs and obs.victim_id
               and now - (obs.victim_at or 0) <= 20 then
                holder = get_mob(obs.victim_id)
                if holder and holder.name then src = 'last hit' end
            end
            if not holder and mob.claim_id and mob.claim_id ~= 0 then
                holder = get_mob(mob.claim_id)
                if holder and holder.name then src = 'claim' end
            end
            if not holder and obs and obs.attacker_id
               and now - (obs.attacker_at or 0) <= 20 then
                holder = get_mob(obs.attacker_id)
                if holder and holder.name then src = 'last atk' end
            end
            if holder and holder.name then
                local reliable = (src == 'target' or src == 'last hit')
                if F.hate_mob_id == cur_id and F.hate_holder
                   and F.hate_holder ~= holder.name and reliable
                   and (F.hate_src == 'target'
                        or F.hate_src == 'last hit') then
                    F.hate_flips = F.hate_flips + 1
                    log_event('hate flips to ' .. holder.name)
                    mechanic_event(mob.name or 'mob',
                        'hate flips to ' .. holder.name, 0)
                end
                F.hate_mob_id = cur_id
                F.hate_holder = holder.name
                F.hate_src = src
                if reliable and me and holder.id == me.id then
                    F.hate_on_me_secs = F.hate_on_me_secs + dt
                    live_alert('hate', is_tanking(F,
                            math.max(1, now - F.start))
                        and 'HATE ON YOU - tanking it, DT set / ' ..
                            'hold enmity'
                        or 'HATE ON YOU - DT / dump hate ' ..
                            '(Super Jump, Decoy, Trick Attack)',
                        15)
                end
            end
        end
    end

    -- Auto-end after 15 quiet seconds.
    if F.last_combat > 0 and now - F.last_combat >= 15 then
        end_fight('quiet 15s')
    end
end

local function save_pos()
    local x, y = box:pos()
    if x and y then settings.pos.x, settings.pos.y = x, y end
    settings:save()
end

-- v1.1 intuitive panel: colored sections, live top recs, footer buttons.
-- v1.8.4 skins. 'xi' matches the melodiel/stats ffxi skin: dark navy
-- panel (FFXI windows are navy, not black), pale blue-white 2px frame,
-- serif font, navy gradient background picture. 'plain' is the
-- original Segoe UI / dark-green look. //vana skin xi|plain, saved.
local SKINS = {
    plain = {
        font = 'Segoe UI', size = 12, padding = 8,
        bg = {alpha = 170, red = 12, green = 16, blue = 10},
        border = nil, bg_image = nil,
        palette = {
            title='\\cs(255,210,120)', fight='\\cs(255,90,90)',
            done='\\cs(120,255,140)', idle='\\cs(150,180,255)',
            you='\\cs(120,255,170)', taken='\\cs(255,120,120)',
            hate='\\cs(255,190,90)', coach='\\cs(255,230,130)',
            dim='\\cs(170,170,170)', white='\\cs(255,255,255)',
            btn='\\cs(140,210,255)',
        },
    },
    xi = {
        font = 'Times New Roman', size = 12, padding = 8,
        bg = {alpha = 200, red = 22, green = 32, blue = 58},
        border = {200, 215, 235}, border_size = 2,
        bg_image = 'skins/backgrounds/ffxi.png',
        palette = {
            title='\\cs(255,255,255)', fight='\\cs(255,140,140)',
            done='\\cs(160,220,160)', idle='\\cs(170,200,240)',
            you='\\cs(160,220,160)', taken='\\cs(255,140,140)',
            hate='\\cs(230,200,130)', coach='\\cs(230,200,130)',
            dim='\\cs(150,160,180)', white='\\cs(255,255,255)',
            btn='\\cs(170,220,235)',
        },
    },
}
local C = SKINS.plain.palette
local skin_visuals = {bg_image = nil, edges = nil, last = '', lines = 0}
local function skin_file_exists(path)
    local ok, f = pcall(io.open, path, 'rb')
    if ok and f then f:close() return true end
    return false
end
local function skin_make_image(abs_path, color, alpha)
    if not images then return nil end
    local ok, img = pcall(images.new, {
        pos = {x = 0, y = 0}, size = {width = 1, height = 1},
        color = {alpha = alpha or 255,
                 red = color and color[1] or 255,
                 green = color and color[2] or 255,
                 blue = color and color[3] or 255},
        texture = {path = abs_path, fit = false},
        draggable = false, visible = false,
    })
    if not ok or not img then return nil end
    return img
end
local function skin_destroy_visuals()
    if skin_visuals.bg_image and images then
        pcall(images.destroy, skin_visuals.bg_image)
    end
    skin_visuals.bg_image = nil
    if skin_visuals.edges and images then
        for _, e in pairs(skin_visuals.edges) do
            pcall(images.destroy, e)
        end
    end
    skin_visuals.edges = nil
    skin_visuals.last = ''
end
-- (Re)build picture + frame for the active skin. Missing PNG / no
-- images lib = silent solid-navy fallback (same as melodiel v1.8.5);
-- the frame uses the shipped white1x1.png tinted pale blue-white.
local function skin_build_visuals(skin)
    skin_destroy_visuals()
    if not images then return end
    local base = windower.addon_path or ''
    if skin.bg_image and skin_file_exists(base .. skin.bg_image) then
        skin_visuals.bg_image = skin_make_image(
            base .. skin.bg_image, {255, 255, 255}, skin.bg.alpha)
    end
    if skin.border and skin_file_exists(base .. 'white1x1.png') then
        local edges, ok_all = {}, true
        for _, side in ipairs({'top', 'bottom', 'left', 'right'}) do
            local e = skin_make_image(base .. 'white1x1.png',
                                      skin.border, 255)
            if e then edges[side] = e else ok_all = false end
        end
        if ok_all then
            skin_visuals.edges = edges
        else
            for _, e in pairs(edges) do pcall(images.destroy, e) end
        end
    end
end
-- Glue picture + frame to the panel. All images render below all
-- text in Windower, so with a picture the texts bg goes transparent
-- (it stays as drag handle); without one the solid bg IS the panel.
local function skin_sync_visuals()
    local skin = SKINS[settings.skin] or SKINS.xi
    local vis = settings.visible and true or false
    local px, py = box:pos()
    if not px then return end
    local w, h = 430, math.max(1, skin_visuals.lines) *
        ((settings.font_size or 12) + 5)
    if box.extents then
        local ew, eh = box:extents()
        if ew and ew > 0 then w = ew end
        if eh and eh > 0 then h = eh end
    end
    local pad = settings.padding or 8
    w, h = w + pad * 2, h + pad * 2
    local key = table.concat({px, py, w, h, tostring(vis),
                              settings.skin or ''}, ':')
    if key == skin_visuals.last then return end
    skin_visuals.last = key
    pcall(function()
        box:bg_alpha(skin_visuals.bg_image and 0 or skin.bg.alpha)
    end)
    if skin_visuals.bg_image then
        pcall(function() skin_visuals.bg_image:pos(px, py) end)
        pcall(function() skin_visuals.bg_image:size(w, h) end)
        pcall(function() skin_visuals.bg_image:visible(vis) end)
    end
    if skin_visuals.edges then
        local bs = skin.border_size or 2
        local e = skin_visuals.edges
        pcall(function() e.top:pos(px - bs, py - bs) end)
        pcall(function() e.top:size(w + 2 * bs, bs) end)
        pcall(function() e.bottom:pos(px - bs, py + h) end)
        pcall(function() e.bottom:size(w + 2 * bs, bs) end)
        pcall(function() e.left:pos(px - bs, py) end)
        pcall(function() e.left:size(bs, h) end)
        pcall(function() e.right:pos(px + w, py) end)
        pcall(function() e.right:size(bs, h) end)
        for _, img in pairs(e) do
            pcall(function() img:visible(vis) end)
        end
    end
end
local function apply_skin(name)
    if not SKINS[name] then name = 'xi' end
    settings.skin = name
    local skin = SKINS[name]
    C = skin.palette
    settings.text = settings.text or {}
    settings.text.font = skin.font
    settings.text.size = settings.font_size or skin.size
    settings.bg = settings.bg or {}
    settings.bg.alpha = skin.bg.alpha
    settings.bg.red, settings.bg.green, settings.bg.blue =
        skin.bg.red, skin.bg.green, skin.bg.blue
    settings.padding = skin.padding
    pcall(function() box:font(skin.font) end)
    pcall(function() box:size(settings.font_size or skin.size) end)
    pcall(function() box:padding(skin.padding) end)
    pcall(function()
        box:bg_color(skin.bg.red, skin.bg.green, skin.bg.blue)
    end)
    pcall(function() box:bg_alpha(skin.bg.alpha) end)
    skin_build_visuals(skin)
    skin_visuals.last = ''
end
apply_skin(settings.skin)
local function trunc(t, n)
    t = tostring(t or '')
    if #t > n then return t:sub(1, n - 2) .. '..' end
    return t
end
-- Word-wrap to panel width, continuation lines indented.
-- Coach recs run ~110 chars: the old 2-line wrap truncated the
-- meaning off the end ("...and nobody in the party..").
-- Three lines at panel width holds every rec in full; only a
-- rec longer than that still truncates, on the last line.
local function wrap_text(t, n, max_lines)
    t = tostring(t or '')
    local lines, rest = {}, t
    while #rest > 0 and #lines < max_lines do
        local indent = #lines > 0 and '  ' or ''
        local width = n - #indent
        if #rest <= width then
            lines[#lines + 1] = indent .. rest
            rest = ''
        elseif #lines == max_lines - 1 then
            lines[#lines + 1] = indent .. trunc(rest, width)
            rest = ''
        else
            local cut = rest:sub(1, width + 1):match('^.*() ')
            if not cut or cut < 10 then
                lines[#lines + 1] = indent .. rest:sub(1, width)
                rest = rest:sub(width + 1)
            else
                lines[#lines + 1] = indent .. rest:sub(1, cut - 1)
                rest = rest:sub(cut + 1)
            end
        end
    end
    if #lines == 0 then lines[1] = '' end
    return lines
end
-- Panel text width in characters per skin: plain (Segoe UI)
-- runs wider per character than xi (Times), so it wraps sooner.
-- Font size scales the whole panel, so character count holds.
local function panel_wrap_width()
    return settings.skin == 'plain' and 40 or 44
end
-- Footer layout is defined ONCE here: the rendered text and the
-- click zones both derive from these items, so they cannot drift
-- apart (the old hand-tuned fractions gave [Graph] a 2%-wide zone
-- and shifted every button right of its label). The footer is the
-- longest panel line, so its rendered width is the text extents
-- width; zones are fractions of that width from per-character
-- relative widths for the active skin's font (proportional fonts:
-- 'i'/'l' narrow, caps/brackets wider). Space gaps split evenly
-- between neighbouring buttons.
local function footer_items()
    return {
        {key = 'report', label = '[Report]'},
        {key = 'log', label = '[Log]'},
        {key = 'auto', label = '[Auto:'
            .. (settings.auto_report and 'ON' or 'OFF') .. ']'},
        {key = 'live', label = '[Live:'
            .. (settings.live and 'ON' or 'OFF') .. ']'},
        {key = 'aoe', label = '[AoE:'
            .. (settings.aoe and 'ON' or 'OFF') .. ']'},
        {key = 'graph', label = '[Graph]'},
        {key = 'feat', label = '[Feat]'},
        {key = 'hide', label = '[Hide]'},
    }
end
local FOOTER_CHAR_W = {
    plain = {default = 0.52, upper = 0.64, space = 0.25,
        narrow = 0.26, wide = 0.84, bracket = 0.30, colon = 0.28},
    xi = {default = 0.46, upper = 0.61, space = 0.25,
        narrow = 0.25, wide = 0.78, bracket = 0.33, colon = 0.28},
}
local function footer_text_width(text, skin_name)
    local w = FOOTER_CHAR_W[skin_name] or FOOTER_CHAR_W.xi
    local total = 0
    for i = 1, #text do
        local ch = text:sub(i, i)
        if ch == ' ' then total = total + w.space
        elseif ch == '[' or ch == ']' then
            total = total + w.bracket
        elseif ch == ':' then total = total + w.colon
        elseif ch:match('[ilI%.,]') then
            total = total + w.narrow
        elseif ch:match('[mwMW]') then total = total + w.wide
        elseif ch:match('%u') then total = total + w.upper
        else total = total + w.default end
    end
    return total
end
-- Returns items with x0/x1 as fractions of the footer text width.
local function footer_zones()
    local items = footer_items()
    local skin_name = settings.skin or 'xi'
    local gap = footer_text_width(' ', skin_name)
    local total = gap * (#items - 1)
    for _, it in ipairs(items) do
        it.w = footer_text_width(it.label, skin_name)
        total = total + it.w
    end
    local x = 0
    for i, it in ipairs(items) do
        local x0 = x - (i > 1 and gap / 2 or 0)
        local x1 = x + it.w
            + (i < #items and gap / 2 or 0)
        it.x0, it.x1 = x0 / total, x1 / total
        x = x + it.w + gap
    end
    return items
end
local function footer()
    local labels = {}
    for _, it in ipairs(footer_items()) do
        labels[#labels + 1] = it.label
    end
    return C.btn .. table.concat(labels, ' ') .. C.white
end
local function fight_lines(f, state, state_color)
    local dur = math.max(1, (f.ended or os.time()) - f.start)
    local swings = f.melee_hit + f.melee_miss
    local acc = swings > 0 and string.format('%.0f%%', pct(f.melee_hit, swings)) or '--'
    local avg_tp = #f.ws > 0 and string.format('%.0f', f.ws_tp_sum / #f.ws) or '--'
    local lines = {}
    lines[#lines + 1] = C.title .. '== VanaLogs ==' .. C.white ..
        '  ' .. state_color .. '[' .. state .. ']' .. C.white ..
        '  ' .. string.format('%d:%02d', math.floor(dur/60), dur%60)
    lines[#lines + 1] = C.dim .. 'vs ' .. C.white ..
        trunc(f.target_name or 'waiting...', 34) ..
        (f.difficulty and ('  ' .. C.coach .. '[' ..
            f.difficulty .. ']' .. C.white) or
         (canon_difficulty(settings.difficulty)
          and state == 'IDLE' and ('  ' .. C.coach .. '[diff ' ..
            canon_difficulty(settings.difficulty) .. ']' ..
            C.white) or ''))
    if feature_on('bosshp') and f.boss_hp and #f.boss_hp > 0 then
        lines[#lines + 1] = string.format('Boss HP %d%%  (%s)',
            f.boss_hp[#f.boss_hp].hpp,
            trunc(f.boss_name or f.target_name or '', 26))
    end
    if flash_text and os.clock() < flash_until then
        local blink = math.floor(os.clock() * 2) % 2 == 0
        lines[#lines + 1] = (blink and C.fight or C.coach) ..
            '>> ' .. trunc(flash_text, 42) .. C.white
    end
    lines[#lines + 1] = C.you .. '-- YOU --' .. C.white
    lines[#lines + 1] = string.format('DPS %.0f   dealt %d   acc %s',
        f.dealt / dur, f.dealt, acc)
    lines[#lines + 1] = string.format('WS x%d (miss %d)  avg TP %s  SC x%d',
        #f.ws, f.ws_miss, avg_tp, f.skillchains)
    if feature_on('wseff') and (f.ws_count or #f.ws) > 0 then
        local e = ws_efficiency(f)
        if e then
            lines[#lines + 1] = string.format(
                'WS eff %d dmg/1000TP  avg %d  held2k x%d',
                e.dmg_per_1000tp, e.avg_dmg, e.held_2000)
        end
    end
    lines[#lines + 1] = C.taken .. '-- TAKEN --' .. C.white
    lines[#lines + 1] = string.format('%d total  %.0f/sec  healed %d',
        f.taken, f.taken / dur, f.healed)
    lines[#lines + 1] = 'max hit ' .. f.max_hit_taken ..
        (f.max_hit_name and (' (' .. trunc(f.max_hit_name, 24) .. ')') or '')
    lines[#lines + 1] = C.hate .. '-- HATE / HP --' .. C.white
    lines[#lines + 1] = string.format('on: %s  flips %d  on you %ds',
        trunc((f.hate_holder or '?') ..
            (f.hate_src and f.hate_src ~= 'target'
             and (' (' .. f.hate_src .. ')') or ''), 24),
        f.hate_flips, f.hate_on_me_secs)
    lines[#lines + 1] = string.format('min HP %d%%  low-HP %ds  deaths %d',
        f.min_hpp, f.low_hp_secs, #f.deaths)
    lines[#lines + 1] = C.coach .. '-- COACH (top) --' .. C.white
    local recs = recommendations(f)
    for i = 1, math.min(2, #recs) do
        for _, w in ipairs(wrap_text('* ' .. recs[i],
                panel_wrap_width(), 3)) do
            lines[#lines + 1] = w
        end
    end
    lines[#lines + 1] = C.dim .. '-- last events --' .. C.white
    local from = math.max(1, #f.events - 3)
    if #f.events == 0 then lines[#lines + 1] = '(none yet)' end
    for i = from, #f.events do
        lines[#lines + 1] = trunc(f.events[i], 44)
    end
    lines[#lines + 1] = footer()
    lines[#lines + 1] = C.dim .. 'drag to move | //vana help' .. C.white
    return lines
end

-- v1.10.1 realtime panel: prerender re-renders at ~10Hz, but the
-- texts object is only touched when the panel text or visibility
-- actually changed, so an idle/unchanged panel costs no redraw.
local render_cache = {body = nil, visible = nil, sig = nil, last = 0}
-- v1.12.4 perf: render() runs at 10Hz from prerender. Building
-- panel lines (incl. coach recs) every tick just to compare the
-- body wasted the tick. Cheap signature of everything the panel
-- shows; unchanged signature skips line-building entirely.
-- Duration is whole seconds, so a live fight re-renders ~1Hz
-- (plus on any counter/event/flash change), idle ~never.
-- Live alerts fire from packet/sample paths, not render, so
-- they stay immediate; flash blink phase is in the signature.
render_cache.signature = function()
    local f = F.active and F or last_fight
    local parts = {settings.visible and 1 or 0,
        settings.skin or '', settings.font_size or 12,
        settings.auto_report and 1 or 0,
        settings.live and 1 or 0, settings.aoe and 1 or 0,
        settings.difficulty or '',
        flash_text and os.clock() < flash_until
            and (flash_text .. math.floor(os.clock() * 2)) or '',
        EP and (function()
            if render_cache.ep_at ~= os.time() then
                render_cache.ep_at = os.time()
                render_cache.ep_line = ep_panel_line()
            end
            return render_cache.ep_line or ''
        end)() or ''}
    if f then
        local dur = math.max(1,
            (f.ended or os.time()) - f.start)
        parts[#parts + 1] = table.concat({
            F.active and 'FIGHT' or 'DONE', dur,
            f.target_name or '', f.difficulty or '',
            f.boss_hp and #f.boss_hp or 0,
            f.boss_hp and f.boss_hp[#f.boss_hp]
                and f.boss_hp[#f.boss_hp].hpp or 0,
            f.dealt, f.taken, f.healed, f.melee_hit,
            f.melee_miss, #f.ws, f.ws_miss, f.ws_tp_sum,
            f.skillchains, f.max_hit_taken,
            f.max_hit_name or '', f.hate_holder or '',
            f.hate_src or '', f.hate_flips,
            f.hate_on_me_secs, f.min_hpp, f.low_hp_secs,
            #f.deaths, #f.events,
            f.events[#f.events] or '',
            f.sample_secs, f.tp_overcap_secs,
            -- coach-rec inputs not already above; duration
            -- ticking each second bounds any other rec change
            -- to a 1s panel refresh.
            f.dispels, f.silences, f.stuns,
            f.enemy_buff_casts, f.debuff_resisted,
        }, '|')
    end
    return table.concat(parts, '\n')
end
local function render()
    if not settings.visible then
        if render_cache.visible ~= false then
            render_cache.visible = false
            render_cache.sig = nil
            box:visible(false)
        end
        skin_sync_visuals()
        return
    end
    local sig = render_cache.signature()
    if sig == render_cache.sig
            and render_cache.visible == true then
        skin_sync_visuals()
        return
    end
    render_cache.sig = sig
    local lines
    if F.active then
        lines = fight_lines(F, 'FIGHT', C.fight)
    elseif last_fight then
        lines = fight_lines(last_fight, 'DONE', C.done)
    else
        lines = {
            C.title .. '== VanaLogs ==' .. C.white .. '  ' ..
                C.idle .. '[IDLE]' .. C.white,
            'Waiting for a fight.',
            'Logging starts on first damage.' ..
                (canon_difficulty(settings.difficulty)
                 and (' diff tag: ' ..
                      canon_difficulty(settings.difficulty))
                 or ''),
            C.coach .. '-- COACH --' .. C.white,
            'Report + strategy recs after',
            '15 quiet seconds.',
            footer(),
            C.dim .. 'drag to move | //vana help' .. C.white,
        }
    end
    if EP then
        table.insert(lines, math.max(1, #lines - 1),
            C.coach .. ep_panel_line() .. C.white)
    end
    skin_visuals.lines = #lines
    local body = table.concat(lines, '\n')
    if body ~= render_cache.body
            or render_cache.visible ~= true then
        render_cache.body = body
        render_cache.visible = true
        box.body = body
        box:visible(true)
    end
    -- Always sync: frame/picture glue while dragging, and extents
    -- can settle a tick after a body change (sync itself is
    -- key-cached, so this is cheap when nothing moved).
    skin_sync_visuals()
end

-- Footer buttons: click (not drag) on the button row.
windower.register_event('mouse', function(mtype, x, y, delta, blocked)
    if not settings.visible then return false end
    local px, py = box:pos()
    if not px then return false end
    local w, h = 430, skin_visuals.lines * ((settings.font_size or 12) + 5)
    if box.extents then
        local ew, eh = box:extents()
        if ew and ew > 0 then w = ew end
        if eh and eh > 0 then h = eh end
    end
    local pad = settings.padding or 6
    local inside = x >= px and x <= px + w + pad * 2 and
                   y >= py and y <= py + h + pad * 2
    if mtype == 1 then
        render_cache.mouse = inside and {x = x, y = y, t = os.clock()} or nil
        return false
    end
    if mtype ~= 2 or not render_cache.mouse then return false end
    local down = render_cache.mouse
    render_cache.mouse = nil
    if math.abs(x - down.x) > 6 or math.abs(y - down.y) > 6 then
        save_pos() -- it was a drag; persist new position
        return false
    end
    if os.clock() - down.t > 0.6 or not inside then return false end
    -- Button row is second-last line. Text starts after the
    -- padding; extents w/h are the TEXT size, so map clicks in
    -- text coordinates, not whole-panel coordinates.
    local line_h = h / math.max(1, skin_visuals.lines)
    local row = math.floor((y - py - pad) / line_h) + 1
    if row ~= skin_visuals.lines - 1 then return false end
    local frac = (x - px - pad) / w
    local clicked = nil
    for _, it in ipairs(footer_zones()) do
        if frac >= it.x0 and frac < it.x1 then
            clicked = it.key
            break
        end
    end
    if not clicked then return false end
    if clicked == 'report' then
        local f = F.active and F or last_fight
        if f then for _, l in ipairs(report_lines(f)) do chat(l) end
        else chat('no fight logged yet') end
    elseif clicked == 'log' then
        local f = F.active and F or last_fight
        if f and #f.events > 0 then
            local from = math.max(1, #f.events - 19)
            for i = from, #f.events do chat(f.events[i]) end
        else chat('no timeline yet') end
    elseif clicked == 'auto' then
        settings.auto_report = not settings.auto_report
        chat('auto report ' .. (settings.auto_report and 'on' or 'off'))
        save_pos()
    elseif clicked == 'live' then
        settings.live = not settings.live
        chat('live alerts ' .. (settings.live and 'on' or 'off'))
        save_pos()
    elseif clicked == 'aoe' then
        settings.aoe = not settings.aoe
        if aoe_mod and not settings.aoe then aoe_mod.clear() end
        chat('aoe tracker ' .. (settings.aoe and 'on' or 'off'))
        save_pos()
    elseif clicked == 'graph' then
        local f = F.active and F or last_fight
        local path = f and save_graph(f)
        chat(path and ('graph: ' .. path) or 'no fight/graph yet')
    elseif clicked == 'feat' then
        for _, l in ipairs(feature_list_lines()) do chat(l) end
    else
        settings.visible = false
        save_pos()
    end
    render()
    return true
end)

party_cache.on_prerender = function()
    local me = windower.ffxi.get_player()
    local tp = me and me.vitals and me.vitals.tp or 0
    if tp >= 1000 then tp_cache, tp_cache_at = tp, os.time() end
    sample()
    ep_poll()
    if aoe_mod then aoe_mod.tick() end
    local now = os.clock()
    if now - render_cache.last >= 0.1 then
        render_cache.last = now
        render()
    else
        skin_sync_visuals() -- keep frame glued while dragging
    end
end
windower.register_event('prerender', function()
    local ok, err = pcall(party_cache.on_prerender)
    if not ok then party_cache.guard_error(err) end
end)

-- Optional sticky-tag clearing: leaving an HTMB/Ambuscade arena
-- zone for a non-arena zone clears the tag, so a stale VD cannot
-- label the next content. Default OFF (conservative): farming
-- the same battlefield re-enters the same arena, and entry
-- detection re-tags anyway; opt in with //vana diff clearzone on.
do
    local _, zname = current_zone()
    render_cache.zone = zname
end
windower.register_event('party change', function()
    party_cache.invalidate()
end)
windower.register_event('zone change', function()
    party_cache.invalidate()
    local _, zname = current_zone()
    local prev = (render_cache.zone or ''):lower()
    local cur = (zname or ''):lower()
    render_cache.zone = zname
    pending_woe_difficulty = nil
    if settings.diff_clear_on_zone
        and canon_difficulty(settings.difficulty) then
        local prev_cat = zone_category(prev)
        local cur_cat = zone_category(cur)
        if (prev_cat == 'High Tier BF' or prev_cat == 'Ambuscade')
            and cur_cat ~= 'High Tier BF'
            and cur_cat ~= 'Ambuscade' then
            settings.difficulty = ''
            pcall(function() settings:save() end)
            chat('difficulty tag cleared (left the arena; '
                .. '//vana diff clearzone off to keep it sticky)')
        end
    end
end)

windower.register_event('unload', function()
    persist_fight_snapshot()
    save_pos()
    skin_destroy_visuals()
end)

local function help()
    chat('commands (//vana, //coach or //blog): toggle on|off report log [n] ' ..
        'start stop reset auto on|off live on|off aoe graph ' ..
        'upload [now|flush|auto on|off|status] category <name|auto|list> ' ..
        'diff <ve|e|n|d|vd|off> ' ..
        'ep start|stop|status skin [xi|plain] ' ..
        'feature <name> on|off|list font <8-20> ' ..
        'update [check|auto on|off] ' ..
        'phase <name> help')
    chat('Fights auto-start on damage and auto-report after ' ..
        '15 quiet seconds. Report is also saved to ' ..
        'addons/vanalogs/data/last_fight_<character>.txt')
end

windower.register_event('addon command', function(...)
    local args = {...}
    local cmd = args[1] and tostring(args[1]):lower() or ''
    if cmd == '' or cmd == 'toggle' then
        settings.visible = not settings.visible
        save_pos(); render()
    elseif cmd == 'on' or cmd == 'show' then
        settings.visible = true; save_pos(); render()
    elseif cmd == 'off' or cmd == 'hide' then
        settings.visible = false; save_pos(); render()
    elseif cmd == 'start' then
        local t = windower.ffxi.get_mob_by_target('t')
        start_fight(t and t.id or nil)
        chat('fight logging started')
        render()
    elseif cmd == 'stop' or cmd == 'end' then
        if F.active then end_fight('manual')
        else chat('no fight in progress') end
        render()
    elseif cmd == 'reset' then
        F = new_fight(); last_fight = nil
        clear_fight_snapshot()
        chat('cleared'); render()
    elseif cmd == 'report' then
        local f = F.active and F or last_fight
        if f then
            for _, line in ipairs(report_lines(f)) do chat(line) end
        else
            chat('no fight logged yet')
        end
    elseif cmd == 'log' then
        local f = F.active and F or last_fight
        if not f or #f.events == 0 then
            chat('no timeline yet')
        else
            local n = tonumber(args[2]) or 20
            local from = math.max(1, #f.events - n + 1)
            for i = from, #f.events do chat(f.events[i]) end
        end
    elseif cmd == 'auto' then
        local v = args[2] and tostring(args[2]):lower() or ''
        if v == 'on' then settings.auto_report = true
        elseif v == 'off' then settings.auto_report = false end
        save_pos()
        chat('auto report ' ..
            (settings.auto_report and 'on' or 'off'))
    elseif cmd == 'live' then
        local v = args[2] and tostring(args[2]):lower() or ''
        if v == 'on' then settings.live = true
        elseif v == 'off' then settings.live = false
        elseif v == 'toggle' or v == '' then
            settings.live = not settings.live end
        save_pos(); render()
        chat('live alerts ' .. (settings.live and 'on' or 'off'))
    elseif cmd == 'aoe' then
        if aoe_mod then aoe_mod.command(args, save_pos)
        else chat('aoe module failed to load (aoe.lua missing?)') end
        render()
    elseif cmd == 'phase' then
        if not F.active then
            chat('no fight in progress for phase marker')
        else
            local pname = table.concat(args, ' ', 2)
            if pname == '' then pname = 'Phase ' .. (#F.phases + 1) end
            F.phases[#F.phases + 1] = {
                at = math.max(0, os.time() - F.start), name = pname}
            graph_event('phase', '', pname, 0)
            chat('phase marker: ' .. pname)
        end
    elseif cmd == 'graph' then
        local f = F.active and F or last_fight
        if not f then
            chat('no fight logged yet')
        elseif not graph_mod then
            chat('graph module failed to load (graph.lua missing?)')
        else
            local path = save_graph(f)
            if not path then
                chat('graph export failed')
            else
                chat('graph exported: ' .. path)
                local sub = args[2] and
                    tostring(args[2]):lower() or ''
                if sub == 'open' then
                    local url = 'file:///' ..
                        path:gsub('\\', '/')
                    local ok = false
                    if windower.open_url then
                        ok = pcall(windower.open_url, url)
                    end
                    if not ok then
                        chat('open it in your browser: ' .. path)
                    end
                end
            end
        end
    elseif cmd == 'upload' then
        local sub = args[2] and tostring(args[2]):lower() or ''
        if sub == 'auto' then
            local v = args[3] and tostring(args[3]):lower() or ''
            if v == 'on' then settings.upload_auto = true
            elseif v == 'off' then settings.upload_auto = false
            else settings.upload_auto = not settings.upload_auto end
            save_pos()
            chat('auto-upload ' ..
                (settings.upload_auto and 'on' or 'off') ..
                ' (important boss/arena fights only; ' ..
                '//vana upload forces any fight)')
            maybe_upload_notice()
            if settings.upload_auto then
                local launched, n = upload_notice.flush()
                if launched then
                    chat('upload helper started for ' .. n ..
                        ' queued fight(s)')
                end
            end
        elseif sub == 'flush' then
            local launched, n = upload_notice.flush()
            if n == 0 then
                chat('upload queue empty - nothing to flush')
            elseif launched then
                chat('upload helper started for ' .. n ..
                    ' queued fight(s); //vana upload status ' ..
                    'for the result')
            elseif not upload_configured() then
                maybe_upload_notice()
                chat(n .. ' fight(s) queued but upload is ' ..
                    'not configured - helper not started')
            else
                chat('helper not launched for ' .. n ..
                    ' queued fight(s) - run start_upload.vbs ' ..
                    'in the vanalogs folder')
            end
        elseif sub == 'status' then
            chat('upload: ' .. upload_status())
        elseif sub == 'prune' then
            local v = args[3] and tostring(args[3]):lower() or ''
            if v == 'off' or v == '0' then
                settings.prune_days = 0
                save_pos()
                chat('prune off: uploaded (_sent) fights kept')
            elseif tonumber(v) and tonumber(v) > 0 then
                settings.prune_days = math.floor(tonumber(v))
                save_pos()
                local n = prune_sent()
                chat('prune _sent older than ' ..
                    settings.prune_days .. 'd' ..
                    (n > 0 and (' - removed ' .. n .. ' now') or ''))
            else
                local n = prune_sent()
                chat('prune: ' ..
                    ((tonumber(settings.prune_days) or 5) > 0
                        and ('_sent older than ' ..
                            (tonumber(settings.prune_days) or 5) ..
                            'd, removed ' .. n .. ' now')
                        or 'off (//vana upload prune 5 to enable)'))
            end
        else
            local f = F.active and F or last_fight
            if F.active then f.ended = fight_end_stamp(F) end
            local ok, msg = queue_upload(f, true)
            chat(msg)
        end
    elseif cmd == 'category' or cmd == 'cat' then
        local v = table.concat(args, ' ', 2)
        if v == '' or v:lower() == 'list' then
            chat('categories: ' .. table.concat(CATEGORIES, ', ') ..
                ' | current: ' ..
                (canon_category(settings.category) or 'auto-detect'))
        elseif v:lower() == 'auto' or v:lower() == 'off' then
            settings.category = ''
            save_pos()
            chat('category: auto-detect (boss/arena fights ' ..
                'auto-upload, EP/trash local)')
        else
            local cat = canon_category(v)
            if not cat then
                chat('unknown category. //vana category list')
            else
                settings.category = cat
                save_pos()
                if F.active then
                    F.category, F.important = classify_fight(F)
                end
                chat('category tagged: ' .. cat ..
                    ' (auto-uploads; //vana category auto to clear)')
            end
        end
    elseif cmd == 'diff' or cmd == 'difficulty'
            or cmd == 'htmb' then
        local v = table.concat(args, ' ', 2):lower()
        if v == 'prompt on' or v == 'prompt off' then
            settings.diff_prompt = (v == 'prompt on')
            save_pos()
            chat('difficulty prompt '
                .. (settings.diff_prompt and 'on' or 'off')
                .. ' (once per untagged HTMB/Ambuscade fight)')
        elseif v == 'clearzone on' or v == 'clearzone off' then
            settings.diff_clear_on_zone = (v == 'clearzone on')
            save_pos()
            chat('difficulty clear-on-zone-exit '
                .. (settings.diff_clear_on_zone and 'on' or 'off')
                .. ' (default off; sticky tag otherwise kept)')
        elseif v == '' or v == 'list' or v == 'status' then
            local cur = canon_difficulty(settings.difficulty)
            chat('difficulty tag (HTMB/Ambuscade): ' ..
                (cur and (cur .. ' - ' .. difficulty_label(cur))
                 or 'off') ..
                ' | //vana diff ve|e|n|d|vd|off (sticky; ' ..
                'auto-detected on entry; retags current/last '
                .. 'fight) | prompt '
                .. (settings.diff_prompt ~= false and 'on' or 'off')
                .. ' | clearzone '
                .. (settings.diff_clear_on_zone and 'on' or 'off'))
        elseif v == 'off' or v == 'auto' or v == 'clear'
                or v == 'none' then
            settings.difficulty = ''
            if F.active then F.difficulty = nil end
            if last_fight then last_fight.difficulty = nil end
            save_pos(); render()
            chat('difficulty tag off')
        else
            local code = canon_difficulty(v)
            if not code then
                chat('unknown difficulty. //vana diff ' ..
                    've|e|n|d|vd|off')
            else
                settings.difficulty = code
                if F.active then F.difficulty = code end
                if last_fight then last_fight.difficulty = code end
                save_pos(); render()
                chat('difficulty tagged: ' .. code ..
                    ' - ' .. difficulty_label(code) ..
                    ' (sticky; //vana diff off to clear)')
            end
        end
    elseif cmd == 'ep' or cmd == 'exemplar' then
        local sub = args[2] and tostring(args[2]):lower() or ''
        if sub == 'start' then ep_start()
        elseif sub == 'stop' or sub == 'end' then ep_stop()
        elseif EP then chat(ep_status_line())
        else chat('no EP session running (//vana ep start)') end
        render()
    elseif cmd == 'skin' then
        local v = args[2] and tostring(args[2]):lower() or ''
        if v == 'ffxi' then v = 'xi' end
        if v == '' or v == 'toggle' then
            v = settings.skin == 'xi' and 'plain' or 'xi'
        end
        if SKINS[v] then
            apply_skin(v)
            save_pos(); render()
            chat('skin: ' .. v ..
                (v == 'xi' and ' (FFXI window look)' or
                 ' (original look)'))
        else
            chat('skin: ' .. (settings.skin or 'xi') ..
                ' - use //vana skin xi|plain')
        end
    elseif cmd == 'font' then
        local n = tonumber(args[2])
        if not n then
            chat('panel font size ' ..
                tostring(settings.font_size or 12) ..
                ' - use //vana font <8-20>')
        else
            settings.font_size = math.max(8, math.min(20,
                math.floor(n)))
            settings.text = settings.text or {}
            settings.text.size = settings.font_size
            pcall(function() box:size(settings.font_size) end)
            skin_visuals.last = ''
            save_pos(); render()
            chat('panel font size ' .. settings.font_size ..
                ' (saved)')
        end
    elseif cmd == 'feature' or cmd == 'features'
            or cmd == 'feat' then
        local name = args[2] and tostring(args[2]):lower() or ''
        local v = args[3] and tostring(args[3]):lower() or ''
        local key = FEATURE_ALIAS[name:gsub('[^%a]', '')]
        if name == '' or name == 'list' then
            for _, l in ipairs(feature_list_lines()) do chat(l) end
        elseif not key then
            chat('unknown feature. //vana feature list')
        elseif v == 'on' or v == 'off' or v == 'toggle'
                or v == '' then
            if v == 'on' then settings.features[key] = true
            elseif v == 'off' then settings.features[key] = false
            else settings.features[key] =
                not feature_on(key) end
            save_pos(); render()
            chat('feature ' .. key .. ' ' ..
                (feature_on(key) and 'on' or 'off'))
        else
            chat('use //vana feature ' .. key .. ' on|off')
        end
    elseif cmd == 'update' then
        local sub = {}
        for i = 2, #args do sub[#sub + 1] = args[i] end
        updater_mod.command(sub)
    elseif cmd == 'help' then
        help()
    else
        help()
    end
end)

-- GitHub auto-update: daily check ~15s after load (see updater.lua).
-- repos: current addon repo first, legacy name second (its
-- GitHub redirect still resolves). NOTE: 'vanalogs' is the
-- SITE repo now - it has no addon files, so it must not be
-- in this list (v1.13.7).
updater_mod.init{repos = {'vanalogs-addon', 'battlecoach'},
    version = _addon.version,
    reload_name = 'vanalogs', prefix = 'VanaLogs'}

if _migrated_from_battlecoach > 0 then
    chat('migrated ' .. _migrated_from_battlecoach
        .. ' file(s) from addons/battlecoach/data (settings, '
        .. 'upload config, queued fights). The old battlecoach '
        .. 'folder was left untouched - delete it once this '
        .. 'looks right, and load with //lua load vanalogs.')
end
prune_sent() -- on load: clear old uploaded fights
if _VANALOGS_CONFIG_RESTORED then
    chat('restored your standalone upload_config.json from the ' ..
        'old battlecoach folder (the legacy copy that was here ' ..
        'is kept as upload_config.json.legacy.bak).')
end
maybe_upload_notice() -- existing users: auto on, no key = tell them
-- v1.13.7: fights left queued from an earlier session (failed
-- run, recovered archive copy, auto-upload was off) upload on
-- load instead of waiting for the next fight to queue. The
-- helper's own lock keeps multibox clients from double-sending.
upload_notice._launched, upload_notice._queued =
    upload_notice.flush()
if upload_notice._launched then
    chat('upload helper started for ' ..
        upload_notice._queued ..
        ' queued fight(s) from an earlier session')
end
-- One-time noise-toggle notice for existing installs only.
-- Settings are NOT changed; the flag persists so it shows once.
if had_saved_settings and not settings.noise_notice_seen then
    settings.noise_notice_seen = true
    pcall(function() settings:save() end)
    chat('noise toggles (one-time notice, nothing changed): '
        .. 'live alerts=' .. (settings.live and 'on' or 'off')
        .. ' //vana live on|off | auto report='
        .. (settings.auto_report and 'on' or 'off')
        .. ' //vana auto on|off | AoE tracker='
        .. (settings.aoe and 'on' or 'off')
        .. ' //vana aoe on|off | auto-upload='
        .. (settings.upload_auto and 'on' or 'off')
        .. ' //vana upload auto on|off')
elseif not had_saved_settings then
    settings.noise_notice_seen = true
end
restore_fight_snapshot() -- reload mid-fight keeps the fight
render()
