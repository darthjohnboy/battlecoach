-- updater.lua -- GitHub auto-update for darthjohnboy Windower addons.
-- Shared module, identical in melodiel / stats / craftcheck. Lua files
-- only: binaries (helper exe/dll) are never auto-updated.
--
-- How it works: fetches update.txt from the addon's GitHub repo
-- (raw.githubusercontent.com, HTTPS via Windower's bundled ssl.https).
-- cfg.repos may list several repo names (e.g. {'battlecoach',
-- 'vanalogs'} across a GitHub repo rename): the manifest is fetched
-- from every listed repo and the newest version wins, so updates
-- keep working before and after the rename whether or not GitHub
-- redirects the old raw URL. Files download from the repo that
-- served the winning manifest first, then the others.
-- Manifest format, one entry per line:
--   version 1.2.3
--   <path/in/repo> <path/in/addon/folder>
-- If the manifest version is newer than _addon.version, every listed
-- file is downloaded to <file>.upd-tmp and verified before anything
-- live is touched: non-empty, Lua chunk loads (loadfile), and
-- battlecoach.lua must carry the manifest version marker
-- (_addon.version = '<remote>'). Only then are files swapped in,
-- keeping the previous copy as <file>.bak; any swap failure rolls
-- every already-installed file back from its .bak and does NOT
-- reload. A failed check/download/verify/swap does not stamp the
-- daily-check time, so the next load retries; only a completed
-- check (up to date or updated) suppresses re-checks for a day.
-- The addon then reloads itself after a successful update.
--
-- Auto-check runs once a day, ~15s after load. Manual check and the
-- auto on/off toggle come from the addon's own command (//mel update,
-- //stats update, //cc update). State lives in data/update_state.txt
-- inside the addon folder, shared between multibox clients: the
-- first client to check claims the day, and a lock file stops two
-- clients downloading over each other.
--
-- Release checklist: bump _addon.version AND the version line in
-- update.txt together, or clients will not see the update.

local updater = {}

local cfg = nil          -- set by init()
local state = { auto = true, last_check = 0 }

local function chat(color, msg)
    windower.add_to_chat(color, (cfg and cfg.prefix or 'Updater') .. ': ' .. msg)
end

local function state_path()
    return windower.addon_path .. 'data/update_state.txt'
end

local function lock_path()
    return windower.addon_path .. 'data/update_lock.txt'
end

local function load_state()
    local f = io.open(state_path(), 'r')
    if not f then return end
    for line in f:lines() do
        local k, v = line:match('^([%w_]+)=(%S+)$') -- %w alone misses last_check
        if k == 'auto' then state.auto = (v ~= '0') end
        if k == 'last_check' then state.last_check = tonumber(v) or 0 end
    end
    f:close()
end

local function save_state()
    pcall(function()
        if not windower.dir_exists(windower.addon_path .. 'data') then
            windower.create_dir(windower.addon_path .. 'data')
        end
    end)
    local f = io.open(state_path(), 'w')
    if not f then return end
    f:write('auto=' .. (state.auto and '1' or '0') .. '\n')
    f:write('last_check=' .. tostring(state.last_check) .. '\n')
    f:close()
end

-- "1.7.8" > "1.7.7", numeric per component, missing parts count as 0.
local function version_newer(remote, local_v)
    local function parts(v)
        local t = {}
        for n in tostring(v):gmatch('%d+') do t[#t + 1] = tonumber(n) end
        return t
    end
    local r, l = parts(remote), parts(local_v)
    for i = 1, math.max(#r, #l) do
        local a, b = r[i] or 0, l[i] or 0
        if a ~= b then return a > b end
    end
    return false
end

-- HTTPS GET via LuaSec (bundled with Windower in addons/libs).
-- Returns body, or nil + error. Blocks briefly; only used for the
-- daily check and actual downloads.
local function fetch(url)
    local ok_https, https = pcall(require, 'ssl.https')
    if not ok_https then return nil, 'ssl.https not available' end
    local ok_ltn12, ltn12 = pcall(require, 'ltn12')
    if not ok_ltn12 then return nil, 'ltn12 not available' end
    local chunks = {}
    local req = {
        url = url,
        sink = ltn12.sink.table(chunks),
        headers = { ['User-Agent'] = 'Windower-addon-updater' },
        protocol = 'tlsv1_2',
    }
    local ok, _, code = pcall(https.request, req)
    if not ok or code ~= 200 then
        -- Older LuaSec may not know tlsv1_2 by name; retry negotiated.
        chunks = {}
        req.sink = ltn12.sink.table(chunks)
        req.protocol = nil
        ok, _, code = pcall(https.request, req)
    end
    if not ok then return nil, tostring(code) end
    if code ~= 200 then return nil, 'HTTP ' .. tostring(code) end
    return table.concat(chunks)
end

local function repo_list()
    if cfg and type(cfg.repos) == 'table' and #cfg.repos > 0 then
        return cfg.repos
    end
    return {cfg and cfg.repo or 'battlecoach'}
end

local function raw_url(repo, repo_path)
    return 'https://raw.githubusercontent.com/darthjohnboy/'
        .. repo .. '/main/' .. repo_path
end

-- Fetch repo_path trying the preferred repo first, then every
-- other listed repo. Returns body, or nil + last error.
local function fetch_from_repos(repo_path, preferred)
    local order, seen = {}, {}
    if preferred then
        order[#order + 1] = preferred; seen[preferred] = true
    end
    for _, repo in ipairs(repo_list()) do
        if not seen[repo] then
            order[#order + 1] = repo; seen[repo] = true
        end
    end
    local last_err
    for _, repo in ipairs(order) do
        local body, err = fetch(raw_url(repo, repo_path))
        if body then return body end
        last_err = err
    end
    return nil, last_err
end

local function safe_local_path(p)
    -- Manifest paths must stay inside the addon folder.
    if p:find('%.%.') or p:sub(1, 1) == '/' or p:find(':') then return false end
    return p:match('^[%w%._%/-]+$') ~= nil
end

-- Parse an update.txt manifest body. Returns version, files
-- (files may be empty); version is nil if unreadable.
local function parse_manifest(manifest)
    local remote_version, files = nil, {}
    for line in manifest:gmatch('[^\r\n]+') do
        local v = line:match('^version%s+(%S+)$')
        local repo_path, local_path = line:match('^(%S+)%s+(%S+)$')
        if v then
            remote_version = v
        elseif repo_path and local_path and safe_local_path(local_path)
            and safe_local_path(repo_path)
            and local_path:match('%.lua$') and repo_path:match('%.lua$')
            and not local_path:match('^data/') then
            files[#files + 1] = { repo = repo_path, local_path = local_path }
        end
    end
    return remote_version, files
end

local function ensure_parent_dirs(rel)
    local dir = rel:match('^(.*)/[^/]+$')
    if not dir then return end
    local path = windower.addon_path
    for part in dir:gmatch('[^/]+') do
        path = path .. part .. '/'
        pcall(function()
            if not windower.dir_exists(path) then windower.create_dir(path) end
        end)
    end
end

local function copy_file(src, dst)
    local fi = io.open(src, 'rb')
    if not fi then return false end
    local data = fi:read('*a')
    fi:close()
    local fo = io.open(dst, 'wb')
    if not fo then return false end
    fo:write(data)
    fo:close()
    return true
end

-- Verify a downloaded file body before it is staged for swap.
-- Returns true, or nil + reason. Catches empty/truncated bodies,
-- HTML error pages, unparseable Lua, and a battlecoach.lua that
-- does not carry the manifest version (wrong/stale file).
local function verify_download(local_path, body, remote_version)
    if not body or body:match('^%s*$') then
        return nil, 'empty download'
    end
    if body:match('^%s*<') then
        return nil, 'download is not Lua (HTML error page?)'
    end
    if local_path == 'battlecoach.lua' then
        local marker = "_addon.version = '"
            .. remote_version:gsub('%.', '%%.') .. "'"
        if not body:find(marker) then
            -- Accept double quotes too.
            local marker2 = '_addon.version = "'
                .. remote_version:gsub('%.', '%%.') .. '"'
            if not body:find(marker2) then
                return nil, 'version marker for v'
                    .. remote_version .. ' missing'
            end
        end
    end
    return true
end

-- Full check + download. manual=true reports "up to date" and errors
-- in chat; the daily auto-check only speaks when it updates or fails
-- mid-download.
local function run_update(manual)
    -- Multibox lock: another client mid-update wins.
    local lf = io.open(lock_path(), 'r')
    if lf then
        local t = tonumber(lf:read('*a')) or 0
        lf:close()
        if os.time() - t < 180 then
            if manual then chat(207, 'another client is updating right now, try again in a minute.') end
            return
        end
    end
    pcall(function()
        if not windower.dir_exists(windower.addon_path .. 'data') then
            windower.create_dir(windower.addon_path .. 'data')
        end
    end)
    local lock = io.open(lock_path(), 'w')
    if lock then lock:write(tostring(os.time())) lock:close() end

    -- Only a completed check stamps last_check. Any failure
    -- (fetch, manifest, download, verify, swap) leaves it alone
    -- so the next load retries instead of waiting a day.
    local function done(success)
        os.remove(lock_path())
        if success then state.last_check = os.time() end
        save_state()
    end

    -- Fetch the manifest from every listed repo name and take the
    -- newest: works before and after a GitHub repo rename, and a
    -- stale/redirected old name can never shadow a newer release.
    local remote_version, files, manifest_repo, fetch_err =
        nil, {}, nil, nil
    for _, repo in ipairs(repo_list()) do
        local body, err = fetch(raw_url(repo, 'update.txt'))
        if body then
            local v, fl = parse_manifest(body)
            if v and #fl > 0 and (not remote_version
                or version_newer(v, remote_version)) then
                remote_version, files, manifest_repo = v, fl, repo
            end
        else
            fetch_err = err
        end
    end

    if not remote_version then
        if manual then
            chat(167, 'update check failed ('
                .. tostring(fetch_err
                    or 'manifest empty or unreadable')
                .. '). Will retry next load.')
        end
        done(false)
        return
    end

    if not version_newer(remote_version, cfg.version) then
        if manual then
            chat(207, 'up to date (v' .. cfg.version .. ', GitHub has v' .. remote_version .. ').')
        end
        done(true)
        return
    end

    chat(207, 'updating v' .. cfg.version .. ' -> v' .. remote_version
        .. ' from GitHub (' .. #files .. ' files)...')

    -- Download everything to .upd-tmp first; nothing live is touched
    -- until every file arrived and parses.
    local staged = {}
    for _, entry in ipairs(files) do
        local body, ferr = fetch_from_repos(entry.repo,
            manifest_repo)
        if not body or body == '' then
            chat(167, 'update aborted: could not download ' .. entry.repo
                .. ' (' .. tostring(ferr) .. '). Nothing changed.')
            for _, s in ipairs(staged) do os.remove(s.tmp) end
            done(false)
            return
        end
        ensure_parent_dirs(entry.local_path)
        local tmp = windower.addon_path .. entry.local_path .. '.upd-tmp'
        local fo = io.open(tmp, 'wb')
        if not fo then
            chat(167, 'update aborted: cannot write ' .. entry.local_path .. '. Nothing changed.')
            for _, s in ipairs(staged) do os.remove(s.tmp) end
            done(false)
            return
        end
        fo:write(body)
        fo:close()
        local vok, verr = verify_download(entry.local_path,
            body, remote_version)
        if vok and entry.local_path:match('%.lua$')
            and not loadfile(tmp) then
            vok, verr = nil, 'downloaded file does not parse'
        end
        if not vok then
            chat(167, 'update aborted: ' .. entry.local_path
                .. ' failed verification (' .. tostring(verr)
                .. '). Nothing changed.')
            os.remove(tmp)
            for _, s in ipairs(staged) do os.remove(s.tmp) end
            done(false)
            return
        end
        staged[#staged + 1] = { tmp = tmp, local_path = entry.local_path }
    end

    -- All staged and verified: back up every current copy first.
    -- If any backup or install step fails, roll every file back
    -- from its .bak and do not reload - a half-updated addon
    -- (new battlecoach.lua, old aoe.lua) is worse than no update.
    local function rollback(installed)
        for _, s in ipairs(installed) do
            local dest = windower.addon_path .. s.local_path
            if s.had_dest then
                copy_file(dest .. '.bak', dest)
            else
                os.remove(dest)
            end
        end
        for _, s in ipairs(staged) do os.remove(s.tmp) end
    end
    for _, s in ipairs(staged) do
        local dest = windower.addon_path .. s.local_path
        local fh = io.open(dest, 'rb')
        s.had_dest = fh ~= nil
        if fh then fh:close() end
        if s.had_dest and not copy_file(dest, dest .. '.bak') then
            chat(167, 'update aborted: could not back up '
                .. s.local_path .. '. Nothing changed.')
            rollback({})
            done(false)
            return
        end
    end
    local installed = {}
    for _, s in ipairs(staged) do
        local dest = windower.addon_path .. s.local_path
        os.remove(dest)
        local ok_install = os.rename(s.tmp, dest)
        if not ok_install then
            -- Rename can fail across odd paths; fall back to copy.
            ok_install = copy_file(s.tmp, dest)
            if ok_install then os.remove(s.tmp) end
        end
        if ok_install and s.local_path:match('%.lua$')
            and not loadfile(dest) then
            ok_install = false
        end
        if not ok_install then
            installed[#installed + 1] = s
            rollback(installed)
            chat(167, 'update aborted: could not install '
                .. s.local_path
                .. ' - previous version restored from .bak. '
                .. 'Will retry next load.')
            done(false)
            return
        end
        installed[#installed + 1] = s
    end

    done(true)
    chat(158, 'updated to v' .. remote_version .. ', reloading...')
    windower.send_command('lua reload ' .. cfg.reload_name)
end

-- cfg: { repos={'battlecoach', 'vanalogs'}, version=_addon.version,
--        reload_name='battlecoach', prefix='VanaLogs' }
-- (cfg.repo = 'name' alone also works for single-repo addons.)
function updater.init(config)
    cfg = config
    load_state()
    if not state.auto then return end
    if os.time() - state.last_check < 86400 then return end
    -- One-shot ~15s after load, via prerender (no coroutine.schedule:
    -- see aioupdate's note on cross-state coroutine corruption).
    local start = os.clock()
    local event_id
    event_id = windower.register_event('prerender', function()
        if os.clock() - start < 15 then return end
        windower.unregister_event(event_id)
        local ok, err = pcall(run_update, false)
        if not ok then chat(167, 'auto-update error: ' .. tostring(err)) end
    end)
end

-- Handles: update | update check | update auto on|off
function updater.command(args)
    local sub = args and args[1] and tostring(args[1]):lower() or ''
    if sub == 'auto' then
        local v = args[2] and tostring(args[2]):lower() or ''
        if v == 'on' or v == 'off' then
            state.auto = (v == 'on')
            save_state()
            chat(207, 'auto-update ' .. v .. ' (daily check on load).')
        else
            chat(207, 'auto-update is ' .. (state.auto and 'on' or 'off')
                .. '. Usage: update auto on|off')
        end
    else
        local ok, err = pcall(run_update, true)
        if not ok then chat(167, 'update error: ' .. tostring(err)) end
    end
end

return updater
