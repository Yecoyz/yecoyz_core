-- Car doors as interactions (Config.VehicleDoors): look at a door to get in on that side or to open and close it. The
-- bonnet and the boot sit in the car's own menu while you look at that end of it.
local C = Core.Client
local cfg = Config.VehicleDoors or {}

local labels = cfg.Labels or {}
local DOORS = { [0] = 'dside_f', [1] = 'pside_f', [2] = 'dside_r', [3] = 'pside_r' }
local BONNET, TRUNK = 4, 5
local END_DEPTH = { [BONNET] = 1.3, [TRUNK] = 0.9 } -- how much of the car's length counts as that end

local function isOpen(vehicle, door) return GetVehicleDoorAngleRatio(vehicle, door) > 0.05 end
local function isOff(vehicle, door) return GetIsDoorValid(vehicle, door) and IsVehicleDoorDamaged(vehicle, door) end

-- Is `coords` at the end of the car where this lid is? A car with its engine in the back has them the other way round.
-- An open lid leaves a hole, so everything up to its hinge belongs to that end then.
local function atEnd(vehicle, door, coords)
    local bone = GetEntityBoneIndexByName(vehicle, door == BONNET and 'bonnet' or 'boot')
    if bone == -1 then return false end
    local lid = GetWorldPositionOfEntityBone(vehicle, bone)
    local low, high = GetModelDimensions(GetEntityModel(vehicle))
    local y = GetOffsetFromEntityGivenWorldCoords(vehicle, coords.x, coords.y, coords.z).y
    local hinge = GetOffsetFromEntityGivenWorldCoords(vehicle, lid.x, lid.y, lid.z).y
    local open = isOpen(vehicle, door)
    if hinge > 0.0 then return y > (open and math.min(high.y - END_DEPTH[door], hinge - 0.2) or high.y - END_DEPTH[door]) end
    return y < (open and math.max(low.y + END_DEPTH[door], hinge + 0.2) or low.y + END_DEPTH[door])
end

-- A van: no boot lid, but its back doors sit at the very end. Returns how far forward that end goes, else nil.
local function backDoors(vehicle)
    if GetIsDoorValid(vehicle, TRUNK) or not GetIsDoorValid(vehicle, 2) then return nil end
    local bone = GetEntityBoneIndexByName(vehicle, 'door_dside_r')
    if bone == -1 then return nil end
    local at = GetWorldPositionOfEntityBone(vehicle, bone)
    local low = GetModelDimensions(GetEntityModel(vehicle))
    local y = GetOffsetFromEntityGivenWorldCoords(vehicle, at.x, at.y, at.z).y
    return y < low.y + 1.0 and low.y + END_DEPTH[TRUNK] or nil
end

--- Whether a vehicle's boot can be reached into: the lid (or a van's back doors) is open or has come off, or it has none.
---@param vehicle number
---@param door? number 4 for a car with its boot in the front, else 5
---@return boolean
function C.IsBootOpen(vehicle, door)
    door = door == BONNET and BONNET or TRUNK
    if GetIsDoorValid(vehicle, door) then return isOpen(vehicle, door) or isOff(vehicle, door) end
    if door == TRUNK and backDoors(vehicle) then
        return isOpen(vehicle, 2) or isOpen(vehicle, 3) or isOff(vehicle, 2) or isOff(vehicle, 3)
    end
    return true
end

--- Whether the inside of a vehicle can be reached: any door, the boot or the bonnet is open or off, or it has no doors.
---@param vehicle number
---@return boolean
function C.IsVehicleOpened(vehicle)
    local doors = false
    for door = 0, 5 do
        if GetIsDoorValid(vehicle, door) then
            doors = true
            if isOpen(vehicle, door) or isOff(vehicle, door) then return true end
        end
    end
    return not doors
end

-- Looking into an open boot or bonnet: only what has to do with it is in the menu (Config.VehicleDoors.OpenLid), in that
-- order. client/interact.lua asks. nil: the car's whole menu.
local rank = {} -- [option name] = its place in the list, false when it isn't in it
local function rankOf(name)
    if rank[name] == nil then
        rank[name] = false
        for i, allowed in ipairs(cfg.OpenLid) do
            local start = allowed:match('^(.*)%*$')
            if name == allowed or (start and name:sub(1, #start) == start) then rank[name] = i break end
        end
    end
    return rank[name]
end

function Core.OpenLidRank(vehicle, coords)
    if not cfg.Enabled or not cfg.OpenLid or not coords then return nil end
    for door = BONNET, TRUNK do
        if isOpen(vehicle, door) and atEnd(vehicle, door, coords) then return rankOf end
    end
    local depth = backDoors(vehicle)
    if depth and C.IsBootOpen(vehicle) and GetOffsetFromEntityGivenWorldCoords(vehicle, coords.x, coords.y, coords.z).y < depth then return rankOf end
    return nil
end

-- An open door is thin and leaves a hole, so the crosshair often goes past it or lands on a seat or the ground behind.
-- These flat areas stand in for it: the door itself, the doorway, and the opening of the boot.
local BELOW, ABOVE = 0.7, 0.55 -- metres of door under and over its handle

-- Calls `area(ax, ay, bx, by, low, high, doorBone)` for each, in the vehicle's own space.
local function openAreas(vehicle, area)
    local low, high = GetModelDimensions(GetEntityModel(vehicle))
    local function boneAt(name)
        local bone = GetEntityBoneIndexByName(vehicle, name)
        if bone == -1 then return nil end
        local at = GetWorldPositionOfEntityBone(vehicle, bone)
        return GetOffsetFromEntityGivenWorldCoords(vehicle, at.x, at.y, at.z)
    end
    for door, side in pairs(DOORS) do
        local name = 'door_' .. side
        local hinge = GetIsDoorValid(vehicle, door) and isOpen(vehicle, door) and boneAt(name)
        if hinge and hinge.y > low.y + 1.0 then -- not the back doors of a van
            local handle = boneAt('handle_' .. side)
            local x, y = handle and handle.x - hinge.x or 0.0, handle and handle.y - hinge.y or 0.0
            local length = math.sqrt(x * x + y * y)
            if length < 0.4 then -- no handle to go by: from how far it is open
                local angle = math.rad(70.0 * GetVehicleDoorAngleRatio(vehicle, door))
                length = 0.9
                x, y = (hinge.x < 0.0 and -1.0 or 1.0) * math.sin(angle) * length, -math.cos(angle) * length
            end
            local z = handle and handle.z or hinge.z + 0.2
            area(hinge.x, hinge.y, hinge.x + x * 1.2, hinge.y + y * 1.2, z - BELOW, z + ABOVE, name)
            area(hinge.x, hinge.y, hinge.x, hinge.y - length * 1.2, z - BELOW, z + ABOVE, name)
        end
    end
    local boot = GetIsDoorValid(vehicle, TRUNK) and isOpen(vehicle, TRUNK) and boneAt('boot')
    if boot and boot.y < 0.0 then
        area(low.x + 0.15, low.y + 0.1, high.x - 0.15, low.y + 0.1, low.z + 0.3, boot.z + 0.3, nil)
    end
end

--- The open door or boot of a vehicle nearby that the view goes through, closer than what it hits.
---@param reach number metres from the camera
---@param hit? number the vehicle that was hit at `reach`: its own surface may be a little closer than the area
---@return number|nil vehicle, vector3|nil point, string|nil doorBone
function Core.OpenDoorAt(vehicles, eye, forward, reach, hit)
    if not cfg.Enabled then return nil end
    local found, foundDoor, foundAt
    local to = eye + forward
    for _, vehicle in ipairs(vehicles) do
        if DoesEntityExist(vehicle) then
            local from, ahead
            openAreas(vehicle, function(ax, ay, bx, by, low, high, door)
                if not from then
                    from = GetOffsetFromEntityGivenWorldCoords(vehicle, eye.x, eye.y, eye.z)
                    ahead = GetOffsetFromEntityGivenWorldCoords(vehicle, to.x, to.y, to.z) - from
                end
                local wx, wy = bx - ax, by - ay
                local cross = ahead.x * wy - ahead.y * wx
                if math.abs(cross) < 0.0001 then return end
                local t = ((ax - from.x) * wy - (ay - from.y) * wx) / cross
                local s = ((ax - from.x) * ahead.y - (ay - from.y) * ahead.x) / cross
                local z = from.z + ahead.z * t
                if t <= 0.0 or s < 0.0 or s > 1.0 or z < low or z > high then return end
                if t < (foundAt or reach + (vehicle == hit and 0.35 or 0.0)) then found, foundDoor, foundAt = vehicle, door, t end
            end)
        end
    end
    if found then return found, eye + forward * foundAt, foundDoor end
end

if not cfg.Enabled then return end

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
