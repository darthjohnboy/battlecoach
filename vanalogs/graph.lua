-- VanaLogs graph module v1.13.3
-- FFLogs-style party DPS report, no CDN. Tables render in Lua;
-- chart/timeline data loads ONCE from fight_<character>.json
-- beside the HTML (v1.12.4: buckets used to be stored 3x - in
-- the HTML series, the embedded fight JSON, and the .json file).

local graph = {}

local COLORS = {'#e87fb1','#c2185b','#3f6fd8','#7cb342','#ab47bc',
    '#90caf9','#26a69a','#fdd835','#ff7043','#8d6e63','#5c6bc0',
    '#ec407a','#66bb6a','#ffa726','#29b6f6','#d4e157','#bdbdbd',
    '#f06292'}

local function esc(s)
    s = tostring(s or '')
    return (s:gsub('[&<>"]', {['&']='&amp;',['<']='&lt;',
        ['>']='&gt;',['"']='&quot;'}))
end
local function jesc(s)
    s = tostring(s or '')
    return '"' .. s:gsub('[\\"%c]', function(c)
        if c == '\\' then return '\\\\' end
        if c == '"' then return '\\"' end
        return string.format('\\u%04x', c:byte())
    end) .. '"'
end
local function num(n) return string.format('%.0f', n or 0) end
-- Generic JSON for the v1.10 parse block (nested counters).
local function jval(v)
    local tv = type(v)
    if tv == 'number' then return num(v) end
    if tv == 'boolean' then return v and 'true' or 'false' end
    if tv == 'table' then
        local parts = {}
        for k, val in pairs(v) do
            parts[#parts + 1] = jesc(k) .. ':' .. jval(val)
        end
        return '{' .. table.concat(parts, ',') .. '}'
    end
    return jesc(v)
end
local function pct1(n, d)
    return d and d > 0 and string.format('%.1f%%', n * 100 / d)
        or '-'
end
local function avg1(total, n)
    return n and n > 0 and num(total / n) or '-'
end

-- rows: sorted party entries for a metric
local function rows_for(f, metric, dur)
    local rows, total = {}, 0
    for _, p in pairs(f.party or {}) do
        local amt = (p[metric] or 0)
            + (metric == 'dealt' and (p.dot_est or 0) or 0)
        if amt > 0 or metric == 'dealt' then
            rows[#rows + 1] = {name = p.name, job = p.job,
                sub_job = p.sub_job, job_level = p.job_level,
                sub_job_level = p.sub_job_level, amount = amt,
                active_secs = p.active_secs or 0,
                deaths = p.deaths or 0,
                sc_damage = p.sc_damage or 0,
                dot_est = p.dot_est or 0,
                sc_count = p.sc_count or 0,
                buckets = p[metric .. '_b'] or {}}
            total = total + amt
        end
    end
    table.sort(rows, function(a, b)
        if a.amount ~= b.amount then return a.amount > b.amount end
        return a.name < b.name
    end)
    for i, r in ipairs(rows) do
        r.color = COLORS[((i - 1) % #COLORS) + 1]
        r.pct = total > 0 and r.amount * 100 / total or 0
        r.active = math.min(100, (r.active_secs or 0) * 100 / dur)
        r.dps = r.amount / dur
    end
    return rows, total
end

-- Rolled buckets: v1.12.9 tiered (60s before b._r60, 15s
-- before b._r15, 1s after); legacy b._r = 5s totals. Spread
-- evenly so totals/rolling graph stay right.
local function bucket_width(b, sec)
    if not b then return 1 end
    if b._r60 and sec < b._r60 then return 60 end
    if b._r15 and sec < b._r15 then return 15 end
    if b._r and sec < b._r then return 5 end
    return 1
end
local function bucket_at(b, sec, dur)
    if not b then return 0 end
    local w = bucket_width(b, sec)
    local v = (b[math.floor(sec / w) * w] or 0) / w
    if sec == dur - 1 then
        for k, amt in pairs(b) do
            if type(k) == 'number' and k >= dur then
                v = v + amt
            end
        end
    end
    return v
end
-- v1.12.8 skillchain separation: dealt rows are PERSONAL
-- damage (SC excluded). The Damage Done table adds a
-- Skillchain pseudo-row with the party SC total, share %
-- uses personal+SC as the denominator, and the Total row
-- reconciles personal + SC. "SC closed" is per-player
-- chains closed (amount x count), already inside the
-- Skillchain row - it is not added again.
local function table_html(rows, total, dur, unit,
                          sc_total, sc_count)
    local show_sc = unit == 'DPS'
    sc_total = show_sc and (sc_total or 0) or 0
    sc_count = show_sc and (sc_count or 0) or 0
    local grand = total + sc_total
    local h = {}
    if show_sc then
        h[#h + 1] = '<p class="note">Personal DPS excludes ' ..
            'skillchain damage; includes estimated DoT ticks ' ..
            '(Helix/Dia/Bio/Poison/elemental, labelled est.). ' ..
            'The Skillchain row is the ' ..
            'party total; SC closed is what each player ' ..
            'closed (already in that row).</p>'
    end
    h[#h + 1] = '<table><thead><tr><th>Parse %</th><th>Name</th>' ..
        '<th class="amt">Amount</th>' ..
        (show_sc and '<th>SC closed</th>' or '') ..
        '<th>Active</th><th>' .. unit ..
        '</th><th>Deaths</th></tr></thead><tbody>'
    local maxamt = rows[1] and rows[1].amount or 1
    if sc_total > maxamt then maxamt = sc_total end
    local function amount_cell(amount, color)
        local share = grand > 0 and amount * 100 / grand or 0
        return string.format(
            '<td class="amt"><span class="pct">%.2f%%</span>' ..
            '<span class="barwrap"><span class="bar" ' ..
            'style="width:%.1f%%;background:%s"></span></span>' ..
            '<span class="amtv">%s</span></td>',
            share,
            maxamt > 0 and amount * 100 / maxamt or 0, color,
            num(amount))
    end
    for i, r in ipairs(rows) do
        local parse = grand > 0 and
            math.floor(r.amount * 100 / grand + 0.5) or 0
        h[#h + 1] = string.format(
            '<tr><td class="parse">%d</td>' ..
            '<td class="name" style="color:%s">%s</td>%s' ..
            (show_sc and '<td>%s</td>' or '%s') ..
            '<td>%.2f%%</td><td class="dps">%s</td><td>%d</td></tr>',
            parse, r.color, esc(r.name) ..
                ((r.dot_est or 0) > 0 and
                    (' <span class="note">incl. ' ..
                     num(r.dot_est) .. ' est. DoT</span>') or '') ..
                ((r.job and r.job ~= '') and
                    (' <span class="note">' .. esc(r.job) ..
                     ((r.job_level or 0) > 0 and r.job_level or '') ..
                     ((r.sub_job and r.sub_job ~= '') and
                         ('/' .. esc(r.sub_job) ..
                          ((r.sub_job_level or 0) > 0
                              and r.sub_job_level or '')) or '') ..
                     '</span>') or ''),
            amount_cell(r.amount, r.color) .. '',
            show_sc and (num(r.sc_damage) ..
                ((r.sc_count or 0) > 0
                    and ' x' .. r.sc_count or '')) or '',
            r.active, num(r.dps), r.deaths)
    end
    if show_sc and sc_total > 0 then
        local parse = grand > 0 and
            math.floor(sc_total * 100 / grand + 0.5) or 0
        h[#h + 1] = string.format(
            '<tr><td class="parse">%d</td>' ..
            '<td class="name">Skillchain%s</td>%s' ..
            '<td>-</td><td>-</td>' ..
            '<td class="dps">%s</td><td></td></tr>',
            parse,
            sc_count > 0 and (' x' .. sc_count) or '',
            amount_cell(sc_total, '#bdbdbd'),
            num(sc_total / dur))
    end
    h[#h + 1] = string.format(
        '<tr class="total"><td></td><td>Total</td>' ..
        '<td class="amt"><span class="amtv">%s</span></td>' ..
        (show_sc and '<td>%s</td>' or '%s') ..
        '<td>%ds</td><td class="dps">%s</td><td></td></tr>',
        num(grand),
        show_sc and (num(sc_total) ..
            (sc_count > 0 and (' x' .. sc_count) or '')) or '',
        dur, num(grand / dur))
    h[#h + 1] = '</tbody></table>'
    return table.concat(h, '\n')
end


-- v1.14: fold DoT estimate segments into party dot_est.
-- Ticks land every interval after cast; segment ends at
-- overwrite (end_at), duration cap, or fight duration.
local function apply_dot_est(f, dur)
    for _, p in pairs(f.party or {}) do p.dot_est = 0 end
    local by_name = {}
    for _, p in pairs(f.party or {}) do by_name[p.name] = p end
    for _, seg in ipairs(f.dot_segs or {}) do
        local stop = math.min(seg.end_at or dur,
            (seg.start_at or 0) + (seg.dur or 0), dur)
        local ticks = math.floor(
            math.max(0, stop - (seg.start_at or 0))
            / (seg.interval or 3))
        local p = by_name[seg.who]
        if p and ticks > 0 then
            p.dot_est = (p.dot_est or 0) + ticks * (seg.tick or 0)
            p.dot_detail = p.dot_detail or {}
            p.dot_detail[seg.spell] =
                (p.dot_detail[seg.spell] or 0)
                + ticks * (seg.tick or 0)
        end
    end
end

function graph.html(f, json_name)
    local dur = math.max(1, (f.ended or os.time()) - f.start)
    apply_dot_est(f, dur)
    local dealt, dealt_total = rows_for(f, 'dealt', dur)
    local sc_party_damage = f.sc_party_damage
    local sc_party_count = f.sc_party_count
    if sc_party_damage == nil or sc_party_count == nil then
        sc_party_damage, sc_party_count = 0, 0
        for _, r in ipairs(dealt) do
            sc_party_damage = sc_party_damage
                + (r.sc_damage or 0)
            sc_party_count = sc_party_count + (r.sc_count or 0)
        end
    end
    local taken, taken_total = rows_for(f, 'taken', dur)
    local healed, healed_total = rows_for(f, 'healed', dur)
    local title = esc(f.target_name or 'Fight') ..
        (((f.category == 'High Tier BF' or f.category == 'Ambuscade')
         and f.difficulty)
         and (' [' .. esc(f.difficulty) .. ']') or '')
    local mins = 'Entire Fight ' .. string.format('%d:%02d', math.floor(dur / 60), dur % 60)
    if f.session then
        mins = mins:gsub('Entire Fight', 'Session')
        local st = f.session
        mins = mins .. string.format(
            ' &middot; kills %d (%.0f/hr) &middot; EP %d ' ..
            '(%.0f/hr) &middot; downtime %ds (%.0f%%)',
            st.kills or 0, st.kills_per_hour or 0, st.ep or 0,
            st.ep_per_hour or 0, st.downtime_secs or 0,
            st.downtime_pct or 0)
    end

    -- Deaths tab
    local dh = {'<table><thead><tr><th>Time</th><th>Name</th>' ..
        '<th>Cause</th><th>Death recap (last 15s)</th></tr></thead><tbody>'}
    if #f.deaths == 0 then
        dh[#dh + 1] = '<tr><td colspan="4">No deaths. Clean.</td></tr>'
    end
    for _, d in ipairs(f.deaths) do
        local recap = ''
        if d.recap then
            local parts = {}
            for _, r in ipairs(d.recap) do
                parts[#parts + 1] = esc(r)
            end
            recap = table.concat(parts, '<br>')
        end
        dh[#dh + 1] = string.format('<tr><td>%s</td><td>%s</td>' ..
            '<td>%s</td><td>%s</td></tr>', esc(d.at), esc(d.name),
            esc(d.cause), recap)
    end
    dh[#dh + 1] = '</tbody></table>'

    -- Buffs tab (self + party buffs from the 0x076 cache)
    local bh = {'<p class="note">Buff uptime by player ' ..
        '(trust buffs may not be reported).</p>'}
    local groups = {}
    for who, tbl in pairs(f.party_buffs or {}) do
        groups[#groups + 1] = {who = who, tbl = tbl}
    end
    if #groups == 0 and next(f.buff_secs or {}) then
        groups[1] = {who = 'You', tbl = f.buff_secs}
    end
    table.sort(groups, function(a, b) return a.who < b.who end)
    if #groups == 0 then
        bh[#bh + 1] = '<p>No buff data.</p>'
    end
    for _, g in ipairs(groups) do
    bh[#bh + 1] = '<h3>' .. esc(g.who) .. '</h3>' ..
        '<table><thead><tr><th>Buff</th><th class="amt">Uptime</th>' ..
        '</tr></thead><tbody>'
    local brows = {}
    for name, secs in pairs(g.tbl or {}) do
        brows[#brows + 1] = {name = name, secs = math.min(secs,
            f.sample_secs or dur)}
    end
    table.sort(brows, function(a, b) return a.secs > b.secs end)
    for _, b in ipairs(brows) do
        local p = math.min(100, b.secs * 100 /
            math.max(1, f.sample_secs or dur))
        bh[#bh + 1] = string.format(
            '<tr><td>%s</td><td class="amt">' ..
            '<span class="pct">%.1f%%</span>' ..
            '<span class="barwrap"><span class="bar" ' ..
            'style="width:%.1f%%;background:#7cb342"></span></span>' ..
            '<span class="amtv">%ds</span></td></tr>',
            esc(b.name), p, p, b.secs)
    end
    bh[#bh + 1] = '</tbody></table>'
    end
    -- Debuff uptime by player (v1.9 partyuptime)
    local dgroups = {}
    for who, tbl in pairs(f.party_debuffs or {}) do
        if next(tbl or {}) then
            dgroups[#dgroups + 1] = {who = who, tbl = tbl}
        end
    end
    if #dgroups > 0 then
        bh[#bh + 1] = '<h3>Debuff uptime by player</h3>'
        table.sort(dgroups, function(a, b) return a.who < b.who end)
        for _, g in ipairs(dgroups) do
            bh[#bh + 1] = '<h3>' .. esc(g.who) .. '</h3>' ..
                '<table><thead><tr><th>Debuff</th>' ..
                '<th class="amt">Uptime</th></tr></thead><tbody>'
            local rows = {}
            for name, secs in pairs(g.tbl or {}) do
                rows[#rows + 1] = {name = name,
                    secs = math.min(secs, f.sample_secs or dur)}
            end
            table.sort(rows, function(a, b) return a.secs > b.secs end)
            for _, b in ipairs(rows) do
                local pp = math.min(100, b.secs * 100 /
                    math.max(1, f.sample_secs or dur))
                bh[#bh + 1] = string.format(
                    '<tr><td>%s</td><td class="amt">' ..
                    '<span class="pct">%.1f%%</span>' ..
                    '<span class="barwrap"><span class="bar" ' ..
                    'style="width:%.1f%%;background:#e87fb1">' ..
                    '</span></span><span class="amtv">%ds</span>' ..
                    '</td></tr>', esc(b.name), pp, pp, b.secs)
            end
            bh[#bh + 1] = '</tbody></table>'
        end
    end
    -- WS efficiency tab (v1.9)
    local wh = {'<p class="note">Party weapon skills. TP (and ' ..
        'dmg/1000 TP) is only observable for the recording ' ..
        'character; held = fired at 2000+ TP. Damage, avg ' ..
        'and dmg/1000 TP are personal WS damage only; SC ' ..
        'is shown separately and never added in.</p>'}
    if f.ws_all and #f.ws_all > 0 then
        wh[#wh + 1] = '<table><thead><tr><th>At</th><th>Who</th>' ..
            '<th>WS</th><th>Damage</th><th>SC</th><th>TP</th>' ..
            '<th>dmg/1000TP</th><th>Interval</th></tr></thead><tbody>'
        for _, w in ipairs(f.ws_all) do
            wh[#wh + 1] = string.format(
                '<tr><td>%d:%02d</td><td>%s</td><td>%s%s</td>' ..
                '<td>%d</td><td>%d</td><td>%s</td><td>%s</td>' ..
                '<td>%s</td></tr>',
                math.floor((w.at or 0) / 60), (w.at or 0) % 60,
                esc(w.who or ''), esc(w.name),
                w.miss and ' MISS' or '', w.dmg or 0, w.sc or 0,
                (w.tp or 0) > 0 and tostring(w.tp) or '-',
                (w.tp or 0) > 0 and tostring(math.floor(
                    (w.dmg or 0) / (w.tp / 1000))) or '-',
                w.interval and (w.interval .. 's') or '-')
        end
        wh[#wh + 1] = '</tbody></table>'
    elseif not f.ws or #f.ws == 0 then
        wh[#wh + 1] = '<p>No weapon skills recorded.</p>'
    else
        local tot, held = 0, 0
        for _, w in ipairs(f.ws) do
            tot = tot + (w.dmg or 0) -- personal WS dmg only
            if (w.tp or 0) >= 2000 then held = held + 1 end
        end
        wh[#wh + 1] = string.format(
            '<p>WS x%d &middot; avg %d dmg &middot; %d dmg/1000 TP' ..
            ' &middot; avg TP %.0f &middot; held 2000+ x%d</p>',
            #f.ws, tot / #f.ws,
            (f.ws_tp_sum or 0) > 0
                and tot / (f.ws_tp_sum / 1000) or 0,
            (f.ws_tp_sum or 0) / #f.ws, held)
        wh[#wh + 1] = '<table><thead><tr><th>At</th><th>WS</th>' ..
            '<th>Damage</th><th>SC</th><th>TP</th>' ..
            '<th>dmg/1000TP</th><th>Interval</th></tr></thead><tbody>'
        for _, w in ipairs(f.ws) do
            wh[#wh + 1] = string.format(
                '<tr><td>%d:%02d</td><td>%s%s</td><td>%d</td>' ..
                '<td>%d</td><td>%d</td><td>%d</td><td>%s</td></tr>',
                math.floor((w.at or 0) / 60), (w.at or 0) % 60,
                esc(w.name), w.miss and ' MISS' or '', w.dmg or 0,
                w.sc or 0, w.tp or 0,
                (w.tp or 0) > 0 and (w.dmg or 0)
                    / (w.tp / 1000) or 0,
                w.interval and (w.interval .. 's') or '-')
        end
        wh[#wh + 1] = '</tbody></table>'
    end

    -- Parse tab (v1.10): per-player Parse-style breakdown.
    local ph = {'<p class="note">Per-player parse stats. ' ..
        'Classification adapted from Parse v1.64 by Flippant ' ..
        '(BSD 3-Clause). Ability tally is per target hit. ' ..
        'Multi = swings per round by hand.</p>'}
    local prows = {}
    for _, p in pairs(f.party or {}) do
        if p.parse then prows[#prows + 1] = p end
    end
    table.sort(prows, function(a, b)
        return (a.dealt or 0) > (b.dealt or 0) end)
    if #prows == 0 then
        ph[#ph + 1] = '<p>No parse data (older fight, or ' ..
            '//vana feature parse off).</p>'
    end
    for _, p in ipairs(prows) do
        local pr = p.parse
        ph[#ph + 1] = '<h3>' .. esc(p.name) .. '</h3>'
        local m, r, d = pr.melee, pr.ranged, pr.defense
        ph[#ph + 1] = '<table><thead><tr><th>Stat</th>' ..
            '<th>Melee</th><th>Ranged</th></tr></thead><tbody>' ..
            string.format(
            '<tr><td>Accuracy</td><td>%s (%d/%d)</td>' ..
            '<td>%s (%d/%d)</td></tr>' ..
            '<tr><td>Crit rate</td><td>%s (%d)</td>' ..
            '<td>%s (%d)</td></tr>' ..
            '<tr><td>Avg hit / crit</td><td>%s / %s</td>' ..
            '<td>%s / %s</td></tr>' ..
            '<tr><td>Damage</td><td>%s</td><td>%s</td></tr>',
            pct1(m.hit, m.hit + m.miss), m.hit, m.hit + m.miss,
            pct1(r.hit, r.hit + r.miss), r.hit, r.hit + r.miss,
            pct1(m.crit, m.hit), m.crit,
            pct1(r.crit, r.hit), r.crit,
            avg1(m.damage, m.hit),
            avg1(m.crit_damage, m.crit),
            avg1(r.damage, r.hit),
            avg1(r.crit_damage, r.crit),
            num(m.damage), num(r.damage)) ..
            '</tbody></table>'
        local function multi_line(label, mm)
            local counts = {}
            for n = 1, 8 do
                local c = mm.counts[tostring(n)] or 0
                if c > 0 then
                    counts[#counts + 1] = n .. 'x:' .. c
                end
            end
            return string.format(
                '%s %.2f/round (%d rounds, %d swings) %s',
                label,
                mm.rounds > 0 and mm.swings / mm.rounds or 0,
                mm.rounds, mm.swings,
                table.concat(counts, ' '))
        end
        ph[#ph + 1] = '<p>' ..
            multi_line('Multi main', pr.multi_main) .. '<br>' ..
            multi_line('Multi off', pr.multi_off) .. '</p>'
        ph[#ph + 1] = string.format(
            '<p>Add. effect %s x%d &middot; Spike/counter %s ' ..
            'x%d &middot; Skillchain %s x%d</p>',
            num(pr.add_effect.damage), pr.add_effect.tally,
            num(pr.spike.damage), pr.spike.tally,
            num(pr.skillchain.damage), pr.skillchain.tally)
        if d.incoming > 0 then
            ph[#ph + 1] = string.format(
                '<p>Defense: incoming %d &middot; evade %s ' ..
                '(%d) &middot; parry %s (%d) &middot; block ' ..
                '%s (%d) &middot; intimidate %d &middot; ' ..
                'absorb %d &middot; retaliation %d/%d (%s ' ..
                'dmg)</p>',
                d.incoming, pct1(d.evade, d.incoming), d.evade,
                pct1(d.parry, d.incoming - d.evade), d.parry,
                pct1(d.block,
                    d.incoming - d.evade - d.parry), d.block,
                d.intimidate, d.absorb, d.retaliation,
                d.retaliation_denom,
                num(d.retaliation_damage))
        end
        for _, cat in ipairs({
                {'Weapon Skills', pr.ws},
                {'Job Abilities', pr.ja},
                {'Spells', pr.spell},
                {'Magic Bursts', pr.mb}}) do
            local label, bucket = cat[1], cat[2]
            if bucket.tally > 0 then
                ph[#ph + 1] = '<h4>' .. label .. '</h4>' ..
                    '<table><thead><tr><th>Ability</th>' ..
                    '<th>Uses</th><th>Damage</th><th>Avg</th>' ..
                    '<th>Max</th><th>Miss</th></tr></thead>' ..
                    '<tbody>'
                local arows = {}
                for name, a in pairs(bucket.abilities) do
                    arows[#arows + 1] = {name = name, a = a}
                end
                table.sort(arows, function(x, y)
                    return x.a.damage > y.a.damage end)
                for _, row in ipairs(arows) do
                    local a = row.a
                    ph[#ph + 1] = string.format(
                        '<tr><td>%s</td><td>%d</td><td>%s</td>' ..
                        '<td>%s</td><td>%s</td><td>%d</td></tr>',
                        esc(row.name), a.tally, num(a.damage),
                        avg1(a.damage, a.tally - a.miss),
                        num(a.max), a.miss)
                end
                ph[#ph + 1] = '</tbody></table>'
            end
        end
        if pr.enfeeble.land + pr.enfeeble.resist > 0 then
            ph[#ph + 1] = '<h4>Enfeebles</h4><table><thead>' ..
                '<tr><th>Spell</th><th>Landed</th>' ..
                '<th>Resisted</th><th>Land %</th></tr>' ..
                '</thead><tbody>'
            for name, e in pairs(pr.enfeeble.abilities) do
                ph[#ph + 1] = string.format(
                    '<tr><td>%s</td><td>%d</td><td>%d</td>' ..
                    '<td>%s</td></tr>', esc(name), e.land,
                    e.resist, pct1(e.land, e.land + e.resist))
            end
            ph[#ph + 1] = '</tbody></table>'
        end
    end

    local tpl = [==[<!DOCTYPE html>
<html><head><meta charset="utf-8">
<title>VanaLogs - __TITLE__</title>
<style>
body{background:#111;color:#ddd;font-family:Segoe UI,Arial,sans-serif;margin:0}
header{background:#0d2133;padding:14px 20px}
header h1{margin:0;font-size:22px;color:#fff}
header .sub{color:#7ee787;font-size:14px}
nav{background:#1a1a1a;padding:8px 20px;border-bottom:1px solid #333}
nav button{background:none;border:0;color:#aaa;font-size:15px;
 padding:6px 12px;cursor:pointer}
nav button.on{color:#fff;border-bottom:2px solid #7ec8f7}
main{padding:16px 20px;max-width:1280px;margin:auto}
.legend{font-size:13px;margin:6px 0}
.legend span{cursor:pointer;margin-right:14px;color:#888}
.legend span.on{color:#ddd}
canvas{width:100%;height:340px;background:#161616;border:1px solid #2a2a2a}
table{width:100%;border-collapse:collapse;margin-top:14px;font-size:14px}
th{color:#999;text-align:left;padding:6px 8px;border-bottom:1px solid #333}
td{padding:5px 8px;border-bottom:1px solid #222}
.parse{color:#e87fb1;text-align:center}
.amt{width:46%}
.pct{display:inline-block;width:64px}
.barwrap{display:inline-block;width:55%;height:16px;background:#222;
 vertical-align:middle;margin-right:8px}
.bar{display:block;height:16px}
.dps{color:#b7e07a}
tr.total td{font-weight:bold;border-top:2px solid #444}
.note{color:#999}
footer{color:#666;font-size:12px;padding:12px 20px}
</style></head><body>
<header><h1>__TITLE__</h1>
<div class="sub">__MINS__ &middot; VanaLogs party parse</div>
</header>
<nav id="tabs">
<button data-t="dealt" class="on">Damage Done</button>
<button data-t="taken">Damage Taken</button>
<button data-t="healed">Healing</button>
<button data-t="deaths">Deaths</button>
<button data-t="buffs">Buffs</button>
<button data-t="ws">WS</button>
<button data-t="parse">Parse</button>
<button data-t="timeline">Timeline</button>
</nav>
<main>
<div id="graphwrap">
<div class="legend" id="legend"></div>
<canvas id="cv" width="1240" height="340"></canvas>
</div>
<div id="tab-dealt">__DEALT_TABLE__</div>
<div id="tab-taken" style="display:none">__TAKEN_TABLE__</div>
<div id="tab-healed" style="display:none">__HEALED_TABLE__</div>
<div id="tab-deaths" style="display:none">__DEATHS_TABLE__</div>
<div id="tab-buffs" style="display:none">__BUFFS_TABLE__</div>
<div id="tab-ws" style="display:none">__WS_TABLE__</div>
<div id="tab-parse" style="display:none">__PARSE_TABLE__</div>
<div id="tab-timeline" style="display:none"></div>
<div id="loadbox" style="display:none;margin-top:18px;border-top:1px solid #333;padding-top:12px">
<h3>Load fight data</h3>
<p class="note">Chart data lives in the fight JSON beside this file. Your browser blocked reading it directly (file:// restriction) - pick it here:</p>
<input type="file" id="fightfile" accept=".json,application/json">
</div>
<div id="comparebox" style="margin-top:18px;border-top:1px solid #333;padding-top:12px">
<h3>Compare another fight</h3>
<p class="note">Upload a second fight.json (e.g. last Aminon kill) - total DPS overlay + per-player deltas. Kill speed = duration + total DPS.</p>
<input type="file" id="cmpfile" accept=".json,application/json">
<div id="cmpout"></div></div>
</main>
<footer>Battle logs and coaching for Final Fantasy XI &middot;
Graph = 10s rolling DPS per second bucket. Click legend names to
toggle lines. Active = seconds dealing/healing damage.</footer>
<script>
var DATA={dur:0,dealt:[],taken:[],healed:[]};
var FIGHT={duration:0,party:[],phases:[],events:[],boss_hp:[]};
var JSON_NAME=__JSON_NAME__; var CMP=null;
var COLORS=['#e87fb1','#c2185b','#3f6fd8','#7cb342','#ab47bc',
 '#90caf9','#26a69a','#fdd835','#ff7043','#8d6e63','#5c6bc0',
 '#ec407a','#66bb6a','#ffa726','#29b6f6','#d4e157','#bdbdbd',
 '#f06292'];
function buildData(){
 var out={dur:FIGHT.duration||0};
 ['dealt','taken','healed'].forEach(function(metric){
  var rows=(FIGHT.party||[]).filter(function(p){
   return (p[metric]||0)>0||metric=='dealt';})
   .slice().sort(function(a,b){
    return (b[metric]||0)-(a[metric]||0)
     ||String(a.name).localeCompare(String(b.name));});
  var tot=[];for(var s=0;s<out.dur;s++){var v=0;
   rows.forEach(function(p){v+=(p[metric+'_b']||[])[s]||0;});
   tot.push(v);}
  var series=[{name:'Total',color:'#7ec8f7',data:tot}];
  rows.forEach(function(p,i){var d=[];
   for(var s=0;s<out.dur;s++)d.push((p[metric+'_b']||[])[s]||0);
   series.push({name:p.name,
    color:COLORS[i%COLORS.length],data:d});});
  out[metric]=series;});
 return out;}
function loadFight(o){FIGHT=o;DATA=buildData();draw();}
fetch(JSON_NAME).then(function(r){
 if(!r.ok)throw new Error(r.status);return r.json();})
 .then(loadFight).catch(function(){
  document.getElementById('loadbox').style.display='';});
document.getElementById('fightfile').onchange=function(){
 var file=this.files[0];if(!file)return;
 file.text().then(function(t){loadFight(JSON.parse(t));
  document.getElementById('loadbox').style.display='none';});};
var cur='dealt', shown={};
function rolling(d){var o=[],s=0;for(var i=0;i<d.length;i++){s+=d[i];
 if(i>=10)s-=d[i-10];o.push(s/Math.min(10,i+1));}return o;}
function fmtT(s){return Math.floor(s/60)+':'+('0'+(s%60)).slice(-2);}
function draw(){
 var series=DATA[cur]||[],cv=document.getElementById('cv'),
 ctx=cv.getContext('2d'),W=cv.width,H=cv.height,
 L=64,R=16,T=14,B=30;
 ctx.clearRect(0,0,W,H);
 var lines=series.map(function(s){return{name:s.name,color:s.color,
   d:rolling(s.data)};});
 var max=1;if(CMP)rolling(CMP.total_b||[]).forEach(function(v){if(v>max)max=v;});lines.forEach(function(l){if(shown[cur+':'+l.name]===false)return;
   l.d.forEach(function(v){if(v>max)max=v;});});
 ctx.strokeStyle='#333';ctx.fillStyle='#888';ctx.font='12px Segoe UI';
 for(var g=0;g<=4;g++){var y=T+(H-T-B)*g/4,v=max*(1-g/4);
  ctx.beginPath();ctx.moveTo(L,y);ctx.lineTo(W-R,y);ctx.stroke();
  ctx.fillText(v>=1000?Math.round(v/100)/10+'k':Math.round(v),8,y+4);}
 var step=DATA.dur>240?60:(DATA.dur>90?30:10);
 for(var t=0;t<=DATA.dur;t+=step){var x=L+(W-L-R)*t/Math.max(1,DATA.dur);
  ctx.fillText(fmtT(t),x-12,H-8);}
 (FIGHT.phases||[]).forEach(function(ph){var x=L+(W-L-R)*ph.at/Math.max(1,DATA.dur);
  ctx.strokeStyle='#fdd835';ctx.setLineDash([4,4]);ctx.beginPath();
  ctx.moveTo(x,T);ctx.lineTo(x,H-B);ctx.stroke();ctx.setLineDash([]);
  ctx.fillStyle='#fdd835';ctx.fillText(ph.name,x+3,T+12);ctx.fillStyle='#888';});
 if(CMP&&cur=='dealt'){var cd=rolling(CMP.total_b||[]);
  ctx.strokeStyle='#ffffff';ctx.setLineDash([6,4]);ctx.lineWidth=1.6;ctx.beginPath();
  cd.forEach(function(v,i){var x=L+(W-L-R)*i/Math.max(1,DATA.dur-1),
   y=T+(H-T-B)*(1-v/max);i?ctx.lineTo(x,y):ctx.moveTo(x,y);});
  ctx.stroke();ctx.setLineDash([]);}
 if(FIGHT.boss_hp&&FIGHT.boss_hp.length){ctx.strokeStyle='#ff8a8a';
  ctx.setLineDash([3,3]);ctx.lineWidth=1.6;ctx.beginPath();
  FIGHT.boss_hp.forEach(function(p,i){var x=L+(W-L-R)*p.at/Math.max(1,DATA.dur),
   y=T+(H-T-B)*(1-p.hpp/100);i?ctx.lineTo(x,y):ctx.moveTo(x,y);});
  ctx.stroke();ctx.setLineDash([]);ctx.fillStyle='#ff8a8a';
  ctx.fillText('Boss HP%',W-R-64,T+12);ctx.fillStyle='#888';}
 lines.forEach(function(l){
  if(shown[cur+':'+l.name]===false)return;
  ctx.strokeStyle=l.color;ctx.lineWidth=l.name=='Total'?2.2:1.4;
  ctx.beginPath();
  l.d.forEach(function(v,i){var x=L+(W-L-R)*i/Math.max(1,DATA.dur-1),
   y=T+(H-T-B)*(1-v/max);i?ctx.lineTo(x,y):ctx.moveTo(x,y);});
  ctx.stroke();});
 var lg=document.getElementById('legend');lg.innerHTML='';
 series.forEach(function(s){var el=document.createElement('span');
  var on=shown[cur+':'+s.name]!==false;
  el.className=on?'on':'';el.style.color=on?s.color:'#666';
  el.textContent='- '+s.name;
  el.onclick=function(){shown[cur+':'+s.name]=!on;draw();};
  lg.appendChild(el);});
}
document.getElementById('tabs').addEventListener('click',function(e){
 if(e.target.tagName!='BUTTON')return;
 var t=e.target.getAttribute('data-t');
 var btns=this.querySelectorAll('button');
 for(var i=0;i<btns.length;i++)btns[i].className=
   btns[i]==e.target?'on':'';
 ['dealt','taken','healed','deaths','buffs','ws','parse','timeline'].forEach(function(k){
  document.getElementById('tab-'+k).style.display=k==t?'':'none';});
 document.getElementById('graphwrap').style.display=
  (t=='deaths'||t=='buffs'||t=='ws'||t=='parse'||t=='timeline')?'none':'';
 if(t=='timeline')renderTimeline();
 if(DATA[t]){cur=t;draw();}
});
function idleGaps(p){var gaps=[],start=null;
 for(var s=0;s<FIGHT.duration;s++){var v=(p.dealt_b||[])[s]||0;
  if(v<=0&&start===null)start=s;
  if((v>0||s==FIGHT.duration-1)&&start!==null){var end=v>0?s:s+1;
   if(end-start>=5)gaps.push(fmtT(start)+'-'+fmtT(end)+' ('+(end-start)+'s)');
   start=null;}}
 return gaps;}
function renderTimeline(){
 var h='<h3>Phases</h3>';
 if(!(FIGHT.phases||[]).length)h+='<p class="note">No phase markers. In game: //vana phase Aminon 75% (any label) at each phase change.</p>';
 else{h+='<table><tr><th>At</th><th>Phase</th><th>Phase DPS (to next)</th></tr>';
  FIGHT.phases.forEach(function(ph,i){
   var end=i+1<FIGHT.phases.length?FIGHT.phases[i+1].at:FIGHT.duration,tot=0;
   (FIGHT.party||[]).forEach(function(p){for(var s=ph.at;s<end;s++)tot+=(p.dealt_b||[])[s]||0;});
   h+='<tr><td>'+fmtT(ph.at)+'</td><td>'+ph.name+'</td><td>'+Math.round(tot/Math.max(1,end-ph.at))+'</td></tr>';});
  h+='</table>';}
 h+='<h3>Idle gaps per player (5s+ no damage)</h3><table><tr><th>Name</th><th>Gaps</th></tr>';
 (FIGHT.party||[]).forEach(function(p){var g=idleGaps(p);
  h+='<tr><td>'+p.name+'</td><td>'+(g.length?g.join(', '):'none')+'</td></tr>';});
 h+='</table><h3>Mechanic timeline (WS / skillchains / mechanics / dispels / spikes / deaths)</h3><table><tr><th>At</th><th>Kind</th><th>Who</th><th>Detail</th><th>Amount</th></tr>';
 (FIGHT.events||[]).forEach(function(ev){
  var cls=ev.kind=='ws'?' style="color:#7ec8f7"':ev.kind=='skillchain'?' style="color:#ffd27e"':'';
  var det=ev.detail+(ev.kind=='ws'&&ev.tp?' (TP '+ev.tp+')':'');
  h+='<tr'+cls+'><td>'+fmtT(ev.at)+'</td><td>'+ev.kind+'</td><td>'+ev.who+'</td><td>'+det+'</td><td>'+(ev.amt||'')+'</td></tr>';});
 if(!(FIGHT.events||[]).length)h+='<tr><td colspan="5">No timeline events recorded.</td></tr>';
 h+='</table>';
 document.getElementById('tab-timeline').innerHTML=h;
}
document.getElementById('cmpfile').onchange=function(){
 var file=this.files[0];if(!file)return;
 file.text().then(function(t){try{var o=JSON.parse(t);
  var tb=[];for(var s=0;s<o.duration;s++){var v=0;
   (o.party||[]).forEach(function(p){v+=(p.dealt_b||[])[s]||0;});tb.push(v);}
  CMP={data:o,total_b:tb};
  var curTot=0;(FIGHT.party||[]).forEach(function(p){curTot+=p.dealt||0;});
  var cmpTot=0;(o.party||[]).forEach(function(p){cmpTot+=p.dealt||0;});
  var h='<p>Kill speed: this '+fmtT(FIGHT.duration)+' ('+Math.round(curTot/FIGHT.duration)+
   ' DPS) vs compare '+fmtT(o.duration)+' ('+Math.round(cmpTot/o.duration)+' DPS), delta '+
   (FIGHT.duration-o.duration)+'s. White dashed = compare total.</p>';
  h+='<table><tr><th>Name</th><th>This DPS</th><th>Compare DPS</th><th>Delta</th></tr>';
  var byName={};(o.party||[]).forEach(function(p){byName[p.name]=p;});
  (FIGHT.party||[]).forEach(function(p){var c=byName[p.name];
   var a=p.dealt/FIGHT.duration,b=c?c.dealt/o.duration:0;
   h+='<tr><td>'+p.name+'</td><td>'+Math.round(a)+'</td><td>'+(c?Math.round(b):'-')+
    '</td><td>'+(c?Math.round(a-b):'-')+'</td></tr>';});
  h+='</table>';
  document.getElementById('cmpout').innerHTML=h;draw();
 }catch(e){document.getElementById('cmpout').innerHTML='<p class="note">'+e.message+'</p>';}});
};
draw();
</script></body></html>
]==]
    tpl = tpl:gsub('__TITLE__', title)
    tpl = tpl:gsub('__MINS__', mins)
    tpl = tpl:gsub('__DEALT_TABLE__', function()
        return table_html(dealt, dealt_total, dur, 'DPS',
            sc_party_damage, sc_party_count) end)
    tpl = tpl:gsub('__TAKEN_TABLE__', function()
        return table_html(taken, taken_total, dur, 'Taken/s') end)
    tpl = tpl:gsub('__HEALED_TABLE__', function()
        return table_html(healed, healed_total, dur, 'HPS') end)
    tpl = tpl:gsub('__DEATHS_TABLE__', function()
        return table.concat(dh, '\n') end)
    tpl = tpl:gsub('__BUFFS_TABLE__', function()
        return table.concat(bh, '\n') end)
    tpl = tpl:gsub('__WS_TABLE__', function()
        return table.concat(wh, '\n') end)
    tpl = tpl:gsub('__PARSE_TABLE__', function()
        return table.concat(ph, '\n') end)
    tpl = tpl:gsub('__JSON_NAME__', function()
        return jesc(json_name or 'fight.json') end)
    return tpl
end

-- Fight JSON for the VanaLogs site charts page.
function graph.json(f)
    local dur = math.max(1, (f.ended or os.time()) - f.start)
    apply_dot_est(f, dur)
    local function buckets(b)
        local d = {}
        for sec = 0, dur - 1 do
            local w = bucket_width(b, sec)
            local v
            if w > 1 then
                -- integer-exact: remainder on first seconds
                local total = b[math.floor(sec / w) * w] or 0
                local base = math.floor(total / w)
                v = base + (sec % w < total - base * w and 1 or 0)
            else
                v = bucket_at(b, sec, dur)
            end
            if sec == dur - 1 and w > 1 then
                for k, amt in pairs(b) do
                    if type(k) == 'number' and k >= dur then
                        v = v + amt
                    end
                end
            end
            d[#d + 1] = num(v)
        end
        return '[' .. table.concat(d, ',') .. ']'
    end
    local party = {}
    for _, p in pairs(f.party or {}) do
        party[#party + 1] = string.format(
            '{"name":%s,"job":%s,"sub_job":%s,"job_level":%s,' ..
            '"sub_job_level":%s,"dealt":%s,"taken":%s,"healed":%s,' ..
            '"sc_damage":%s,"sc_count":%s,"dot_est":%s,' ..
            '"dot_detail":%s,"pet":%s,' ..
            '"active_secs":%s,"deaths":%s,"parse":%s,' ..
            '"dealt_b":%s,"taken_b":%s,"healed_b":%s}',
            jesc(p.name), jesc(p.job or ''), jesc(p.sub_job or ''),
            num(p.job_level), num(p.sub_job_level),
            num(p.dealt), num(p.taken), num(p.healed),
            num(p.sc_damage), num(p.sc_count), num(p.dot_est),
            p.dot_detail and jval(p.dot_detail) or 'null',
            p.pet and 'true' or 'false',
            num(p.active_secs), num(p.deaths),
            p.parse and jval(p.parse) or 'null',
            buckets(p.dealt_b),
            buckets(p.taken_b), buckets(p.healed_b))
    end
    local deaths = {}
    for _, d in ipairs(f.deaths or {}) do
        local recap = {}
        for _, r in ipairs(d.recap or {}) do
            recap[#recap + 1] = jesc(r)
        end
        deaths[#deaths + 1] = string.format(
            '{"at":%s,"name":%s,"cause":%s,"recap":[%s]}',
            jesc(d.at), jesc(d.name), jesc(d.cause),
            table.concat(recap, ','))
    end
    local buff_cap = f.sample_secs or dur
    local buffs = {}
    for name, secs in pairs(f.buff_secs or {}) do
        buffs[#buffs + 1] = jesc(name) .. ':' ..
            num(math.min(secs, buff_cap))
    end
    local party_buffs = {}
    for who, tbl in pairs(f.party_buffs or {}) do
        local inner = {}
        for name, secs in pairs(tbl) do
            inner[#inner + 1] = jesc(name) .. ':' ..
                num(math.min(secs, buff_cap))
        end
        if #inner > 0 then
            party_buffs[#party_buffs + 1] = jesc(who) ..
                ':{' .. table.concat(inner, ',') .. '}'
        end
    end
    local function buff_groups(src)
        local out = {}
        for who, tbl in pairs(src or {}) do
            local inner = {}
            for name, secs in pairs(tbl or {}) do
                inner[#inner + 1] = jesc(name) .. ':' ..
                    num(math.min(secs, buff_cap))
            end
            if #inner > 0 then
                out[#out + 1] = jesc(who) .. ':{' ..
                    table.concat(inner, ',') .. '}'
            end
        end
        return table.concat(out, ',')
    end
    local boss_hp = {}
    for _, p in ipairs(f.boss_hp or {}) do
        boss_hp[#boss_hp + 1] = string.format(
            '{"at":%s,"hpp":%s,"name":%s}',
            num(p.at), num(p.hpp), jesc(p.name or ''))
    end
    local ws_list, ws_tot, ws_held = {}, 0, 0
    for _, w in ipairs(f.ws or {}) do
        ws_tot = ws_tot + (w.dmg or 0) -- personal only
        if (w.tp or 0) >= 2000 then ws_held = ws_held + 1 end
        ws_list[#ws_list + 1] = string.format(
            '{"at":%s,"name":%s,"dmg":%s,"sc":%s,"tp":%s,' ..
            '"miss":%s,"interval":%s}',
            num(w.at), jesc(w.name), num(w.dmg), num(w.sc),
            num(w.tp), w.miss and 'true' or 'false',
            w.interval and num(w.interval) or 'null')
    end
    local ws_eff = string.format(
        '{"count":%s,"misses":%s,"total":%s,"avg_dmg":%.1f,' ..
        '"avg_tp":%.1f,"dmg_per_1000tp":%.1f,"held_2000":%s,' ..
        '"list":[%s]}',
        num(#(f.ws or {})), num(f.ws_miss), num(ws_tot),
        #(f.ws or {}) > 0 and ws_tot / #f.ws or 0,
        #(f.ws or {}) > 0 and (f.ws_tp_sum or 0) / #f.ws or 0,
        (f.ws_tp_sum or 0) > 0 and ws_tot / (f.ws_tp_sum / 1000) or 0,
        num(ws_held), table.concat(ws_list, ','))
    local ws_all = {}
    for _, w in ipairs(f.ws_all or {}) do
        ws_all[#ws_all + 1] = string.format(
            '{"at":%s,"who":%s,"name":%s,"dmg":%s,"sc":%s,' ..
            '"tp":%s,"miss":%s,"interval":%s}',
            num(w.at), jesc(w.who or ''), jesc(w.name),
            num(w.dmg), num(w.sc), num(w.tp),
            w.miss and 'true' or 'false',
            w.interval and num(w.interval) or 'null')
    end
    local feat = {}
    for k, v in pairs(f.features or {}) do
        feat[#feat + 1] = jesc(k) .. ':' .. (v and 'true' or 'false')
    end
    local phases = {}
    for _, ph in ipairs(f.phases or {}) do
        phases[#phases + 1] = string.format('{"at":%s,"name":%s}',
            num(ph.at), jesc(ph.name))
    end
    local events = {}
    for _, ev in ipairs(f.graph_events or {}) do
        events[#events + 1] = string.format(
            '{"at":%s,"kind":%s,"who":%s,"detail":%s,"amt":%s,"tp":%s,"hits":%s}',
            num(ev.at), jesc(ev.kind), jesc(ev.who),
            jesc(ev.detail), num(ev.amt), num(ev.tp),
            num(ev.hits or 1))
    end
    local session = 'null'
    if f.session then
        local st = f.session
        session = string.format(
            '{"kills":%s,"kills_per_hour":%.1f,"ep":%s,' ..
            '"ep_per_hour":%.1f,"downtime_secs":%s,' ..
            '"downtime_pct":%.1f,"longest_gap_secs":%s,' ..
            '"active_secs":%s,"top_mob":%s,"top_mob_kills":%s,' ..
            '"sc_separate":true,"sc_damage":%s,"sc_count":%s}',
            num(st.kills), st.kills_per_hour or 0, num(st.ep),
            st.ep_per_hour or 0, num(st.downtime_secs),
            st.downtime_pct or 0, num(st.longest_gap_secs),
            num(st.active_secs), jesc(st.top_mob or ''),
            num(st.top_mob_kills),
            num(st.sc_damage or f.sc_party_damage),
            num(st.sc_count or f.sc_party_count))
    end
    local jobs = {}
    for who, info in pairs(f.jobs or {}) do
        if type(info) == 'table' and info.job then
            jobs[#jobs + 1] = string.format(
                '%s:{"job":%s,"sub_job":%s,"job_level":%s,' ..
                '"sub_job_level":%s}',
                jesc(who), jesc(info.job or ''),
                jesc(info.sub_job or ''), num(info.job_level),
                num(info.sub_job_level))
        end
    end
    -- v1.12.8: party dealt is personal; skillchains ride
    -- separately so the site never folds SC into a player.
    local sc_party_damage = f.sc_party_damage
    local sc_party_count = f.sc_party_count
    if sc_party_damage == nil or sc_party_count == nil then
        sc_party_damage, sc_party_count = 0, 0
        for _, p in pairs(f.party or {}) do
            sc_party_damage = sc_party_damage
                + (p.sc_damage or 0)
            sc_party_count = sc_party_count + (p.sc_count or 0)
        end
    end
    local sj = f.self_job or {}
    local self_job = string.format(
        '{"name":%s,"job":%s,"sub_job":%s,"job_level":%s,' ..
        '"sub_job_level":%s}',
        jesc(sj.name or ''), jesc(sj.job or ''),
        jesc(sj.sub_job or ''), num(sj.job_level),
        num(sj.sub_job_level))
    return string.format(
        '{"version":1,"uploader":%s,"target":%s,"category":%s,"zone":%s,' ..
        '"difficulty":%s,' ..
        '"duration":%d,"started":%d,"session":%s,' ..
        '"sc_separate":true,"sc_damage":%s,"sc_count":%s,' ..
        '"sample_secs":%s,"party":[%s],"deaths":[%s],"buffs":{%s},' ..
        '"party_buffs":{%s},"party_debuffs":{%s},' ..
        '"boss_hp":[%s],"boss_name":%s,"ws_efficiency":%s,' ..
        '"ws_all":[%s],' ..
        '"features":{%s},' ..
        '"phases":[%s],"events":[%s],"self_job":%s,"jobs":{%s}}',
        jesc(f.uploader or (f.self_job and f.self_job.name) or ''),
        jesc(f.target_name or 'Fight'), jesc(f.category or 'Other'),
        jesc(f.zone or ''),
        jesc((f.category == 'High Tier BF'
            or f.category == 'Ambuscade') and f.difficulty or ''),
        dur, f.start or 0, session,
        num(sc_party_damage), num(sc_party_count),
        num(f.sample_secs or dur), table.concat(party, ','),
        table.concat(deaths, ','), table.concat(buffs, ','),
        table.concat(party_buffs, ','),
        buff_groups(f.party_debuffs),
        table.concat(boss_hp, ','), jesc(f.boss_name or ''),
        ws_eff, table.concat(ws_all, ','),
        table.concat(feat, ','),
        table.concat(phases, ','), table.concat(events, ','),
        self_job, table.concat(jobs, ','))
end

return graph
