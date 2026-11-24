-- Logs: one export every yecoyz resource writes to, so a server owner sets up logging once.
--   Core.Log(source, event, message, data?)  (server; source may be nil for things no player did)
-- Where they go is Config.Logs: Discord webhooks (sent in batches so Discord's rate limit isn't hit), the server
-- console, and always the local event 'yecoyz_core:server:log' (resource, source, event, message, data, player) for
-- any other logging script to pick up.
--
-- Webhooks are best kept out of files that get shared: the convars yecoyz_logs_webhook (all resources) and
-- yecoyz_logs_webhook_<resource> (one resource) win over the config.
local S = Core.Server
local cfg = Config.Logs or {}

local MAX_EVENT = 48
local MAX_MESSAGE = 1000
local MAX_FIELDS = 12
local FLUSH_EVERY = 2000
local PER_MESSAGE = 10 -- embeds per Discord message (Discord's maximum)

local queues = {} -- [webhook] = { embeds }
local flushing = false

local function clip(s, n)
    s = tostring(s or '')
    if #s > n then return s:sub(1, n - 3) .. '...' end
    return s
end

--- The webhook for a resource: convar for the resource, config for the resource, convar for all, config for all.
local function webhookFor(resource)
    local own = GetConvar('yecoyz_logs_webhook_' .. resource, '')
    if own ~= '' then return own end
    local per = cfg.Webhooks and cfg.Webhooks[resource]
    if per and per ~= '' then return per end
    local all = GetConvar('yecoyz_logs_webhook', '')
    if all ~= '' then return all end
    if cfg.Webhook and cfg.Webhook ~= '' then return cfg.Webhook end
    return nil
end

--- Who did it, for the log: name, server id and character identifier (nil when no player).
local function playerInfo(source)
    source = tonumber(source)
    if not source or source <= 0 then return nil end
    local name = GetPlayerName(source)
    if not name then return { id = source } end
    local ok, identifier = pcall(S.GetIdentifier, source)
    local okName, full = pcall(S.GetFullName, source)
    return {
        id = source, name = name, identifier = ok and identifier or nil, character = okName and full or nil,
        license = GetPlayerIdentifierByType and GetPlayerIdentifierByType(source, 'license') or nil,
    }
end

local function fieldValue(v)
    if type(v) == 'table' then
        local ok, s = pcall(json.encode, v)
        return clip(ok and s or tostring(v), 200)
    end
    return clip(v, 200)
end

--- Builds the Discord embed for one log line (kept separate so it can be tested).
local function buildEmbed(resource, event, message, data, player)
    local fields = {}
    if player then
        local who = player.character and ('%s (%s)'):format(player.character, player.name or '?') or (player.name or '?')
        fields[#fields + 1] = { name = 'Player', value = ('%s · id %s'):format(who, player.id), inline = false }
        if player.identifier then fields[#fields + 1] = { name = 'Character', value = clip(player.identifier, 100), inline = true } end
        if player.license then fields[#fields + 1] = { name = 'License', value = clip(player.license, 100), inline = true } end
    end
    if type(data) == 'table' then
        local keys = {}
        for k in pairs(data) do keys[#keys + 1] = tostring(k) end
        table.sort(keys)
        for i = 1, #keys do
            if #fields >= MAX_FIELDS then break end
            local v = data[keys[i]]
            if v == nil then v = data[tonumber(keys[i])] end
            fields[#fields + 1] = { name = clip(keys[i], 64), value = fieldValue(v), inline = true }
        end
    end
    local color = (cfg.Colors and (cfg.Colors[event] or cfg.Colors[resource])) or cfg.Color or 0x8C7B52
    return {
        title = clip(('%s · %s'):format(resource, event), 240),
        description = clip(message, MAX_MESSAGE),
        color = color,
        fields = fields,
        timestamp = os.date('!%Y-%m-%dT%H:%M:%SZ'),
    }
end

local function flush()
    for webhook, embeds in pairs(queues) do
        if #embeds > 0 then
            local batch = {}
            for i = 1, math.min(PER_MESSAGE, #embeds) do batch[i] = table.remove(embeds, 1) end
            PerformHttpRequest(webhook, function(status)
                if status ~= 200 and status ~= 204 then
                    print(('^3[yecoyz_core:logs]^7 Discord answered %s'):format(tostring(status)))
                end
            end, 'POST', json.encode({ username = cfg.Username or 'Yecoyz logs', embeds = batch }),
                { ['Content-Type'] = 'application/json' })
        end
        if #embeds == 0 then queues[webhook] = nil end
    end
end

local function startFlushing()
    if flushing then return end
    flushing = true
    CreateThread(function()
        while next(queues) do
            Wait(FLUSH_EVERY)
            flush()
        end
        flushing = false
    end)
end

--- Writes a log line. event: a short name like 'sold' or 'bulk_deal'. data: a flat table shown as fields.
function S.Log(source, event, message, data)
    if cfg.Enabled == false then return false end
    local resource = GetInvokingResource() or GetCurrentResourceName()
    if cfg.Resources and cfg.Resources[resource] == false then return false end
    event = clip(event or 'log', MAX_EVENT)
    message = clip(message, MAX_MESSAGE)
    if type(data) ~= 'table' then data = nil end
    local player = playerInfo(source)

    TriggerEvent('yecoyz_core:server:log', resource, source, event, message, data, player)

    if cfg.Console then
        print(('[%s] %s%s: %s'):format(resource, event, player and (' (' .. (player.name or player.id) .. ')') or '', message))
    end

    local webhook = webhookFor(resource)
    if webhook then
        queues[webhook] = queues[webhook] or {}
        local q = queues[webhook]
        if #q < 200 then q[#q + 1] = buildEmbed(resource, event, message, data, player) end
        startFlushing()
    end
    return true
end

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() then flush() end
end)
