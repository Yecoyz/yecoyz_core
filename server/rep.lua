-- Reputation: named tracks of points per character, shared by every resource. 'street' is the player's name on the
-- street (used by the yecoyz underworld scripts); any other track name works too. Server only, exported through
-- Core.Server (server/exports.lua): GetRep, AddRep, SetRep and the ...ByIdentifier versions for offline characters.
--
-- Stored in the yecoyz_core_rep table when oxmysql runs (created by itself), otherwise in the resource's KVP store.
-- With oxmysql, reading a character that isn't cached yet waits for the database: call from a thread.
--
-- Every change fires the local server event:
--   yecoyz_core:server:repChanged (source or nil, identifier, track, value, delta, reason)
local S = Core.Server

local DAY = 86400
local MAX_TRACK_LENGTH = 32
local MAX_IDENTIFIER_LENGTH = 80
local MAX_REASON_LENGTH = 64
local TABLE = 'yecoyz_core_rep'

local cfg = Config.Rep or {}
local defaults = cfg.Default or {}

local mode -- 'mysql' | 'kvp', picked on first use
local cache = {} -- [identifier] = { [track] = record }; record = { value, activeAt, decayedAt }
local owners = {} -- [source] = identifier, to empty the cache when the player leaves

local function debugLog(...)
    if Config.Debug then print('^3[yecoyz_core:rep]^7', ...) end
end

---------------------------------------------------------------------------------------------------------------------
-- Storage
---------------------------------------------------------------------------------------------------------------------
local function db(method, query, params)
    local p = promise.new()
    local ox = exports.oxmysql
    ox[method](ox, query, params or {}, function(result) p:resolve(result) end)
    return Citizen.Await(p)
end

local function pickMode()
    if mode then return mode end
    if GetResourceState('oxmysql') == 'started' then
        mode = 'mysql'
        db('query', ([[CREATE TABLE IF NOT EXISTS `%s` (
            `identifier` VARCHAR(80) NOT NULL,
            `track` VARCHAR(32) NOT NULL,
            `value` INT NOT NULL DEFAULT 0,
            `active_at` INT UNSIGNED NOT NULL DEFAULT 0,
            `decayed_at` INT UNSIGNED NOT NULL DEFAULT 0,
            PRIMARY KEY (`identifier`, `track`)
        )]]):format(TABLE))
    else
        mode = 'kvp'
    end
    debugLog('storage:', mode)
    return mode
end

local function kvpKey(identifier, track)
    return ('rep:%s:%s'):format(track, identifier)
end

local function readStored(identifier, track)
    if pickMode() == 'mysql' then
        local row = db('single', ('SELECT `value`, `active_at`, `decayed_at` FROM `%s` WHERE `identifier` = ? AND `track` = ?'):format(TABLE),
            { identifier, track })
        if not row then return nil end
        return { value = tonumber(row.value) or 0, activeAt = tonumber(row.active_at) or 0, decayedAt = tonumber(row.decayed_at) or 0 }
    end
    local raw = GetResourceKvpString(kvpKey(identifier, track))
    if not raw then return nil end
    local ok, data = pcall(json.decode, raw)
    if not ok or type(data) ~= 'table' then return nil end
    return { value = tonumber(data.v) or 0, activeAt = tonumber(data.a) or 0, decayedAt = tonumber(data.d) or 0 }
end

local function writeStored(identifier, track, rec)
    if pickMode() == 'mysql' then
        exports.oxmysql:query(
            ('INSERT INTO `%s` (`identifier`, `track`, `value`, `active_at`, `decayed_at`) VALUES (?, ?, ?, ?, ?) '
                .. 'ON DUPLICATE KEY UPDATE `value` = VALUES(`value`), `active_at` = VALUES(`active_at`), `decayed_at` = VALUES(`decayed_at`)'):format(TABLE),
            { identifier, track, rec.value, rec.activeAt, rec.decayedAt })
        return
    end
    SetResourceKvp(kvpKey(identifier, track), json.encode({ v = rec.value, a = rec.activeAt, d = rec.decayedAt }))
end

---------------------------------------------------------------------------------------------------------------------
-- Tracks, limits and decay
---------------------------------------------------------------------------------------------------------------------
local function validTrack(track)
    return type(track) == 'string' and #track > 0 and #track <= MAX_TRACK_LENGTH and track:find('^[%w_]+$') ~= nil
end

local function validIdentifier(identifier)
    return type(identifier) == 'string' and #identifier > 0 and #identifier <= MAX_IDENTIFIER_LENGTH
end

local function trackConfig(track)
    return (cfg.Tracks or {})[track] or {}
end

local function limits(track)
    local t = trackConfig(track)
    return t.Min or defaults.Min or 0, t.Max or defaults.Max
end

local function clamp(track, value)
    local min, max = limits(track)
    if value < min then value = min end
    if max and value > max then value = max end
    return value
end

-- Whole points: 2.7 -> 2, -2.7 -> -2. nil for anything that isn't a finite number.
local function toPoints(n)
    if type(n) ~= 'number' or n ~= n or n == math.huge or n == -math.huge then return nil end
    return math.tointeger(n >= 0 and math.floor(n) or math.ceil(n))
end

local function cleanReason(reason)
    if type(reason) ~= 'string' then return nil end
    return reason:sub(1, MAX_REASON_LENGTH)
end

-- Points lost for every day without a gain, once the grace period is over. Only the part of that time not already
-- counted (decayedAt) is taken. Returns true when the value changed.
local function applyDecay(track, rec, now)
    local decay = trackConfig(track).Decay
    local perDay = decay and tonumber(decay.PerDay) or 0
    if perDay <= 0 then return false end
    local min = limits(track)
    if rec.value <= min then return false end

    local from = math.max(rec.activeAt + (tonumber(decay.AfterDays) or 0) * DAY, rec.decayedAt)
    if now <= from then return false end
    local loss = math.floor((now - from) / DAY * perDay)
    if loss <= 0 then return false end

    rec.value = clamp(track, rec.value - loss)
    -- Move the mark only as far as the points taken, so the remainder still counts next time.
    rec.decayedAt = from + math.floor(loss / perDay * DAY)
    return true
end

---------------------------------------------------------------------------------------------------------------------
-- Records
---------------------------------------------------------------------------------------------------------------------
local function getRecord(identifier, track)
    local tracks = cache[identifier]
    local rec = tracks and tracks[track]
    if not rec then
        local stored = readStored(identifier, track)
        -- Another call may have loaded it while the database answered: keep that one, it may hold newer changes.
        tracks = cache[identifier] or {}
        cache[identifier] = tracks
        rec = tracks[track]
        if not rec then
            local min = limits(track)
            rec = stored or { value = math.max(0, min), activeAt = os.time(), decayedAt = 0 }
            tracks[track] = rec
        end
    end
    if applyDecay(track, rec, os.time()) then writeStored(identifier, track, rec) end
    return rec
end

local function change(source, identifier, track, value, reason)
    local rec = getRecord(identifier, track)
    local old = rec.value
    value = clamp(track, value)
    if value == old then return value end

    rec.value = value
    if value > old then rec.activeAt = os.time() end
    writeStored(identifier, track, rec)
    debugLog(('%s %s: %d -> %d (%s)'):format(identifier, track, old, value, tostring(reason)))
    TriggerEvent('yecoyz_core:server:repChanged', source, identifier, track, value, value - old, reason)
    return value
end

local function identifierOf(source)
    source = tonumber(source)
    if not source then return nil end
    local identifier = S.GetIdentifier(source)
    if not validIdentifier(identifier) then return nil end
    owners[source] = identifier
    return identifier, source
end

---------------------------------------------------------------------------------------------------------------------
-- API (exports through Core.Server)
---------------------------------------------------------------------------------------------------------------------

--- A character's points on a track, by identifier (works offline).
---@param identifier string character identifier (Core.GetIdentifier)
---@param track string track name, e.g. 'street'
---@return integer|nil value nil when the identifier or track is invalid
function S.GetRepByIdentifier(identifier, track)
    if not validIdentifier(identifier) or not validTrack(track) then return nil end
    return getRecord(identifier, track).value
end

--- Adds (or with a negative amount, removes) points by identifier. The result stays within the track's Min / Max.
---@param identifier string
---@param track string
---@param amount number whole points; fractions are dropped
---@param reason? string short text for logs and the repChanged event
---@return integer|nil value the new value
---@return string|nil err 'invalid_identifier' | 'invalid_track' | 'invalid_amount'
function S.AddRepByIdentifier(identifier, track, amount, reason)
    if not validIdentifier(identifier) then return nil, 'invalid_identifier' end
    if not validTrack(track) then return nil, 'invalid_track' end
    local points = toPoints(amount)
    if not points then return nil, 'invalid_amount' end
    local current = getRecord(identifier, track).value
    return change(nil, identifier, track, current + points, cleanReason(reason))
end

--- Sets the points by identifier (clamped to the track's Min / Max).
---@param identifier string
---@param track string
---@param value number
---@param reason? string
---@return integer|nil value
---@return string|nil err
function S.SetRepByIdentifier(identifier, track, value, reason)
    if not validIdentifier(identifier) then return nil, 'invalid_identifier' end
    if not validTrack(track) then return nil, 'invalid_track' end
    local points = toPoints(value)
    if not points then return nil, 'invalid_amount' end
    return change(nil, identifier, track, points, cleanReason(reason))
end

--- A player's points on a track.
---@param source integer server id
---@param track string
---@return integer|nil value nil when the player has no loaded character or the track is invalid
function S.GetRep(source, track)
    if not validTrack(track) then return nil end
    local identifier = identifierOf(source)
    if not identifier then return nil end
    return getRecord(identifier, track).value
end

--- Adds (or removes) points for a player.
---@param source integer
---@param track string
---@param amount number
---@param reason? string
---@return integer|nil value
---@return string|nil err 'no_character' | 'invalid_track' | 'invalid_amount'
function S.AddRep(source, track, amount, reason)
    if not validTrack(track) then return nil, 'invalid_track' end
    local points = toPoints(amount)
    if not points then return nil, 'invalid_amount' end
    local identifier, src = identifierOf(source)
    if not identifier then return nil, 'no_character' end
    local current = getRecord(identifier, track).value
    return change(src, identifier, track, current + points, cleanReason(reason))
end

--- Sets a player's points.
---@param source integer
---@param track string
---@param value number
---@param reason? string
---@return integer|nil value
---@return string|nil err
function S.SetRep(source, track, value, reason)
    if not validTrack(track) then return nil, 'invalid_track' end
    local points = toPoints(value)
    if not points then return nil, 'invalid_amount' end
    local identifier, src = identifierOf(source)
    if not identifier then return nil, 'no_character' end
    return change(src, identifier, track, points, cleanReason(reason))
end

---------------------------------------------------------------------------------------------------------------------
-- Cleanup: the stored value stays, only the cache is emptied.
---------------------------------------------------------------------------------------------------------------------
local function forget(source)
    source = tonumber(source)
    local identifier = source and owners[source]
    if not identifier then return end
    owners[source] = nil
    for _, other in pairs(owners) do
        if other == identifier then return end -- still in use by another session
    end
    cache[identifier] = nil
end

AddEventHandler('yecoyz_core:server:playerUnloaded', forget)
AddEventHandler('playerDropped', function() forget(source) end)
