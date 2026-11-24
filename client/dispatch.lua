-- The core's own police alert (server/dispatch.lua, used when no dispatch script runs): a notification and a blip
-- with the search area, removed after the alert's duration.
local C = Core.Client

local function addBlips(d)
    local c = d.coords
    local blips = {}
    if d.radius and d.radius > 0 then
        local area = AddBlipForRadius(c.x + 0.0, c.y + 0.0, c.z + 0.0, d.radius + 0.0)
        SetBlipColour(area, d.blip and d.blip.colour or 1)
        SetBlipAlpha(area, 90)
        blips[#blips + 1] = area
    end
    local blip = AddBlipForCoord(c.x + 0.0, c.y + 0.0, c.z + 0.0)
    SetBlipSprite(blip, d.blip and d.blip.sprite or 161)
    SetBlipColour(blip, d.blip and d.blip.colour or 1)
    SetBlipScale(blip, (d.blip and d.blip.scale or 1.0) + 0.0)
    SetBlipAsShortRange(blip, false)
    if d.priority == 'high' then SetBlipFlashes(blip, true) end
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName(d.title or 'Alert')
    EndTextCommandSetBlipName(blip)
    blips[#blips + 1] = blip
    return blips
end

RegisterNetEvent('yecoyz_core:client:dispatch', function(d)
    if type(d) ~= 'table' or type(d.coords) ~= 'table' and type(d.coords) ~= 'vector3' then return end
    local title = d.code and (d.code .. ' · ' .. tostring(d.title)) or tostring(d.title)
    C.Notify(d.message ~= '' and d.message or title, d.priority == 'high' and 'error' or 'warning', 8000, title, 'siren')
    PlaySoundFrontend(-1, 'Event_Message_Purple', 'GTAO_FM_Events_Soundset', false)
    local blips = addBlips(d)
    SetTimeout(math.floor((tonumber(d.duration) or 300) * 1000), function()
        for i = 1, #blips do
            if DoesBlipExist(blips[i]) then RemoveBlip(blips[i]) end
        end
    end)
end)
