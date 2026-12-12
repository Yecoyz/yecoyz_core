-- Phone calls through the server's voice script: one export for every yecoyz resource.
--   Core.SetCallChannel(source, channel)   players with the same channel hear each other wherever they are
--   Core.SetCallChannel(source, 0)         out of the call
--   Core.GetVoiceSystem()                  the voice script calls go through, or nil (no calls possible)
-- Checked against pma-voice (server export setPlayerCall, 2026-12-12).
local S = Core.Server
local cfg = Config.Voice or {}

local function running(name) return GetResourceState(name) == 'started' end

local setters = {
    ['pma-voice'] = function(source, channel) exports['pma-voice']:setPlayerCall(source, channel) end,
}

--- The voice script in use, or nil when none is running.
---@return string|nil
function S.GetVoiceSystem()
    local wanted = cfg.System or 'auto'
    if wanted == 'none' then return nil end
    if wanted ~= 'auto' then return setters[wanted] and running(wanted) and wanted or nil end
    for name in pairs(setters) do
        if running(name) then return name end
    end
    return nil
end

--- Puts a player in a call channel (0 = out of it). false without a voice script.
---@param source integer
---@param channel integer
---@return boolean
function S.SetCallChannel(source, channel)
    source, channel = tonumber(source), math.tointeger(tonumber(channel))
    local system = S.GetVoiceSystem()
    if not system or not source or not channel or channel < 0 then return false end
    local ok, err = pcall(setters[system], source, channel)
    if not ok then print(('^3[yecoyz_core] SetCallChannel (%s): %s^0'):format(system, tostring(err))) end
    return ok
end
