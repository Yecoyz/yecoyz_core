-- Police dispatch: one export for every yecoyz resource, so a server owner picks the dispatch script once.
--   Core.Dispatch({ title, message, coords, code?, radius?, jobs?, priority?, kind?, blip?, duration? })
-- Sends the alert to the dispatch script in Config.Dispatch.System ('auto' picks the first one running), or else
-- through the core's own alert (a notification and a blip for everyone with the jobs). Always fires the local event
-- 'yecoyz_core:server:dispatch' (resource, data) as well, so any other script can listen.
--
-- Checked against each script's docs (2026-11-24): yecoyz_mdt, ps-dispatch, cd_dispatch, qs-dispatch,
-- rcore_dispatch, lb-tablet.
local S = Core.Server
local cfg = Config.Dispatch or {}

local ORDER = { 'yecoyz_mdt', 'ps-dispatch', 'cd_dispatch', 'qs-dispatch', 'rcore_dispatch', 'lb-tablet' }
local PRIORITY_PS = { high = 1, medium = 2, low = 3 }

local function running(name) return GetResourceState(name) == 'started' end

--- The dispatch script in use, or 'core' (the core's own alert) / 'none'.
function S.GetDispatchSystem()
    local wanted = cfg.System or 'auto'
    if wanted ~= 'auto' then
        if wanted == 'none' or wanted == 'core' then return wanted end
        return running(wanted) and wanted or 'core'
    end
    for i = 1, #ORDER do
        if running(ORDER[i]) then return ORDER[i] end
    end
    return 'core'
end

local function vec(c)
    return vector3((tonumber(c.x) or 0) + 0.0, (tonumber(c.y) or 0) + 0.0, (tonumber(c.z) or 0) + 0.0)
end

local senders = {}

senders['yecoyz_mdt'] = function(d)
    exports.yecoyz_mdt:CreateCall({
        kind = d.kind or 'suspicious', title = d.title, description = d.message, coords = d.coords, radius = d.radius,
    })
end

senders['ps-dispatch'] = function(d)
    -- ps-dispatch's own server event (it skips its per-player rate limit for calls from server scripts).
    TriggerEvent('ps-dispatch:server:notify', {
        message = d.title, information = d.message, code = d.code, codeName = 'yecoyz', icon = 'fas fa-bell',
        priority = PRIORITY_PS[d.priority] or 2, coords = d.coords, jobs = d.jobs,
        alert = { radius = d.radius or 0, sprite = d.blip.sprite, color = d.blip.colour, scale = d.blip.scale,
            length = math.max(1, math.floor(d.duration / 60)), flash = d.priority == 'high' },
    })
end

senders['cd_dispatch'] = function(d)
    TriggerClientEvent('cd_dispatch:AddNotification', -1, {
        job_table = d.jobs, coords = d.coords, title = d.code and (d.code .. ' - ' .. d.title) or d.title,
        message = d.message, flash = d.priority == 'high' and 1 or 0, unique_id = tostring(math.random(0000000, 9999999)),
        sound = 1,
        blip = { sprite = d.blip.sprite, scale = d.blip.scale, colour = d.blip.colour, flashes = d.priority == 'high',
            text = d.title, time = math.max(1, math.floor(d.duration / 60)), radius = d.radius or 0 },
    })
end

senders['qs-dispatch'] = function(d)
    TriggerEvent('qs-dispatch:server:CreateDispatchCall', {
        job = d.jobs, callLocation = d.coords, callCode = { code = d.code or '10-66', snippet = d.title },
        message = d.message, flashes = d.priority == 'high', image = nil,
        blip = { sprite = d.blip.sprite, scale = d.blip.scale, colour = d.blip.colour, flashes = d.priority == 'high',
            text = d.title, time = d.duration * 1000 },
    })
end

senders['rcore_dispatch'] = function(d)
    TriggerEvent('rcore_dispatch:server:sendAlert', {
        code = d.code or '10-66', default_priority = d.priority, coords = d.coords, job = d.jobs,
        text = d.title .. (d.message ~= '' and (': ' .. d.message) or ''), type = 'alerts', blip_time = d.duration,
        blip = { sprite = d.blip.sprite, colour = d.blip.colour, scale = d.blip.scale, text = d.title,
            flashes = d.priority == 'high', radius = d.radius or 0 },
    })
end

senders['lb-tablet'] = function(d)
    exports['lb-tablet']:AddDispatch({
        priority = d.priority, code = d.code or '10-66', title = d.title, description = d.message,
        location = { label = d.title, coords = vector2(d.coords.x, d.coords.y) }, time = d.duration, job = d.jobs,
        blip = { type = (d.radius or 0) > 0 and 'radius' or 'default', sprite = d.blip.sprite, color = d.blip.colour,
            size = d.blip.scale, label = d.title, radius = d.radius },
    })
end

--- The core's own alert: a notification and a blip (with the search area) for everyone with the jobs.
senders.core = function(d)
    local seen = {}
    for i = 1, #d.jobs do
        local ok, list = pcall(S.GetPlayersByJob, d.jobs[i], cfg.OnDutyOnly ~= false)
        for _, src in ipairs(ok and list or {}) do
            if not seen[src] then
                seen[src] = true
                TriggerClientEvent('yecoyz_core:client:dispatch', src, {
                    title = d.title, message = d.message, code = d.code, coords = d.coords, radius = d.radius,
                    blip = d.blip, duration = d.duration, priority = d.priority,
                })
            end
        end
    end
end

--- Sends a police alert. Returns the system it went to, or false.
---@param data table { title, message, coords, code?, radius?, jobs?, priority? 'low'|'medium'|'high', kind?, blip? { sprite, colour, scale }, duration? seconds }
function S.Dispatch(data)
    if type(data) ~= 'table' or type(data.coords) ~= 'table' and type(data.coords) ~= 'vector3' then return false end
    if cfg.Enabled == false then return false end
    local d = {
        title = tostring(data.title or 'Alert'):sub(1, 100), message = tostring(data.message or ''):sub(1, 400),
        code = data.code and tostring(data.code):sub(1, 16) or nil, coords = vec(data.coords),
        radius = tonumber(data.radius), kind = data.kind,
        jobs = type(data.jobs) == 'table' and data.jobs or (type(data.jobs) == 'string' and { data.jobs }) or cfg.Jobs or { 'police' },
        priority = (data.priority == 'high' or data.priority == 'low') and data.priority or 'medium',
        duration = tonumber(data.duration) or cfg.Duration or 300,
    }
    local blip = type(data.blip) == 'table' and data.blip or {}
    local def = cfg.Blip or {}
    d.blip = { sprite = blip.sprite or def.sprite or 161, colour = blip.colour or def.colour or 1, scale = blip.scale or def.scale or 1.0 }

    TriggerEvent('yecoyz_core:server:dispatch', GetInvokingResource() or GetCurrentResourceName(), d)
    local system = S.GetDispatchSystem()
    if system == 'none' then return false end
    local ok, err = pcall(senders[system], d)
    if not ok then
        print(('^3[yecoyz_core:dispatch]^7 %s failed (%s), using the core alert'):format(system, tostring(err)))
        pcall(senders.core, d)
        return 'core'
    end
    return system
end
