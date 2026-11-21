-- Vehicles on the client: garages at a spot (made on the server with RegisterGarage) and the fuel of a spawned vehicle.
local C = Core.Client

---------------------------------------------------------------------------------------------------------------------
-- Garages at a spot
---------------------------------------------------------------------------------------------------------------------
local garageSystem
local function garage()
    if not garageSystem then garageSystem = Core.DetectGarage() end
    return garageSystem
end

local function vec4of(spawn)
    if type(spawn) ~= 'table' and type(spawn) ~= 'vector4' then return nil end
    return vector4(spawn.x + 0.0, spawn.y + 0.0, spawn.z + 0.0, (spawn.w or spawn.h or 0.0) + 0.0)
end

--- Whether the garage script can keep players' vehicles in a garage put anywhere.
function C.SupportsSpotGarages() return Core.SpotGarageSystems[garage()] == true end

--- Opens the garage script's list of the player's vehicles in a garage made with RegisterGarage. spawn = { x, y, z,
--- w } (jg-advancedgarages spawns there; zyke_garages uses the spawn given to RegisterGarage). opts.type = 'car' |
--- 'air' | 'sea' (jg-advancedgarages). Returns true when the garage script took it.
function C.OpenGarage(id, spawn, opts)
    if type(id) ~= 'string' then return false end
    opts = type(opts) == 'table' and opts or {}
    local system = garage()
    local ok, result = pcall(function()
        if system == 'zyke_garages' then
            return exports.zyke_garages:OpenDynamicGarage(id) ~= false
        elseif system == 'jg-advancedgarages' then
            local at = vec4of(spawn)
            if not at then return false end
            TriggerEvent('jg-advancedgarages:client:open-garage', id, opts.type or 'car', at)
            return true
        end
        return false
    end)
    if not ok then print(('^1[yecoyz_core] %s could not open garage %s: %s^7'):format(system, id, tostring(result))) end
    return ok and result == true
end

--- Parks the vehicle the player drives in a garage made with RegisterGarage. Returns true when the garage script
--- took it (it checks ownership and stores the vehicle itself).
function C.StoreInGarage(id, opts)
    if type(id) ~= 'string' then return false end
    opts = type(opts) == 'table' and opts or {}
    local system = garage()
    local ok, result = pcall(function()
        if system == 'zyke_garages' then
            return exports.zyke_garages:StoreInDynamicGarage(id) ~= false
        elseif system == 'jg-advancedgarages' then
            TriggerEvent('jg-advancedgarages:client:store-vehicle', id, opts.type or 'car')
            return true
        end
        return false
    end)
    if not ok then print(('^1[yecoyz_core] %s could not store in garage %s: %s^7'):format(system, id, tostring(result))) end
    return ok and result == true
end

---------------------------------------------------------------------------------------------------------------------
-- Fuel
---------------------------------------------------------------------------------------------------------------------
local fuelSystems = { 'ox_fuel', 'LegacyFuel', 'cdn-fuel', 'ps-fuel', 'lc_fuel', 'rcore_fuel', 'Renewed-Fuel', 'lyre_fuel' }

local function fuel()
    local wanted = Config.Fuel or 'auto'
    if wanted ~= 'auto' then return wanted end
    for _, name in ipairs(fuelSystems) do
        if Core.IsRunning(name) then return name end
    end
    return 'none'
end

--- The fuel script SetVehicleFuel uses, or 'none'.
function C.GetFuelSystem() return fuel() end

--- Sets a vehicle's fuel (0-100) through the fuel script, and the game's own level. Call it on the client that owns
--- the vehicle (e.g. the player who just got in).
function C.SetVehicleFuel(vehicle, level)
    level = math.max(0.0, math.min(100.0, tonumber(level) or 100.0)) + 0.0
    if not vehicle or vehicle == 0 or not DoesEntityExist(vehicle) then return false end
    local system = fuel()
    local ok, err = pcall(function()
        if system == 'ox_fuel' then
            Entity(vehicle).state:set('fuel', level, true)
        elseif system == 'LegacyFuel' then
            exports.LegacyFuel:SetFuel(vehicle, level)
        elseif system == 'cdn-fuel' then
            exports['cdn-fuel']:SetFuel(vehicle, level)
        elseif system == 'ps-fuel' then
            exports['ps-fuel']:SetFuel(vehicle, level)
        elseif system == 'lc_fuel' then
            exports.lc_fuel:SetFuel(vehicle, level)
        elseif system == 'rcore_fuel' then
            exports.rcore_fuel:SetVehicleFuel(vehicle, level)
        elseif system == 'Renewed-Fuel' then
            exports['Renewed-Fuel']:SetFuel(vehicle, level, Entity(vehicle).state.fuelType)
        elseif system == 'lyre_fuel' then
            exports.lyre_fuel:SetFuel(vehicle, level)
        end
    end)
    if not ok then print(('^1[yecoyz_core] %s could not set fuel: %s^7'):format(system, tostring(err))) end
    SetVehicleFuelLevel(vehicle, level)
    return ok
end
