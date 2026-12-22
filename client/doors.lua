-- Car doors as interactions (Config.VehicleDoors): look at a door to get in on that side or to open and close it. The
-- bonnet and the boot sit in the car's own menu while you look at that end of it.
local cfg = Config.VehicleDoors or {}
if not cfg.Enabled then return end

local labels = cfg.Labels or {}
local DOORS = { [0] = 'dside_f', [1] = 'pside_f', [2] = 'dside_r', [3] = 'pside_r' }
local BONNET, TRUNK = 4, 5
local END_DEPTH = { [BONNET] = 1.3, [TRUNK] = 0.9 } -- how much of the car's length counts as that end

local function isOpen(vehicle, door) return GetVehicleDoorAngleRatio(vehicle, door) > 0.05 end

local function canUse(vehicle, door)
    return GetIsDoorValid(vehicle, door) and not IsVehicleDoorDamaged(vehicle, door) and GetVehicleDoorLockStatus(vehicle) <= 1
        and not IsPedCuffed(PlayerPedId())
end

-- Only the client that owns the car can move its doors, so the others ask through the server.
local function setDoor(vehicle, door, open)
    if open then SetVehicleDoorOpen(vehicle, door, false, false) else SetVehicleDoorShut(vehicle, door, false) end
end

local function toggle(vehicle, door)
    if not DoesEntityExist(vehicle) then return end
    local open = not isOpen(vehicle, door)
    if not NetworkGetEntityIsNetworked(vehicle) or NetworkHasControlOfEntity(vehicle) then
        setDoor(vehicle, door, open)
    else
        TriggerServerEvent('yecoyz_core:server:doorToggled', NetworkGetNetworkIdFromEntity(vehicle), door, open)
    end
end

RegisterNetEvent('yecoyz_core:client:doorToggled', function(netId, door, open)
    if not NetworkDoesNetworkIdExist(netId) then return end
    local vehicle = NetworkGetEntityFromNetworkId(netId)
    if vehicle ~= 0 and NetworkHasControlOfEntity(vehicle) then setDoor(vehicle, door, open) end
end)

local function canEnter(vehicle, seat)
    local ped = PlayerPedId()
    return IsVehicleSeatFree(vehicle, seat) and GetEntitySpeed(vehicle) < 1.5 and not IsPedCuffed(ped) and not IsEntityAttached(ped)
end

local MOVE = { 32, 33, 34, 35 } -- walking off cancels
local function enter(vehicle, seat)
    local ped = PlayerPedId()
    TaskEnterVehicle(ped, vehicle, 8000, seat, 1.0, 1, 0)
    local stop = GetGameTimer() + 8000
    Wait(400) -- lets go of the keys the player walked up with
    while GetGameTimer() < stop and GetVehiclePedIsEntering(ped) == 0 and not IsPedInAnyVehicle(ped, false) do
        for _, control in ipairs(MOVE) do
            if IsControlJustPressed(0, control) then ClearPedTasks(ped) return end
        end
        Wait(0)
    end
end

for door, side in pairs(DOORS) do
    local seat = door - 1
    Core.Client.AddInteraction({
        id = 'yecoyz_core:door_' .. side,
        global = 'vehicle',
        bone = { { 'handle_' .. side, 'door_' .. side } },
        areaBone = 'door_' .. side,
        radius = 0.85,
        distance = cfg.Distance or 1.8,
        options = {
            { name = 'enter', label = labels.Enter or 'Get in', icon = 'car-front',
              canInteract = function(vehicle) return canEnter(vehicle, seat) end,
              onSelect = function(data) enter(data.entity, seat) end },
            { name = 'door', icon = 'door-open',
              label = function(vehicle) return isOpen(vehicle, door) and (labels.Close or 'Close door') or (labels.Open or 'Open door') end,
              canInteract = function(vehicle) return canUse(vehicle, door) end,
              onSelect = function(data) toggle(data.entity, door) end },
        },
    })
end

-- Is `coords` at the end of the car where this lid is? A car with its engine in the back has them the other way round.
local function atEnd(vehicle, door, coords)
    local bone = GetEntityBoneIndexByName(vehicle, door == BONNET and 'bonnet' or 'boot')
    if bone == -1 then return false end
    local lid = GetWorldPositionOfEntityBone(vehicle, bone)
    local low, high = GetModelDimensions(GetEntityModel(vehicle))
    local y = GetOffsetFromEntityGivenWorldCoords(vehicle, coords.x, coords.y, coords.z).y
    local front = GetOffsetFromEntityGivenWorldCoords(vehicle, lid.x, lid.y, lid.z).y > 0.0
    if front then return y > high.y - END_DEPTH[door] end
    return y < low.y + END_DEPTH[door]
end

local function lid(door, name, open, close)
    return { name = name, icon = door == BONNET and 'wrench' or 'package-open', distance = cfg.Distance or 1.8,
        label = function(vehicle) return isOpen(vehicle, door) and close or open end,
        canInteract = function(vehicle, _, coords) return canUse(vehicle, door) and atEnd(vehicle, door, coords) end,
        onSelect = function(data) toggle(data.entity, door) end }
end

Core.Client.AddInteraction({
    id = 'yecoyz_core:lids', global = 'vehicle', distance = cfg.Distance or 1.8,
    options = {
        lid(TRUNK, 'trunk', labels.OpenTrunk or 'Open boot', labels.CloseTrunk or 'Close boot'),
        lid(BONNET, 'bonnet', labels.OpenBonnet or 'Open bonnet', labels.CloseBonnet or 'Close bonnet'),
    },
})
