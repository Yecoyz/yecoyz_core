-- Interactions: a target system without the target key. Walk up to a prop, a door handle or a spot and a menu appears
-- on it. Scroll to switch between its options and press the interact key (E) to use the selected one.
--
--   local id = Core.AddInteraction({
--       id = 'cityhall_door',              -- optional; adding the same id again replaces it
--       coords = vec3(0.0, 0.0, 70.0),     -- a spot ...
--       -- entity = ped, netId = 123,      -- ... one entity ...
--       -- models = { "prop_atm_01" },   -- ... every entity of these models ...
--       -- global = 'vehicle',             -- ... or every 'vehicle' | 'ped' | 'player' | 'object' (objects are heavy)
--       distance = 2.0,                    -- how close the player has to be to the spot (default Config.Interact.Distance)
--       bone = 'door_dside_f',             -- entities: pin the menu to a bone (a list picks the closest one, a list
--                                          -- inside the list the first one the entity has)
--       radius = 0.85,                     -- 'look': looking this close to the spot counts as looking at it (metres)
--       areaBone = 'door_dside_f',         -- 'look': measure that from halfway between the spot and this bone
--       offset = vec3(0.0, 0.0, 1.0),      -- entities: or to an offset from the entity
--       throughWalls = true,               -- also show it when a wall or a closed door is in the way
--       options = {
--           { name = 'open', label = 'Open door', icon = 'door-open',   -- label can be a function(entity)
--             onSelect = function(data) end,          -- data: { entity, netId, coords, distance, name, id }
--             -- event = 'x:open', serverEvent = 'x:open', command = 'open',   (alternatives to onSelect)
--             -- distance = 1.5, jobs = 'police', items = 'lockpick', inVehicle = true,
--             -- canInteract = function(entity, distance, coords, name) return true end,
--         },
--       },
--   })
--   Core.RemoveInteraction(id)
--   Core.SetInteractionsDisabled(true)   -- e.g. during a minigame
--
-- The options of one spot are shown together. Config.Interact.Mode 'look' (default): look at a thing and its menu
-- opens where you look; a part of it (bone or offset, like a door handle) has its own menu, pinned to that part, while
-- you look near it. 'aim': every spot near you shows a dot and the menu opens on the dot you put the crosshair on.
-- 'nearest': the closest spot in reach opens by itself. Icons are lucide names ('door-open', 'lock', 'hand').
-- Registrations are removed when the resource that added them stops.
local C = Core.Client
local cfg = Config.Interact or {}

local regs = {}          -- id -> registration
local index              -- the registrations sorted by how they are found (sortRegs); nil: sort them again
local disabled = false
local nextId, nextUid = 0, 0
local current            -- the spot being shown
local shown              -- what is on screen: { ox, pin, sig, index }
local selectedUid        -- the selected option, kept across rescans
local nextScan, nextJudge, lastUse = 0, 0, 0
local changed = false    -- a registration came or went since the last scan
local spots = {}         -- aim and look mode: every spot near you, by key
local look = {}          -- look mode: what the crosshair is on: { entity, coords }

local DOT_TXD, DOT = 'yecoyz_core_interact', 'dot'

-- Both 'aim' and 'look' use the crosshair and draw dots.
local function aimMode() return cfg.Mode ~= 'nearest' end
local function lookMode() return cfg.Mode ~= 'nearest' and cfg.Mode ~= 'aim' end

local POOLS = { vehicle = 'CVehicle', ped = 'CPed', object = 'CObject' }
local TYPES = { ped = 1, vehicle = 2, object = 3 }
-- The mouse wheel, and what the game would do with it on foot and in a vehicle.
local SCROLL_UP, SCROLL_DOWN = 15, 14
local SCROLL_BLOCK = { 14, 15, 16, 17, 261, 262 }
local SCROLL_BLOCK_VEHICLE = { 81, 82, 99, 100 }
local inVehicle = false -- at the last judgement

---------------------------------------------------------------------------------------------------------------------
-- Registrations
---------------------------------------------------------------------------------------------------------------------
local function modelHash(model)
    if type(model) == 'string' then return joaat(model) end
    return tonumber(model)
end

local function modelKind(hash)
    if IsModelAVehicle(hash) then return 'vehicle' end
    if IsModelAPed(hash) then return 'ped' end
    return 'object'
end

local function normalizeOptions(list)
    if type(list) ~= 'table' then return {} end
    if list.label then list = { list } end

    local out = {}
    for _, o in ipairs(list) do
        if o.label ~= nil then
            nextUid = nextUid + 1
            out[#out + 1] = {
                uid = nextUid,
                name = o.name or tostring(nextUid),
                label = o.label,
                icon = o.icon,
                onSelect = o.onSelect,
                event = o.event,
                serverEvent = o.serverEvent,
                command = o.command,
                distance = tonumber(o.distance),
                jobs = o.jobs,
                items = o.items,
                canInteract = o.canInteract,
                inVehicle = o.inVehicle == true,
            }
        end
    end
    return out
end

function C.AddInteraction(data)
    assert(type(data) == 'table', 'AddInteraction: data must be a table')
    local owner = GetInvokingResource() or Core.Name

    local reg = {
        owner = owner,
        distance = tonumber(data.distance) or cfg.Distance or 2.0,
        options = normalizeOptions(data.options),
        offset = data.offset,
        throughWalls = data.throughWalls == true,
        radius = tonumber(data.radius),
        areaBone = data.areaBone,
    }
    assert(#reg.options > 0, 'AddInteraction: options needs at least one entry with a label')

    local bones = data.bone or data.bones
    if type(bones) == 'string' then bones = { bones } end
    reg.bones = type(bones) == 'table' and bones or nil

    if data.coords then
        reg.coords = vec3(data.coords.x, data.coords.y, data.coords.z)
    elseif data.entity then
        reg.entity = data.entity
    elseif data.netId then
        reg.netId = data.netId
    elseif data.models then
        reg.models = {}
        for _, model in ipairs(type(data.models) == 'table' and data.models or { data.models }) do
            local hash = modelHash(model)
            if hash then reg.models[hash] = modelKind(hash) end
        end
    elseif data.global then
        assert(data.global == 'player' or POOLS[data.global], "AddInteraction: global must be 'vehicle', 'ped', 'player' or 'object'")
        reg.global = data.global
    else
        error('AddInteraction: needs one of coords, entity, netId, models or global')
    end

    local id = data.id
    if not id then
        nextId = nextId + 1
        id = ('%s:%d'):format(owner, nextId)
    end
    regs[id], changed, index = reg, true, nil
    return id
end

function C.RemoveInteraction(id)
    regs[id], changed, index = nil, true, nil
end

function C.SetInteractionsDisabled(state)
    disabled, nextJudge = state == true, 0
end

-- The menu on screen right now: nil, or { index, options = { { name, label }, ... } }.
function C.GetActiveInteraction()
    if not current or not shown then return nil end
    local options = {}
    for i, entry in ipairs(current.options) do
        options[i] = { name = entry.opt.name, label = entry.label }
    end
    return { index = shown.index, options = options }
end

AddEventHandler('onResourceStop', function(resource)
    for id, reg in pairs(regs) do
        if reg.owner == resource then regs[id], changed, index = nil, true, nil end
    end
end)

---------------------------------------------------------------------------------------------------------------------
-- Finding the spot to show
---------------------------------------------------------------------------------------------------------------------
local function isLookedAt(entity)
    return entity ~= nil and look.entity == entity and look.coords ~= nil
end

local function playerState()
    local ped = PlayerPedId()
    if IsEntityDead(ped) or IsPauseMenuActive() or IsNuiFocused() or not IsPlayerControlOn(PlayerId()) then return nil end
    return ped
end

-- A bone by name; a list of names gives the first one the entity has. -1: none.
local function boneOf(entity, name)
    if type(name) ~= 'table' then return GetEntityBoneIndexByName(entity, name) end
    for _, one in ipairs(name) do
        local bone = GetEntityBoneIndexByName(entity, one)
        if bone ~= -1 then return bone end
    end
    return -1
end

-- The position of the menu on an entity, and the bone it is pinned to. nil: the entity has none of the wanted bones.
local function entityAnchor(reg, entity, from)
    if reg.bones then
        local best, bestBone, bestDist
        for _, name in ipairs(reg.bones) do
            local bone = boneOf(entity, name)
            if bone ~= -1 then
                local pos = GetWorldPositionOfEntityBone(entity, bone)
                local dist = #(pos - from)
                if not bestDist or dist < bestDist then best, bestBone, bestDist = pos, bone, dist end
            end
        end
        return best, bestBone
    end
    if reg.offset then
        return GetOffsetFromEntityInWorldCoords(entity, reg.offset.x, reg.offset.y, reg.offset.z)
    end
    return GetEntityCoords(entity)
end

-- Line of sight. Only the map and objects can block it (1 + 16), glass and see-through materials (7) do not.
local SIGHT_FLAGS, SIGHT_IGNORE = 17, 7
local SIGHT_SLACK = 0.2 -- a spot this close to the surface that was hit lies on it: a button on a wall, a door handle

-- Does this object hide `pos`? Only door-sized ones do: a chair or a box on the way does not count, and neither does
-- an object the spot is in or on (a locker, the door it belongs to).
local function objectHides(object, pos)
    local low, high = GetModelDimensions(GetEntityModel(object))
    local size = high - low
    if size.z < 1.6 or math.max(size.x, size.y) < 0.7 then return false end
    local at = GetOffsetFromEntityGivenWorldCoords(object, pos.x, pos.y, pos.z)
    local slack = 0.15
    return at.x < low.x - slack or at.x > high.x + slack
        or at.y < low.y - slack or at.y > high.y + slack
        or at.z < low.z - slack or at.z > high.z + slack
end

local function canSee(eye, pos, entity)
    local from, ignore = eye, 0
    for _ = 1, 4 do -- passes a few small objects, then gives up and counts the spot as visible
        if #(pos - from) <= SIGHT_SLACK then return true end
        local ray = StartExpensiveSynchronousShapeTestLosProbe(from.x, from.y, from.z, pos.x, pos.y, pos.z, SIGHT_FLAGS, ignore, SIGHT_IGNORE)
        local _, hit, at, _, object = GetShapeTestResult(ray)
        if not hit or hit == 0 or #(pos - at) <= SIGHT_SLACK then return true end
        local isObject = object and object ~= 0 and GetEntityType(object) == 3
        if not isObject then return false end
        if object == entity then return true end
        if objectHides(object, pos) then return false end
        from, ignore = at, object
    end
    return true
end

-- Aiming is done with the camera, so it has to see the spot. Without aiming the player's head does, whichever way the
-- camera points. A spot at floor level or sunk into a counter is also tried a little higher up.
local function spotVisible(spot, ped)
    local eye = aimMode() and GetFinalRenderedCamCoord() or GetPedBoneCoords(ped, 31086, 0.0, 0.0, 0.0)
    return canSee(eye, spot.pos, spot.entity) or canSee(eye, spot.pos + vec3(0.0, 0.0, 0.4), spot.entity)
end

-- Every ray is dear, so an answer is kept for a moment while neither the view nor the spot has moved. Just after a
-- press it is kept shorter: that may have opened a door.
local SIGHT_MS, SIGHT_USED_MS, SIGHT_MOVED = 1500, 400, 0.25
local sights = {} -- by spot key

local function hideUnseen(spots, ped, now)
    local eye, kept = GetFinalRenderedCamCoord(), {}
    local keep = now - lastUse < 3000 and SIGHT_USED_MS or SIGHT_MS
    for key, spot in pairs(spots) do
        if not spot.throughWalls and not isLookedAt(spot.entity) then
            local sight = sights[key]
            if not sight or now - sight.at >= keep or #(eye - sight.eye) > SIGHT_MOVED or #(spot.pos - sight.pos) > 0.1 then
                sight = { at = now, eye = eye, pos = spot.pos, visible = spotVisible(spot, ped) }
            end
            kept[key] = sight
            if not sight.visible then spots[key] = nil end
        end
    end
    sights = kept
end

---------------------------------------------------------------------------------------------------------------------
-- Look mode: what the crosshair is on
---------------------------------------------------------------------------------------------------------------------
-- Map, vehicles, peds and objects. Glass counts: looking at a side window is looking at that side of the car.
local LOOK_FLAGS, LOOK_IGNORE, LOOK_REACH = 31, 4, 6.0

local function cameraForward()
    local rot = GetFinalRenderedCamRot(2)
    local pitch, yaw = math.rad(rot.x), math.rad(rot.z)
    return vec3(-math.sin(yaw) * math.cos(pitch), math.cos(yaw) * math.cos(pitch), math.sin(pitch))
end

-- Returns the entity under the crosshair (nil for the map) and the point that is looked at (nil when nothing is near).
local function lookAt(ped)
    local eye, forward = GetFinalRenderedCamCoord(), cameraForward()
    local to = eye + forward * (#(eye - GetEntityCoords(ped)) + LOOK_REACH)
    local from, ignore = eye, ped
    for _ = 1, 3 do
        local ray = StartExpensiveSynchronousShapeTestLosProbe(from.x, from.y, from.z, to.x, to.y, to.z, LOOK_FLAGS, ignore, LOOK_IGNORE)
        local _, hit, at, _, entity = GetShapeTestResult(ray)
        if not hit or hit == 0 then return nil, nil end
        local kind = entity and entity ~= 0 and GetEntityType(entity) or 0
        if kind == 0 then return nil, at end
        -- A lamp on a car or a gun in a hand belongs to the one that carries it.
        local carrier = kind == 3 and IsEntityAttached(entity) and GetEntityAttachedTo(entity) or 0
        if carrier == ped or entity == ped then
            from, ignore = at, entity -- something in the player's own hands: look past it
        elseif carrier ~= 0 and GetEntityType(carrier) ~= 3 and GetEntityType(carrier) ~= 0 then
            return carrier, at
        else
            return entity, at
        end
    end
    return nil, nil
end

-- The same, but an open door counts even where the view goes past or through it (client/doors.lua). Also returns the bone
-- of the door that is looked at then.
local nearVehicles, nearVehiclesAt = {}, -1000 -- only those with something open

local function hasOpenDoor(vehicle)
    for door = 0, 5 do
        if GetVehicleDoorAngleRatio(vehicle, door) > 0.05 then return true end
    end
    return false
end

local function lookAtDoors(ped)
    local entity, at = lookAt(ped)
    local eye, from, now = GetFinalRenderedCamCoord(), GetEntityCoords(ped), GetGameTimer()
    if now - nearVehiclesAt > 500 or now - lastUse < 1500 then -- after a press at once: it may have opened a door
        nearVehicles, nearVehiclesAt = {}, now
        for _, vehicle in ipairs(GetGamePool('CVehicle')) do
            if #(GetEntityCoords(vehicle) - from) <= 7.0 and hasOpenDoor(vehicle) then nearVehicles[#nearVehicles + 1] = vehicle end
        end
    end
    if #nearVehicles == 0 or IsPedInAnyVehicle(ped, false) then return entity, at end
    local reach = at and #(at - eye) or #(eye - from) + LOOK_REACH
    local vehicle, point, door = Core.OpenDoorAt(nearVehicles, eye, cameraForward(), reach, entity)
    if vehicle then return vehicle, point, door end
    return entity, at
end

-- On the crosshair: the thing itself is looked at.
local function onCrosshair(spot)
    return spot.body and look.coords ~= nil and isLookedAt(spot.entity)
end

local function optionAvailable(opt, entity, dist, coords, inVehicle)
    if inVehicle and cfg.HideInVehicle ~= false and not opt.inVehicle then return false end
    if opt.jobs and not C.HasJob(opt.jobs) then return false end
    if opt.items and not C.HasItem(opt.items) then return false end
    if opt.canInteract then
        local ok, result = pcall(opt.canInteract, entity, dist, coords, opt.name)
        if not ok or not result then return false end
    end
    return true
end

-- Finding the closest object of a model searches every object around, and many registrations name several models. So
-- each answer is kept until the player has moved a step or a second has passed.
local FOUND_KEPT_MS, FOUND_KEPT_DISTANCE = 1000, 1.0

local function closestObject(reg, hash, from, now)
    reg.found = reg.found or {}
    local found = reg.found[hash]
    if not found then
        found = {}
        reg.found[hash] = found
    elseif now - found.at < FOUND_KEPT_MS and #(from - found.from) < FOUND_KEPT_DISTANCE
        and (found.entity == 0 or DoesEntityExist(found.entity)) then
        return found.entity
    end
    found.entity = GetClosestObjectOfType(from.x, from.y, from.z, reg.distance + 4.0, hash, false, false, false)
    found.at, found.from = now, from
    return found.entity
end

local function optionLabel(opt, entity)
    if type(opt.label) == 'string' then return opt.label end
    if type(opt.label) == 'number' then return tostring(opt.label) end
    local ok, label = pcall(opt.label, entity)
    return ok and tostring(label) or opt.name
end

-- Look mode: every object around by model, so two of the same next to each other both count and the crosshair picks.
-- One list for all registrations, kept until the player has moved two metres or a second has passed; three while
-- the player stands still and uses nothing. What the crosshair is on is always in it.
local AROUND = 12.0
local around = { at = -3 * FOUND_KEPT_MS, byModel = {} }

local function addAround(object, model)
    local list = around.byModel[model]
    if not list then
        list = {}
        around.byModel[model] = list
    end
    for i = 1, #list do if list[i] == object then return end end
    list[#list + 1] = object
end

local function objectsAround(from, now)
    local moved = around.from and #(from - around.from) or 1000.0
    local kept = (moved < 0.3 and now - lastUse > 3000) and 3 * FOUND_KEPT_MS or FOUND_KEPT_MS
    if now - around.at >= kept or moved > 2.0 then
        around.at, around.from, around.byModel = now, from, {}
        for _, object in ipairs(GetGamePool('CObject')) do
            if #(GetEntityCoords(object) - from) <= AROUND then addAround(object, GetEntityModel(object)) end
        end
    end
    local looked = look.entity
    if looked and DoesEntityExist(looked) and GetEntityType(looked) == TYPES.object and #(GetEntityCoords(looked) - from) <= AROUND then
        addAround(looked, GetEntityModel(looked))
    end
    return around.byModel
end

---------------------------------------------------------------------------------------------------------------------
-- Which registrations can matter here. There are hundreds on a server, spread over the whole map, and a scan only goes
-- through the few that are close.
---------------------------------------------------------------------------------------------------------------------
local NEAR_MS, NEAR_MOVED = 1000, 4.0 -- the near ones are picked again after this long, or this far
local MOVES = 15.0                    -- metres an entity may get closer meanwhile, or its bones be away from its middle
local near = { at = -NEAR_MS, coords = {}, things = {} }

local function sortRegs()
    index = { coords = {}, things = {}, objects = {}, pools = {} }
    local function pool(kind, reg)
        local p = index.pools[kind]
        if not p then
            p = { regs = {}, has = {}, models = {}, onlyGlobal = true }
            index.pools[kind] = p
        end
        if not p.has[reg] then
            p.has[reg] = true
            p.regs[#p.regs + 1] = reg
        end
        return p
    end
    for id, reg in pairs(regs) do
        if reg.coords then
            index.coords[#index.coords + 1] = reg
        elseif reg.entity or reg.netId then
            index.things[#index.things + 1] = { id = id, reg = reg }
        elseif reg.global then
            pool(reg.global == 'player' and 'ped' or reg.global, reg)
        else
            for hash, kind in pairs(reg.models) do
                if kind == 'object' then
                    local list = index.objects[hash] or {}
                    index.objects[hash] = list
                    list[#list + 1] = reg
                else
                    local p = pool(kind, reg)
                    p.models[hash], p.onlyGlobal = true, false
                end
            end
        end
    end
end

local function nearRegs(from, now)
    if not index then
        sortRegs()
        near.at = now - NEAR_MS
    end
    if now - near.at < NEAR_MS and #(from - near.from) <= NEAR_MOVED then return near end
    near = { at = now, from = from, coords = {}, things = {} }
    local slack = (cfg.HintDistance or 3.0) + NEAR_MOVED
    for _, reg in ipairs(index.coords) do
        if #(reg.coords - from) <= reg.distance + slack then near.coords[#near.coords + 1] = reg end
    end
    for _, thing in ipairs(index.things) do
        local reg = thing.reg
        local entity = reg.entity
        if entity then
            if not DoesEntityExist(entity) then regs[thing.id], entity, index = nil, nil, nil end
        elseif NetworkDoesNetworkIdExist(reg.netId) then
            entity = NetworkGetEntityFromNetworkId(reg.netId)
        end
        if entity and entity ~= 0 then
            local far = reg.offset and #vec3(reg.offset.x, reg.offset.y, reg.offset.z) or 0.0
            if #(GetEntityCoords(entity) - from) <= reg.distance + slack + MOVES + far then near.things[#near.things + 1] = reg end
        end
    end
    return near
end

-- The cars or people of a kind that may have options: { entity, model, player }. In look mode only those with an option for
-- their model, since the ones for every car or person only show on the one that is looked at. Kept for a second.
local CROWD_MS, CROWD = 1000, 12.0
local crowds = {}

local function crowd(kind, pool, from, now)
    local kept = crowds[kind]
    if not kept or kept.pool ~= pool or now - kept.at >= CROWD_MS or #(from - kept.from) > NEAR_MOVED then
        kept = { pool = pool, at = now, from = from, list = {} }
        crowds[kind] = kept
        local all = not lookMode()
        for _, entity in ipairs(GetGamePool(POOLS[kind])) do
            if #(GetEntityCoords(entity) - from) <= CROWD + NEAR_MOVED + 6.0 then
                local model = GetEntityModel(entity)
                if all or pool.models[model] then
                    kept.list[#kept.list + 1] = { entity = entity, model = model, player = kind == 'ped' and IsPedAPlayer(entity) }
                end
            end
        end
    end
    return kept.list
end

local function scan(ped)
    local from = GetEntityCoords(ped)
    local now = GetGameTimer()
    local inVehicle = IsPedInAnyVehicle(ped, false)
    local hint = aimMode() and (cfg.HintDistance or 3.0) or 0.0 -- dots show this much further out than the reach
    local spots = {}
    -- Adds the options of `reg` that apply to the spot, grouping registrations that share the same spot. A spot
    -- further out than the reach (aim mode, up to `hint` more) is kept without options: it only shows its dot.
    local function offer(reg, entity, pos, bone)
        local dist = #(pos - from)
        local body = entity ~= nil and not reg.bones and not reg.offset -- the thing itself, not a part of it
        if lookMode() and entity then
            if isLookedAt(entity) then
                if body then
                    pos = look.coords
                    dist = math.min(dist, #(pos - from))
                elseif reg.areaBone then -- a door is as close as its nearest part, not its handle: that swings away
                    local area = GetEntityBoneIndexByName(entity, reg.areaBone)
                    if area ~= -1 then dist = math.min(dist, #(GetWorldPositionOfEntityBone(entity, area) - from)) end
                    if look.door == reg.areaBone then dist = math.min(dist, #(look.coords - from)) end
                end
            elseif reg.global then
                return -- every car and person would show dots; theirs come when you look at them
            end
        end
        if dist > reg.distance + hint then return end

        local key = entity
            and ('e%d:%s:%s'):format(entity, bone or '', reg.offset and ('%.2f,%.2f,%.2f'):format(reg.offset.x, reg.offset.y, reg.offset.z) or '')
            or ('c%.2f,%.2f,%.2f'):format(pos.x, pos.y, pos.z)
        local spot = spots[key]
        for _, opt in ipairs(reg.options) do
            local reach = math.min(opt.distance or reg.distance, reg.distance)
            -- Out of reach only the dot shows, so once one option has made it appear the others are not asked.
            local needed = dist <= reach or not spot or (reg.throughWalls and not spot.throughWalls)
            if needed and dist <= reach + hint and optionAvailable(opt, entity, dist, pos, inVehicle) then
                if not spot then
                    spot = { key = key, entity = entity, bone = bone, offset = reg.offset, pos = pos, dist = dist, options = {},
                        body = body, radius = reg.radius, areaBone = reg.areaBone }
                    spots[key] = spot
                end
                spot.throughWalls = spot.throughWalls or reg.throughWalls
                if dist <= reach then spot.options[#spot.options + 1] = { opt = opt, reg = reg, label = optionLabel(opt, entity) } end
            end
        end
    end

    local function offerEntity(reg, entity)
        if not entity or entity == 0 or not DoesEntityExist(entity) then return end
        if lookMode() and reg.bones and #reg.bones > 1 then -- all of them: the crosshair picks, not the player's position
            for _, name in ipairs(reg.bones) do
                local bone = boneOf(entity, name)
                if bone ~= -1 then offer(reg, entity, GetWorldPositionOfEntityBone(entity, bone), bone) end
            end
            return
        end
        local pos, bone = entityAnchor(reg, entity, from)
        if pos then offer(reg, entity, pos, bone) end
    end

    local looking = lookMode()
    local close = nearRegs(from, now)
    if not index then sortRegs() end -- something registered was gone
    for _, reg in ipairs(close.coords) do offer(reg, nil, reg.coords) end
    for _, reg in ipairs(close.things) do
        local entity = reg.entity
        if not entity and NetworkDoesNetworkIdExist(reg.netId) then entity = NetworkGetEntityFromNetworkId(reg.netId) end
        offerEntity(reg, entity)
    end

    if next(index.objects) then
        if looking then
            for model, objects in pairs(objectsAround(from, now)) do
                for _, reg in ipairs(index.objects[model] or {}) do
                    for _, object in ipairs(objects) do offerEntity(reg, object) end
                end
            end
        else
            for hash, list in pairs(index.objects) do
                for _, reg in ipairs(list) do offerEntity(reg, closestObject(reg, hash, from, now)) end
            end
        end
    end

    local function offerPool(pool, one)
        local entity = one.entity
        if entity == ped or not DoesEntityExist(entity) or #(GetEntityCoords(entity) - from) > CROWD then return end
        for _, reg in ipairs(pool.regs) do
            local match
            if reg.global and looking and not isLookedAt(entity) then match = false
            elseif reg.global == 'player' then match = one.player
            elseif reg.global == 'ped' then match = not one.player
            elseif reg.global then match = true
            else match = reg.models[one.model] ~= nil end
            if match then offerEntity(reg, entity) end
        end
    end

    for kind, pool in pairs(index.pools) do
        local looked = looking and look.entity or nil
        if looked and not (DoesEntityExist(looked) and GetEntityType(looked) == TYPES[kind]) then looked = nil end
        if looked then
            offerPool(pool, { entity = looked, model = GetEntityModel(looked), player = kind == 'ped' and IsPedAPlayer(looked) })
        end
        if not looking or not pool.onlyGlobal then
            for _, one in ipairs(crowd(kind, pool, from, now)) do
                if one.entity ~= looked then offerPool(pool, one) end
            end
        end
    end

    -- At an open boot or bonnet only what belongs there stays in the car's menu, in its own order (client/doors.lua).
    local ranks = {}
    for _, spot in pairs(spots) do
        if spot.body and isLookedAt(spot.entity) and GetEntityType(spot.entity) == 2 then
            local rankOf = Core.OpenLidRank(spot.entity, look.coords)
            if rankOf then
                local kept = {}
                for _, entry in ipairs(spot.options) do
                    local rank = rankOf(entry.opt.name)
                    if rank then
                        ranks[entry] = rank
                        kept[#kept + 1] = entry
                    end
                end
                spot.options, spot.lid = kept, true
            end
        end
    end

    if cfg.LineOfSight ~= false then hideUnseen(spots, ped, now) end

    -- The closest spot wins. The spot already shown is kept unless another one is clearly closer, so two spots at
    -- about the same distance do not flicker.
    local best
    for _, spot in pairs(spots) do
        table.sort(spot.options, function(a, b)
            local first, second = ranks[a] or 0, ranks[b] or 0
            if first ~= second then return first < second end
            return a.opt.uid < b.opt.uid
        end)
        if #spot.options > 0 and (not best or spot.dist < best.dist) then best = spot end
    end
    local shownSpot = current and spots[current.key]
    if shownSpot and #shownSpot.options > 0 and best and best.key ~= current.key and shownSpot.dist - best.dist < 0.35 then
        best = shownSpot
    end
    return spots, best
end

---------------------------------------------------------------------------------------------------------------------
-- Showing it
---------------------------------------------------------------------------------------------------------------------
-- What to show is worked out JUDGE_MS apart (judge). Every frame only draws it where it is in the world and reads the keys.
--
-- Config.Interact.UI = 'ox_lib' shows the selected option as ox_lib's text UI instead of the menu on the spot. It has
-- nothing to pin to the world, so it shows whenever a spot is in range.
local JUDGE_MS = 50

local function oxLib()
    return cfg.UI == 'ox_lib' and Core.IsRunning('ox_lib')
end

local function hide()
    if not shown then return end
    if shown.ox then exports.ox_lib:hideTextUI() else Core.Menu.Close() end
    shown = nil
end

local function keyLabel()
    local label = GetControlInstructionalButton(0, cfg.Key or 38, true) or ''
    label = label:gsub('^t_', '')
    if label == '' or label:find('_') then return cfg.KeyLabel or 'E' end
    return label
end

local function selectedIndex()
    for i, entry in ipairs(current.options) do
        if entry.opt.uid == selectedUid then return i end
    end
    return 1
end

local function signature(spot)
    if not spot.sig then
        local uids = {}
        for i, entry in ipairs(spot.options) do uids[i] = entry.opt.uid .. entry.label end
        spot.sig = table.concat(uids, ',')
    end
    return spot.sig
end

-- The middle of a small prop, whose own point is usually where it stands on the ground. nil for anything bigger.
local SMALL = 1.6
local middles = {} -- [model] = the middle, or false

local function middleOf(entity)
    local model = GetEntityModel(entity)
    local middle = middles[model]
    if middle == nil then
        local low, high = GetModelDimensions(model)
        local size = high - low
        middle = math.max(size.x, size.y, size.z) <= SMALL and (low + high) * 0.5
        middles[model] = middle
    end
    return middle or nil
end

-- Where a spot is right now. The second value: it is that very place, not just somewhere on a thing as big as a car.
local SPINE = 24818
local function spotPosition(spot)
    local entity = spot.entity
    if not entity then return spot.pos, true end
    if not DoesEntityExist(entity) then return nil end
    if spot.bone then return GetWorldPositionOfEntityBone(entity, spot.bone), true end
    if spot.offset then return GetOffsetFromEntityInWorldCoords(entity, spot.offset.x, spot.offset.y, spot.offset.z), true end
    local kind = GetEntityType(entity)
    if kind == 1 and GetPedBoneIndex(entity, SPINE) ~= -1 then return GetPedBoneCoords(entity, SPINE, 0.0, 0.0, 0.0), true end
    local middle = kind == 3 and middleOf(entity)
    if middle then return GetOffsetFromEntityInWorldCoords(entity, middle.x, middle.y, middle.z), true end
    return GetEntityCoords(entity), false
end

-- How far from the crosshair a point in the world is, as a share of the screen height. nil: not on the screen.
local function fromCrosshair(at)
    local onScreen, x, y = GetScreenCoordFromWorldCoord(at.x, at.y, at.z)
    if not onScreen then return nil end
    local dx, dy = (x - 0.5) * Core.Menu.Aspect(), y - 0.5
    return math.sqrt(dx * dx + dy * dy)
end

---------------------------------------------------------------------------------------------------------------------
-- The pin: the point in the world the open menu stands on
---------------------------------------------------------------------------------------------------------------------
-- A handle, a person or a small prop has a place of its own. On a car or a wall it is the point that was looked at when the
-- menu opened. It stays there until the view has left it behind, then the menu opens again where you look.
local LEASH, OWN_LEASH = 0.24, 0.36 -- how far from the crosshair that is, as a share of the screen height
local TURNING = 50.0                -- degrees a second: the view is on its way somewhere, so nothing is pinned to it yet
local pin                           -- { key, coords } on the map, { key, entity, offset } on a thing, { key, own } on the spot

local function pinPosition()
    if pin.own then return (spotPosition(current)) end
    if not pin.entity then return pin.coords end
    if not DoesEntityExist(pin.entity) then return nil end
    return GetOffsetFromEntityInWorldCoords(pin.entity, pin.offset.x, pin.offset.y, pin.offset.z)
end

-- Is the current spot open because of what is looked at? Then it can be pinned to that point.
local function heldByLook()
    if not look.coords then return false end
    return onCrosshair(current) or isLookedAt(current.entity)
end

local function placePin()
    local held = heldByLook()
    local same = pin and pin.key == current.key and pin.lid == current.lid
    if same then
        local at = pinPosition()
        local off = at and fromCrosshair(at)
        if off and (not held or off <= (pin.own and OWN_LEASH or LEASH)) then return end
        if off and look.turn > TURNING and off < 0.45 then return end
    end
    local at, own = spotPosition(current)
    local off = own and at and fromCrosshair(at)
    if not held or (off and off <= OWN_LEASH) then
        if same and pin.own then return end
        pin = { own = true }
    else
        if look.turn > TURNING then
            if not same then pin = nil end
            return
        end
        local point = look.coords
        pin = {}
        if current.entity then
            pin.entity, pin.offset = current.entity, GetOffsetFromEntityGivenWorldCoords(current.entity, point.x, point.y, point.z)
        else
            pin.coords = point
        end
    end
    pin.key, pin.lid = current.key, current.lid
end

---------------------------------------------------------------------------------------------------------------------
-- Using it
---------------------------------------------------------------------------------------------------------------------
local function use(entry)
    local opt, reg = entry.opt, entry.reg
    local entity = current.entity
    local data = {
        entity = entity,
        netId = entity and NetworkGetEntityIsNetworked(entity) and NetworkGetNetworkIdFromEntity(entity) or nil,
        coords = current.pos,
        distance = current.dist,
        name = opt.name,
    }
    for id, r in pairs(regs) do
        if r == reg then data.id = id break end
    end

    CreateThread(function()
        local ok, err = pcall(function()
            if opt.onSelect then opt.onSelect(data) end
            if opt.event then TriggerEvent(opt.event, data) end
            if opt.serverEvent then
                -- An entity handle means nothing to the server, it gets the netId.
                TriggerServerEvent(opt.serverEvent, { id = data.id, netId = data.netId, coords = data.coords, distance = data.distance, name = data.name })
            end
            if opt.command then ExecuteCommand(opt.command) end
        end)
        if not ok then
            print(('^1[%s] interaction "%s" (%s) failed: %s^7'):format(Core.Name, opt.name, reg.owner, tostring(err)))
        end
    end)
end

-- Brings what is on screen up to date with the current spot.
local function sync(index)
    local ox, sig = oxLib(), signature(current)
    if shown and shown.ox ~= ox then hide() end
    if shown and shown.pin == pin and shown.sig == sig and shown.index == index then return end

    if ox then
        local entry = current.options[index]
        local text = ('**[%s]** %s'):format(keyLabel(), entry.label)
        -- Two spaces and a line break: a new line in markdown.
        if #current.options > 1 then text = ('%s  \n%s %d / %d'):format(text, cfg.ScrollLabel or 'Scroll', index, #current.options) end
        exports.ox_lib:showTextUI(text, { position = cfg.OxPosition or 'right-center', icon = entry.opt.icon })
    elseif shown and shown.pin == pin and shown.sig == sig then
        Core.Menu.Select(index)
    else
        local options = {}
        for i, entry in ipairs(current.options) do
            options[i] = { id = entry.opt.uid, label = entry.label, icon = entry.opt.icon }
        end
        local data = { options = options, index = index, key = keyLabel(), showKey = cfg.ShowKey == true }
        if shown and shown.pin == pin then Core.Menu.Change(data) else Core.Menu.Open(data) end
    end
    shown = { ox = ox, pin = pin, sig = sig, index = index }
end

-- Every frame while a menu is open: scrolling and the interact key, which are only taken from the game then.
local function readKeys()
    local count = #current.options
    local index = shown.index
    DisableControlAction(0, cfg.Key or 38, true)
    if count > 1 then
        for i = 1, #SCROLL_BLOCK do DisableControlAction(0, SCROLL_BLOCK[i], true) end
        if inVehicle then
            for i = 1, #SCROLL_BLOCK_VEHICLE do DisableControlAction(0, SCROLL_BLOCK_VEHICLE[i], true) end
        end
        HudWeaponWheelIgnoreSelection()
        if IsDisabledControlJustPressed(0, SCROLL_UP) then index = index == 1 and count or index - 1
        elseif IsDisabledControlJustPressed(0, SCROLL_DOWN) then index = index == count and 1 or index + 1 end
        if index ~= shown.index then
            selectedUid = current.options[index].opt.uid
            sync(index)
        end
    end
    if IsDisabledControlJustPressed(0, cfg.Key or 38) then
        local now = GetGameTimer()
        if now - lastUse > 300 then
            lastUse = now
            if not shown.ox then Core.Menu.Press() end
            use(current.options[index])
            nextScan, nextJudge = 0, 0 -- options may have changed
        end
    end
end

local function setCurrent(spot)
    -- Same spot as before: take the new data but keep the selection. A lid that opened or shut makes it a new menu.
    if spot ~= current and not (current and spot and spot.key == current.key and spot.lid == current.lid) then selectedUid = nil end
    current = spot
    if not spot then pin = nil end
end

---------------------------------------------------------------------------------------------------------------------
-- Dots on the spots, and one on the crosshair while something is in reach and no menu is open (the menu has its own)
---------------------------------------------------------------------------------------------------------------------
local dotLoaded = false
local dots = {}      -- by spot key, since the spots are made anew all the time: they grow and fade instead of jumping
local judged = 0     -- counts judgements: a dot not wanted by the last one fades away
local cross = { size = 9.0, alpha = 0.0, wanted = 0.0 }
local MAX_DOTS = 24  -- the game places 32 things a frame at most, and other scripts want some

local function loadDot()
    if not dotLoaded then
        local txd = CreateRuntimeTxd(DOT_TXD)
        CreateRuntimeTextureFromImage(txd, DOT, 'assets/dot.png')
        dotLoaded = true
    end
end

-- `size` in pixels at 1080p. `at` is only read again every frame when the spot moves.
local function wantDot(key, spot, at, size, alpha)
    local dot = dots[key]
    if not dot then
        dot = { size = size * 0.4, alpha = 0.0 }
        dots[key] = dot
    end
    dot.moving = dot.at ~= nil and #(dot.at - at) > 0.002
    dot.spot, dot.at, dot.wantedSize, dot.wanted, dot.judged = spot, at, size, alpha, judged
end

-- The dots are drawn every frame, but once they have grown to their size only what the game needs for that is done.
local function drawDot(size, alpha, x, y, aspect)
    local h = size / 1080.0
    DrawSprite(DOT_TXD, DOT, x, y, h / aspect, h, 0.0, 232, 217, 176, math.floor(alpha)) -- the theme's sand
end

local function drawDots(aspect, step)
    local drawn = 0
    for key, dot in pairs(dots) do
        local wanted = dot.judged == judged and dot.wanted or 0.0
        if dot.alpha ~= wanted or dot.size ~= dot.wantedSize then
            dot.alpha = dot.alpha + (wanted - dot.alpha) * (wanted > 0.0 and step or math.min(1.0, step * 2.0))
            dot.size = dot.size + (dot.wantedSize - dot.size) * step
            if math.abs(dot.alpha - wanted) < 1.0 and math.abs(dot.size - dot.wantedSize) < 0.05 then dot.alpha, dot.size = wanted, dot.wantedSize end
        end
        if dot.alpha < 4.0 and wanted == 0.0 then
            dots[key] = nil
        elseif drawn < MAX_DOTS then
            drawn = drawn + 1
            if dot.moving and wanted > 0.0 then dot.at = spotPosition(dot.spot) or dot.at end
            SetDrawOrigin(dot.at.x, dot.at.y, dot.at.z, 0)
            drawDot(dot.size, dot.alpha, 0.0, 0.0, aspect)
        end
    end
    return drawn > 0
end

local function drawCrosshair(aspect, step)
    if cross.wanted == 0.0 and cross.alpha < 4.0 then return false end
    cross.alpha = cross.alpha + (cross.wanted - cross.alpha) * step
    if cross.alpha < 4.0 then return cross.wanted > 0.0 end
    drawDot(cross.size, cross.alpha, 0.5, 0.5, aspect)
    return true
end

---------------------------------------------------------------------------------------------------------------------
-- Which spot is open
---------------------------------------------------------------------------------------------------------------------
-- 'look': the part or spot closest to the crosshair wins, and the thing itself when no part of it is.
local PART_RADIUS, ON_SPOT, LOOSE_RADIUS = 0.8, 0.55, 1.5

local function spotArea(spot, pos)
    if not spot.areaBone or not spot.entity then return pos end
    local bone = GetEntityBoneIndexByName(spot.entity, spot.areaBone)
    if bone == -1 then return pos end
    return (pos + GetWorldPositionOfEntityBone(spot.entity, bone)) * 0.5
end

-- A handle on the far side of a car has no dot and can't be picked through the car.
local function onNearSide(spot, pos)
    if not spot.bone or GetEntityType(spot.entity) ~= 2 then return true end
    local at = GetOffsetFromEntityGivenWorldCoords(spot.entity, pos.x, pos.y, pos.z)
    if math.abs(at.x) < 0.3 then return true end
    local cam = GetFinalRenderedCamCoord()
    local eye = GetOffsetFromEntityGivenWorldCoords(spot.entity, cam.x, cam.y, cam.z)
    return at.x * eye.x > 0.0
end

local function pickLook()
    local eye = GetFinalRenderedCamCoord()
    local solid = look.entity and GetEntityType(look.entity) ~= 3 -- a car or a person hides what is behind it
    local best, bestAt, body, loose, looseAt
    local inReach = false

    for key, spot in pairs(spots) do
        local pos = spotPosition(spot)
        local looked = isLookedAt(spot.entity)
        if pos and onCrosshair(spot) then
            if #spot.options > 0 then body, inReach = spot, true end
        elseif pos and looked and look.door and spot.areaBone == look.door and #spot.options > 0 then
            -- An open door or its doorway is looked at: it wins, wherever its handle is.
            if fromCrosshair(pos) then spot.dot = pos end
            best, bestAt, inReach = spot, -1.0, true
        elseif pos and onNearSide(spot, pos) then
            local distance = fromCrosshair(pos)
            local hidden = solid and not looked and #(pos - eye) > #(look.coords - eye) + 0.5
            if distance and not hidden then
                spot.dot = pos
                local usable = #spot.options > 0
                inReach = inReach or usable
                local hold = current and current.key == key and 1.15 or 1.0 -- the open one lets go a little later
                -- Picked when its dot is by the crosshair, or when you look at the part of the thing it belongs to.
                local picked = distance <= (cfg.AimRadius or 0.06) * (hold > 1.0 and 1.5 or 1.0)
                if usable and look.coords and (looked or not spot.entity) then
                    local area = spotArea(spot, pos)
                    local off = math.min(#(look.coords - area), #(look.coords - pos))
                    if off <= (spot.radius or (looked and PART_RADIUS or ON_SPOT)) * hold then
                        picked = true
                        distance = math.min(distance, fromCrosshair(area) or distance)
                    elseif looked and not solid and off <= LOOSE_RADIUS and (not looseAt or distance < looseAt) then
                        loose, looseAt = spot, distance
                    end
                end
                -- The one closest to the crosshair wins, wherever the player stands. That can be one out of reach: then
                -- nothing opens, instead of another one that happens to be closer to the player.
                if picked and (not bestAt or distance / hold < bestAt) then best, bestAt = spot, distance / hold end
            end
        end
    end

    if best then
        if #best.options == 0 then best = body end
    else
        best = body or loose
    end
    return best, inReach
end

-- 'aim': only the crosshair on a dot opens a menu.
local function pickAim()
    local best, bestDistance
    local inReach = false
    for key, spot in pairs(spots) do
        local pos = spotPosition(spot)
        local distance = pos and fromCrosshair(pos)
        if distance then
            spot.dot = pos
            if #spot.options > 0 then
                inReach = true
                -- The spot already open lets go a little later, so it does not flicker on the edge.
                local limit = (cfg.AimRadius or 0.06) * (current and current.key == key and 1.5 or 1.0)
                if distance <= limit and (not bestDistance or distance < bestDistance) then best, bestDistance = spot, distance end
            end
        end
    end
    return best, inReach
end

local still = {} -- how things were at the last scan

-- Nothing to judge again: the view has not moved since last time. Things around may have, so not for longer than REST_MS.
local REST_MS = 300
local rest = { at = 0 }

local function isAtRest(now)
    local cam, forward = GetFinalRenderedCamCoord(), cameraForward()
    if rest.cam and now - rest.at < REST_MS and now - lastUse > 1500 and not changed
        and #(cam - rest.cam) < 0.02 and #(forward - rest.forward) < 0.004 then return true end
    rest.at, rest.cam, rest.forward = now, cam, forward
    return false
end

-- Is a new scan needed? Every ScanInterval, and a third as often while neither the player nor the view has moved.
local function scanDue(ped, now)
    if now >= nextScan + 2 * (cfg.ScanInterval or 200) then return true end
    if now < nextScan then return false end
    if changed or now - lastUse < 1500 or look.entity ~= still.entity or look.door ~= still.door then return true end
    if #(GetEntityCoords(ped) - still.from) > 0.15 then return true end
    if (look.coords == nil) ~= (still.coords == nil) then return true end
    return look.coords ~= nil and #(look.coords - still.coords) > 0.15
end

-- What is looked at, which spots there are, which one is open and where its menu stands.
local function judge(ped, now)
    judged = judged + 1
    inVehicle = IsPedInAnyVehicle(ped, false)
    if lookMode() then
        local before = look.entity
        look.entity, look.coords, look.door = lookAtDoors(ped)
        local forward = cameraForward()
        local seconds = math.max(0.02, (now - (look.at or now)) / 1000)
        look.turn = look.forward and math.deg(#(forward - look.forward)) / seconds or 0.0
        look.forward, look.at = forward, now
        -- Something new under the crosshair: its options are looked up at once.
        if look.entity ~= before and look.entity then nextScan = 0 end
    end

    local nearest
    if scanDue(ped, now) then
        nextScan, changed = now + (cfg.ScanInterval or 200), false
        still.from, still.entity, still.door, still.coords = GetEntityCoords(ped), look.entity, look.door, look.coords
        spots, nearest = scan(ped)
        if not aimMode() then setCurrent(nearest) end
    end

    cross.wanted = 0.0
    if aimMode() then
        for _, spot in pairs(spots) do spot.dot = nil end
        local best, inReach
        if lookMode() then best, inReach = pickLook() else best, inReach = pickAim() end
        setCurrent(best)
        if inReach and not best then cross.wanted, cross.size = 200.0, 8.0 end
    end

    if current and not oxLib() then
        if spotPosition(current) then placePin() else setCurrent(nil) end
        -- Off the screen: nothing is open, so the keys stay the game's.
        local at = pin and pinPosition()
        if at and not fromCrosshair(at) then setCurrent(nil) end
    end

    if aimMode() then
        for key, spot in pairs(spots) do
            if spot.dot and spot ~= current then
                local usable = #spot.options > 0
                wantDot(key, spot, spot.dot, usable and 11.0 or 9.0, usable and 190.0 or 120.0)
            end
        end
    end

    if current and (pin or oxLib()) then sync(selectedIndex()) else hide() end
end

-- One frame of what is on the screen. True: the next frame is needed too.
local function drawFrame()
    local menu = Core.Menu.IsBusy()
    if not menu and not current and not next(dots) and cross.wanted == 0.0 and cross.alpha < 4.0 then return false end
    local pinned
    if current and pin and shown and not shown.ox then
        pinned = pinPosition()
        if not pinned then setCurrent(nil) hide() end -- it was deleted
    end
    local aspect, step = Core.Menu.Aspect(), math.min(1.0, GetFrameTime() * 14.0)
    local dotted = drawDots(aspect, step)
    local busy = menu and Core.Menu.Draw(pinned)
    if dotted or busy then ClearDrawOrigin() end
    local drawing = drawCrosshair(aspect, step) or dotted or busy
    if current and shown then
        readKeys()
        drawing = true
    end
    return drawing
end

CreateThread(function()
    if cfg.Enabled == false then return end
    loadDot()
    if not oxLib() then Core.Menu.Create() end

    while true do
        local now = GetGameTimer()
        if now >= nextJudge then
            local ped = not disabled and next(regs) and playerState()
            local pause = cfg.ScanInterval or 200 -- until the next look, when nothing is near
            if ped then
                local resting = isAtRest(now)
                if not resting then judge(ped, now) end
                if next(spots) then pause = resting and 2 * JUDGE_MS or JUDGE_MS elseif look.entity and not resting then pause = JUDGE_MS end
            else
                spots, look, judged, cross.wanted, rest.cam = {}, {}, judged + 1, 0.0, nil
                setCurrent(nil)
                hide()
            end
            nextJudge = now + pause
        end
        Wait(drawFrame() and 0 or math.max(0, nextJudge - GetGameTimer()))
    end
end)
