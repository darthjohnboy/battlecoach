--[[
AoE visual tracker module for BattleCoach (prototype).

Windower does not expose the camera matrix, so this is an APPROXIMATE
screen projection: it assumes the camera sits behind you, then
projects a ring/cone of dots at the move's radius around a world-
coordinate snapshot of its center (mob or target) taken when the
move readies. Camera heading is tracked separately from character
heading and eases toward it slowly, like the real camera auto-
follow, so turning to run does not swing the ring with you.
Calibrate with
//coach aoe cal fov|pitch|cam|rot <value> until the ring hugs the
ground where you expect. The distance readout (SAFE/DANGER) is
exact - it is plain mob/player coordinates, no projection involved.
]]

local aoe = {}

local settings, chat_fn, is_enemy_fn
local images_lib, texts_lib
local dots = {}
local label = nil
local active = nil -- {name, radius, shape, arc, cx, cy, cz, ...}
local cam_heading = nil -- estimated camera heading (not character)
local last_tick_clock = nil
local MAX_DOTS = 97 -- 96 ring + 1 center marker

-- Curated radii (yalms). shape: ring|cone, center: mob|target.
-- Sources: FFXIclopedia Distance page examples, BG-Wiki fight pages.
local MOVES = {
    ['bomb toss']        = {r = 8,  shape = 'ring', center = 'target'},
    ['whirl of rage']    = {r = 10, shape = 'ring', center = 'mob'},
    ['mysterious light'] = {r = 10, shape = 'ring', center = 'mob'},
    ['fluid spread']     = {r = 10, shape = 'cone', center = 'mob', arc = 90},
    ['fanatic dance']    = {r = 10, shape = 'ring', center = 'mob'},
    ['auroral drape']    = {r = 10, shape = 'cone', center = 'mob', arc = 90},
    ['dream flower']     = {r = 15, shape = 'ring', center = 'mob'},
    ['stormwind']        = {r = 15, shape = 'ring', center = 'mob'},
    ['level 5 petrify']  = {r = 15, shape = 'ring', center = 'mob'},
    ['self-destruct']    = {r = 15, shape = 'ring', center = 'mob'},
    ['mijin gakure']     = {r = 20, shape = 'ring', center = 'mob'},
    ['empty seed']       = {r = 20, shape = 'ring', center = 'mob'},
    ['death trap']       = {r = 20, shape = 'ring', center = 'mob'},
    ['gorge']            = {r = 13, shape = 'ring', center = 'mob'},
    ['fatal scream']     = {r = 20, shape = 'ring', center = 'mob'},
    ['radiant sacrament']= {r = 20, shape = 'ring', center = 'mob'},
    ['sanngetall']       = {r = 15, shape = 'ring', center = 'mob'},
    ['geirrothr']        = {r = 20, shape = 'ring', center = 'mob'},
    ['shin zantetsuken'] = {r = 20, shape = 'ring', center = 'mob'},
    ['zantetsuken jin']  = {r = 20, shape = 'cone', center = 'mob', arc = 90},
    ['gagnrath']         = {r = 15, shape = 'cone', center = 'mob', arc = 90},
    ['maelstrom']        = {r = 15, shape = 'ring', center = 'mob'},
    ['cursed sphere']    = {r = 7,  shape = 'ring', center = 'target'},
    ['screwdriver']      = {r = 10, shape = 'cone', center = 'mob', arc = 90},
    ['death scissors']   = {r = 10, shape = 'cone', center = 'mob', arc = 60},
    ['big scissors']     = {r = 10, shape = 'cone', center = 'mob', arc = 60},
    ['cyclone']          = {r = 8,  shape = 'ring', center = 'target'},
}

local function is_aoe_spell(name)
    local n = name:lower()
    -- -ga / -ra / -ja families are target-centered, ~10y radius.
    if n:match('ga%s') or n:match('ga$') or n:match('ra%s')
       or n:match('ra$') or n:match('ja%s') or n:match('ja$') then
        return {r = 10, shape = 'ring', center = 'target'}
    end
    if n:find('meteor') or n:find('comet') then
        return {r = 10, shape = 'ring', center = 'target'}
    end
    return nil
end

local function ensure_dots()
    if #dots > 0 or not images_lib then return end
    local tex = (windower.addon_path or '') .. 'white1x1.png'
    for i = 1, MAX_DOTS do
        local ok, img = pcall(images_lib.new, {
            pos = {x = -50, y = -50},
            size = {width = 8, height = 8},
            color = {alpha = 220, red = 255, green = 60, blue = 60},
            texture = {path = tex, fit = false},
            draggable = false,
            visible = false,
        })
        if ok and img then dots[#dots + 1] = img end
    end
end

local function ensure_label()
    if label or not texts_lib then return end
    local ok, t = pcall(texts_lib.new, '${body}', {
        pos = {x = 640, y = 300},
        text = {font = 'Consolas', size = 14, alpha = 255,
                red = 255, green = 255, blue = 255},
        bg = {alpha = 160, red = 0, green = 0, blue = 0, visible = true},
        flags = {draggable = false, bold = true},
        padding = 6,
    })
    if ok then label = t end
end

local function hide_all()
    for _, d in ipairs(dots) do pcall(function() d:visible(false) end) end
    if label then pcall(function() label:visible(false) end) end
end

function aoe.init(deps)
    settings = deps.settings
    chat_fn = deps.chat
    is_enemy_fn = deps.is_enemy
    local ok_i, imgs = pcall(require, 'images')
    if ok_i then images_lib = imgs end
    local ok_t, txts = pcall(require, 'texts')
    if ok_t then texts_lib = txts end
    -- Fresh installs start with the ring OFF (approximate
    -- projection); saved settings keep the user's choice.
    if settings.aoe == nil then settings.aoe = false end
    -- v1.3.3 recalibration (7.4y/13.3y Home Point screenshots):
    -- center sat right/below the Home Point and the ring read too
    -- large. Wider FOV + further/higher camera shrinks the ring,
    -- steeper pitch lifts the center, small +rot shifts it left.
    -- Reset once via cal version stamp.
    if not settings.aoe_cal or settings.aoe_cal.ver ~= 3 then
        settings.aoe_cal = {fov = 95, pitch = 32, cam = 7.5, rot = 5,
                            ver = 3}
    end
end

function aoe.enabled()
    return settings and settings.aoe and true or false
end

local function get_mob(id)
    if not id then return nil end
    local ok, m = pcall(windower.ffxi.get_mob_by_id, id)
    if ok then return m end
    return nil
end

local function start(name, spec, actor_id, target_id, known, secs)
    if not aoe.enabled() then return end
    local center_id = actor_id
    if spec.center == 'target' and target_id then
        center_id = target_id
    end
    -- Anchor: snapshot world coords now. The ring stays at this
    -- spot even if the mob/target moves, despawns, or you retarget.
    local center = get_mob(center_id)
    local actor = get_mob(actor_id)
    local me = windower.ffxi.get_mob_by_target
        and windower.ffxi.get_mob_by_target('me')
    -- v1.3.4: camera heading = character heading at start, frozen
    -- for the life of the ring. v1.3.3 seeded it toward the ring
    -- center, which pinned the center to screen-center (right over
    -- the player) no matter where the player moved - the ring
    -- looked anchored on the player. Engaged on a mob you face it
    -- and the camera sits behind you, so character heading at
    -- ready-time is the best camera estimate; freezing it means
    -- turning/running afterward cannot swing the ring either.
    if me and me.heading then
        cam_heading = me.heading
    end
    active = {
        name = name, radius = spec.r, shape = spec.shape,
        arc = spec.arc or 90, center_id = center_id,
        actor_id = actor_id, known = known,
        cx = center and center.x, cy = center and center.y,
        cz = center and center.z or 0,
        actor_x = actor and actor.x, actor_y = actor and actor.y,
        actor_heading = actor and actor.heading,
        until_clock = os.clock() + (secs or 4),
    }
    ensure_dots()
    ensure_label()
end

-- Called from BattleCoach action handler for enemy readying/casting.
function aoe.on_enemy_action(name, category, actor_id, target_id)
    if not aoe.enabled() or not name then return end
    local spec = MOVES[name:lower()]
    if spec then
        start(name, spec, actor_id, target_id, true, 4)
    elseif category == 8 then
        local s = is_aoe_spell(name)
        if s then start(name, s, actor_id, target_id, true, 5) end
    elseif category == 7 then
        -- Unknown TP move: show a default 15y ring, labeled approx.
        start(name .. ' (?)',
            {r = 15, shape = 'ring', center = 'mob'},
            actor_id, target_id, false, 3)
    end
end

-- Approximate projection. Camera behind player along the tracked
-- camera heading (+rot calibration), pitched down by pitch degrees.
-- Character heading is NOT used: it snaps to movement direction,
-- while the real camera stays put then auto-follows slowly.
local function project(me, wx, wy, wz, sw, sh)
    local cal = settings.aoe_cal
    local heading = (cam_heading or me.heading or 0)
        + math.rad(cal.rot or 0)
    -- Forward / right on the ground plane. FFXI heading: radians,
    -- direction (cos, sin) in (x, y); calibrate rot if mirrored.
    local fx, fy = math.cos(heading), math.sin(heading)
    local rx, ry = -fy, fx
    local pitch = math.rad(cal.pitch or 32)
    local cam_d = cal.cam or 7.5
    local cam_x = me.x - fx * cam_d
    local cam_y = me.y - fy * cam_d
    local cam_z = (me.z or 0) + cam_d * math.tan(pitch) + 1.8
    local dx, dy, dz = wx - cam_x, wy - cam_y, wz - cam_z
    local fwd = dx * fx + dy * fy
    local right = dx * rx + dy * ry
    -- Pitch the forward/up axes down toward the ground.
    local cp, sp = math.cos(pitch), math.sin(pitch)
    local depth = fwd * cp - dz * sp
    local up = fwd * sp + dz * cp
    if depth < 0.5 then return nil end
    local focal = (sh / 2) / math.tan(math.rad((cal.fov or 95) / 2))
    local sx = sw / 2 + (right / depth) * focal
    local sy = sh / 2 - (up / depth) * focal
    return sx, sy, depth
end

function aoe.tick()
    if not aoe.enabled() or not active then
        if active and not aoe.enabled() then hide_all() end
        return
    end
    if os.clock() > active.until_clock then
        active = nil
        hide_all()
        return
    end
    local me = windower.ffxi.get_mob_by_target
        and windower.ffxi.get_mob_by_target('me')
    if not me or not me.x then
        hide_all()
        return
    end
    -- Late snapshot if center was not readable at start.
    if not active.cx then
        local center = get_mob(active.center_id)
        if center and center.x then
            active.cx, active.cy = center.x, center.y
            active.cz = center.z or 0
        else
            hide_all()
            return
        end
    end
    -- v1.3.4: cam_heading stays frozen at its start value while a
    -- ring is up (see start()). Easing it toward character heading
    -- rotated the whole projection as the player turned/ran, which
    -- also made the ring follow the player around the screen.
    local now = os.clock()
    last_tick_clock = now
    if cam_heading == nil then cam_heading = me.heading or 0 end
    local sw, sh = 1920, 1080
    local ok, ws = pcall(windower.get_windower_settings)
    if ok and ws then
        sw = ws.ui_x_res or ws.x_res or sw
        sh = ws.ui_y_res or ws.y_res or sh
    end
    -- Exact distance readout.
    local dx, dy = me.x - active.cx, me.y - active.cy
    local dist = math.sqrt(dx * dx + dy * dy)
    local inside = dist <= active.radius
    if active.shape == 'cone' and active.actor_heading
       and active.actor_x then
        local ang = math.atan2(me.y - active.actor_y,
                               me.x - active.actor_x)
        local diff = math.abs((ang - active.actor_heading + math.pi)
            % (2 * math.pi) - math.pi)
        inside = inside and diff <= math.rad(active.arc / 2)
    end
    -- Ring / cone outline points on the ground.
    local pts = {}
    if active.shape == 'cone' and active.actor_heading then
        local base = active.actor_heading
        local half = math.rad(active.arc / 2)
        for i = 0, 24 do
            local a = base - half + (2 * half) * i / 24
            pts[#pts + 1] = {active.cx + math.cos(a) * active.radius,
                             active.cy + math.sin(a) * active.radius}
        end
        for _, sgn in ipairs({-1, 1}) do
            local a = base + sgn * half
            for i = 1, 8 do
                local r = active.radius * i / 8
                pts[#pts + 1] = {active.cx + math.cos(a) * r,
                                 active.cy + math.sin(a) * r}
            end
        end
    else
        for i = 0, 95 do
            local a = 2 * math.pi * i / 96
            pts[#pts + 1] = {active.cx + math.cos(a) * active.radius,
                             active.cy + math.sin(a) * active.radius}
        end
    end
    pts[#pts + 1] = {active.cx, active.cy, true} -- center marker
    ensure_dots()
    local r, g, b = 255, 60, 60
    if not inside then r, g, b = 60, 255, 90 end
    for i, d in ipairs(dots) do
        local p = pts[i]
        local sx, sy
        if p then
            sx, sy = project(me, p[1], p[2], active.cz or 0, sw, sh)
        end
        if sx and sx > -40 and sx < sw + 40
           and sy > -40 and sy < sh + 40 then
            -- v1.3.3: no edge clamping - clamped dots drew a false
            -- rectangle at the screen edges and made the ring look
            -- far larger than it is. Off-screen arc just hides.
            local cr, cg, cb = r, g, b
            if p and p[3] then cr, cg, cb = 255, 255, 255 end
            pcall(function()
                d:pos(math.floor(sx - 4), math.floor(sy - 4))
                d:color(230, cr, cg, cb)
                d:visible(true)
            end)
        else
            pcall(function() d:visible(false) end)
        end
    end
    ensure_label()
    if label then
        local verdict = inside and 'DANGER - MOVE' or 'SAFE'
        label.body = string.format('%s  %dy%s  you %.1fy  %s',
            active.name, active.radius,
            active.known and '' or ' approx', dist, verdict)
        pcall(function()
            label:pos(math.floor(sw / 2 - 160), math.floor(sh * 0.62))
            label:visible(true)
        end)
    end
    aoe.last = {dist = dist, inside = inside, name = active.name,
                radius = active.radius, cx = active.cx,
                cy = active.cy, cam_heading = cam_heading,
                me_x = me.x, me_y = me.y}
end

function aoe.clear()
    active = nil
    hide_all()
end

-- //coach aoe [on|off|toggle|demo|ring N|cone N [arc]|clear|
--              cal fov|pitch|cam|rot <value>]
function aoe.command(args, save_fn)
    local sub = args[2] and tostring(args[2]):lower() or ''
    if sub == '' or sub == 'toggle' then
        settings.aoe = not settings.aoe
    elseif sub == 'on' then settings.aoe = true
    elseif sub == 'off' then settings.aoe = false
    elseif sub == 'clear' then
        aoe.clear()
        chat_fn('aoe ring cleared')
        return
    elseif sub == 'demo' or sub == 'ring' or sub == 'cone' then
        settings.aoe = true
        local t = windower.ffxi.get_mob_by_target
            and windower.ffxi.get_mob_by_target('t')
        local me = windower.ffxi.get_player()
        -- v1.3.4: never fall back to the player as ring center.
        -- With no target (or targeting yourself) the old code
        -- anchored the demo ring on you.
        if not t or not t.id or (me and t.id == me.id) then
            chat_fn('aoe demo: target a mob/NPC first ' ..
                '(ring centers on your target, not you)')
            return
        end
        local center_id = t.id
        local radius = tonumber(args[3]) or 15
        local arc = tonumber(args[4]) or 90
        start(sub == 'cone' and 'Cone demo' or 'Ring demo',
            {r = radius, shape = sub == 'cone' and 'cone' or 'ring',
             center = 'mob', arc = arc},
            center_id, center_id, true, 30)
        chat_fn(string.format(
            'aoe %s demo: %dy for 30s - calibrate with ' ..
            '//coach aoe cal fov|pitch|cam|rot <value>',
            sub == 'cone' and 'cone' or 'ring', radius))
        if save_fn then save_fn() end
        return
    elseif sub == 'cal' then
        local key = args[3] and tostring(args[3]):lower() or ''
        local val = tonumber(args[4])
        if settings.aoe_cal[key] ~= nil and val then
            settings.aoe_cal[key] = val
            chat_fn('aoe cal ' .. key .. ' = ' .. val)
        else
            local c = settings.aoe_cal
            chat_fn(string.format(
                'aoe cal: fov %s pitch %s cam %s rot %s',
                c.fov, c.pitch, c.cam, c.rot))
        end
        if save_fn then save_fn() end
        return
    else
        chat_fn('aoe: //coach aoe on|off|demo|ring N|cone N [arc]|' ..
            'clear|cal fov|pitch|cam|rot <value>')
        return
    end
    if not settings.aoe then aoe.clear() end
    if save_fn then save_fn() end
    chat_fn('aoe tracker ' .. (settings.aoe and 'on' or 'off'))
end

aoe.MOVES = MOVES
return aoe
