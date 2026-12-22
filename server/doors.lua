-- Config.VehicleDoors: passes a player's wish to open or close a car door on to the client that owns the car.
local cfg = Config.VehicleDoors or {}
if not cfg.Enabled then return end

local REACH = 8.0 -- metres from the middle of the car
local last = {}   -- source -> time of the latest request

RegisterNetEvent('yecoyz_core:server:doorToggled', function(netId, door, open)
    local src = source
    if math.type(netId) ~= 'integer' or math.type(door) ~= 'integer' or door < 0 or door > 5 or type(open) ~= 'boolean' then return end
    local now = GetGameTimer()
    if last[src] and now - last[src] < 250 then return end
    last[src] = now

    local vehicle = NetworkGetEntityFromNetworkId(netId)
    if not vehicle or vehicle == 0 or not DoesEntityExist(vehicle) or GetEntityType(vehicle) ~= 2 then return end
    if GetVehicleDoorLockStatus(vehicle) > 1 then return end
    local ped = GetPlayerPed(src)
    if ped == 0 or #(GetEntityCoords(ped) - GetEntityCoords(vehicle)) > REACH then return end

    local owner = NetworkGetEntityOwner(vehicle)
    if owner and owner > 0 then TriggerClientEvent('yecoyz_core:client:doorToggled', owner, netId, door, open) end
end)

AddEventHandler('playerDropped', function() last[source] = nil end)
