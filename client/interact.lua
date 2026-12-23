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
local disabled = false
local nextId, nextUid = 0, 0
local current            -- the spot being shown
local shown              -- what the page has been sent: { key, sig, index, x, y }
local selectedUid        -- the selected option, kept across rescans
local nextScan, lastScan, lastUse, targetSeq = 0, 0, 0, 0
local spots = {}         -- aim and look mode: every spot near you, by key
local look = {}          -- look mode: what the crosshair is on: { entity, coords }

local DOT_TXD, DOT = 'yecoyz_core_interact', 'dot'

-- Both 'aim' and 'look' use the crosshair and draw dots.
local function aimMode() return cfg.Mode ~= 'nearest' end
local function lookMode() return cfg.Mode ~= 'nearest' and cfg.Mode ~= 'aim' end

local POOLS = { vehicle = 'CVehicle', ped = 'CPed', object = 'CObject' }
local TYPES = { ped = 1, vehicle = 2, object = 3 }
-- Scroll up / down: the mouse wheel in every context the game has for it.
local SCROLL_UP = { 15, 17, 241 }
local SCROLL_DOWN = { 14, 16, 242 }
local SCROLL_BLOCK = { 14, 15, 16, 17, 81, 82, 99, 100, 241, 242, 261, 262 }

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
    regs[id] = reg
    return id
end

function C.RemoveInteraction(id)
    regs[id] = nil
end

function C.SetInteractionsDisabled(state)
    disabled = state == true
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
        if reg.owner == resource then regs[id] = nil end
    end
end)

---------------------------------------------------------------------------------------------------------------------
-- Finding the spot to show
---------------------------------------------------------------------------------------------------------------------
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
local nearVehicles, nearVehiclesAt = {}, -1000

local function lookAtDoors(ped)
    local entity, at = lookAt(ped)
    local eye, from, now = GetFinalRenderedCamCoord(), GetEntityCoords(ped), GetGameTimer()
    if now - nearVehiclesAt > 500 then
        nearVehicles, nearVehiclesAt = {}, now
        for _, vehicle in ipairs(GetGamePool('CVehicle')) do
            if #(GetEntityCoords(vehicle) - from) <= 7.0 then nearVehicles[#nearVehicles + 1] = vehicle end
        end
    end
    if #nearVehicles == 0 or IsPedInAnyVehicle(ped, false) then return entity, at end
    local reach = at and #(at - eye) or #(eye - from) + LOOK_REACH
    local vehicle, point, door = Core.OpenDoorAt(nearVehicles, eye, cameraForward(), reach, entity)
    if vehicle then return vehicle, point, door end
    return entity, at
end

local function isLookedAt(entity)
    return entity ~= nil and look.entity == entity and look.coords ~= nil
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
-- One list for all registrations, kept until the player has moved two metres or a second has passed.
local AROUND = 12.0
local around = { at = -FOUND_KEPT_MS, byModel = {} }

local function objectsAround(hash, from, now)
    if now - around.at >= FOUND_KEPT_MS or #(from - around.from) > 2.0 then
        around.at, around.from, around.byModel = now, from, {}
        for _, object in ipairs(GetGamePool('CObject')) do
            if #(GetEntityCoords(object) - from) <= AROUND then
                local model = GetEntityModel(object)
                local list = around.byModel[model]
                if not list then
                    list = {}
                    around.byModel[model] = list
                end
                list[#list + 1] = object
            end
        end
    end
    return around.byModel[hash]
end

local function scan(ped)
    local from = GetEntityCoords(ped)
    local now = GetGameTimer()
    local inVehicle = IsPedInAnyVehicle(ped, false)
    local hint = aimMode() and (cfg.HintDistance or 3.0) or 0.0 -- dots show this much further out than the reach
    local spots = {}
    local pools, pooled = {}, {}

    local function pool(kind, reg)
        pools[kind] = pools[kind] or {}
        pooled[kind] = pooled[kind] or {}
        if not pooled[kind][reg] then
            pooled[kind][reg] = true
            pools[kind][#pools[kind] + 1] = reg
        end
    end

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

    for id, reg in pairs(regs) do
        if reg.coords then
            offer(reg, nil, reg.coords)
        elseif reg.entity then
            if DoesEntityExist(reg.entity) then offerEntity(reg, reg.entity) else regs[id] = nil end
        elseif reg.netId then
            if NetworkDoesNetworkIdExist(reg.netId) then offerEntity(reg, NetworkGetEntityFromNetworkId(reg.netId)) end
        elseif reg.global then
            pool(reg.global == 'player' and 'ped' or reg.global, reg)
        else
            for hash, kind in pairs(reg.models) do
                if kind == 'object' then
                    if lookMode() then
                        for _, object in ipairs(objectsAround(hash, from, now) or {}) do offerEntity(reg, object) end
                    else
                        offerEntity(reg, closestObject(reg, hash, from, now))
                    end
                else
                    pool(kind, reg)
                end
            end
        end
    end

    -- Look mode: options for every car or person only show on the one looked at (offer), so the others need no work.
    local looking = lookMode()
    for kind, list in pairs(pools) do
        local onlyLooked = looking
        for _, reg in ipairs(list) do
            if not reg.global then onlyLooked = false break end
        end
        local entities
        if onlyLooked then
            local entity = look.entity
            entities = entity and DoesEntityExist(entity) and GetEntityType(entity) == TYPES[kind] and { entity } or {}
        else
            entities = GetGamePool(POOLS[kind])
        end
        for _, entity in ipairs(entities) do
            if entity ~= ped then
                local center = GetEntityCoords(entity)
                -- Cull by the entity's centre first; a bone can sit a few metres away from it (vehicles).
                if #(center - from) <= 12.0 then
                    local model = GetEntityModel(entity)
                    local isPlayer = kind == 'ped' and IsPedAPlayer(entity)
                    for _, reg in ipairs(list) do
                        local match
                        if reg.global and looking and not isLookedAt(entity) then match = false
                        elseif reg.global == 'player' then match = isPlayer
                        elseif reg.global == 'ped' then match = not isPlayer
                        elseif reg.global then match = true
                        else match = reg.models[model] == kind end
                        if match then offerEntity(reg, entity) end
                    end
                end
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

    if cfg.LineOfSight ~= false then
        for key, spot in pairs(spots) do
            if not spot.throughWalls and not isLookedAt(spot.entity) and not spotVisible(spot, ped) then spots[key] = nil end
        end
    end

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
-- Config.Interact.UI = 'ox_lib' shows the selected option as ox_lib's text UI instead of the menu on the spot. It has
-- nothing to pin to the world, so it shows whenever a spot is in range.
local function oxLib()
    return cfg.UI == 'ox_lib' and Core.IsRunning('ox_lib')
end

local function hide()
    if shown then
        local ox = shown.ox
        shown = nil
        if ox then exports.ox_lib:hideTextUI() else Core.SendUI('interact:hide') end
    end
end

local function keyLabel()
    local label = GetControlInstructionalButton(0, cfg.Key or 38, true) or ''
    label = label:gsub('^t_', '')
    if label == '' or label:find('_') then return cfg.KeyLabel or 'E' end
    return label
end

local function selectedIndex()
    if current then
        for i, entry in ipairs(current.options) do
            if entry.opt.uid == selectedUid then return i end
        end
    end
    return 1
end

local function spotPosition(spot)
    local entity = spot.entity
    if not entity then return spot.pos end
    if not DoesEntityExist(entity) then return nil end
    if spot.body and isLookedAt(entity) then return look.coords end
    if spot.bone then return GetWorldPositionOfEntityBone(entity, spot.bone) end
    if spot.offset then return GetOffsetFromEntityInWorldCoords(entity, spot.offset.x, spot.offset.y, spot.offset.z) end
    return GetEntityCoords(entity)
end

local function anchorPosition()
    return spotPosition(current)
end

local function signature()
    local uids = {}
    for i, entry in ipairs(current.options) do uids[i] = entry.opt.uid .. entry.label end
    return table.concat(uids, ',')
end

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

local function pressed(controls)
    for _, control in ipairs(controls) do
        if IsDisabledControlJustPressed(0, control) then return true end
    end
    return false
end

-- Runs every frame while a spot is in range.
local function frame()
    local pos = anchorPosition()
    if not pos then current = nil return end

    local ox = oxLib()
    local x, y
    if not ox then
        local onScreen
        onScreen, x, y = GetScreenCoordFromWorldCoord(pos.x, pos.y, pos.z)
        local atDoor = look.door ~= nil and current.areaBone == look.door and isLookedAt(current.entity)
        if not onScreen and not atDoor then hide() return end
        -- The handle of an open door can be behind the camera or far to the side: the menu is where you look then.
        if atDoor and (not onScreen or math.abs(x - 0.5) > 0.2 or math.abs(y - 0.5) > 0.25) then x, y = 0.5, 0.5 end
        if current.body and isLookedAt(current.entity) then x, y = 0.5, 0.5 end -- on the crosshair, perfectly still
    end

    local count = #current.options
    local index = selectedIndex()

    -- The keys are only taken from the game while the menu is on screen.
    DisableControlAction(0, cfg.Key or 38, true)
    if count > 1 then
        for _, control in ipairs(SCROLL_BLOCK) do DisableControlAction(0, control, true) end
        HudWeaponWheelIgnoreSelection()
        if pressed(SCROLL_UP) then index = index == 1 and count or index - 1
        elseif pressed(SCROLL_DOWN) then index = index == count and 1 or index + 1 end
        selectedUid = current.options[index].opt.uid
    end

    local sig = signature()
    if not shown or shown.ox ~= ox or shown.key ~= current.key or shown.sig ~= sig or shown.index ~= index then
        if shown and shown.ox ~= ox then hide() end
        if not shown or shown.key ~= current.key then targetSeq = targetSeq + 1 end
        if ox then
            local entry = current.options[index]
            local text = ('**[%s]** %s'):format(keyLabel(), entry.label)
            -- Two spaces and a line break: a new line in markdown.
            if count > 1 then text = ('%s  \n%s %d / %d'):format(text, cfg.ScrollLabel or 'Scroll', index, count) end
            exports.ox_lib:showTextUI(text, { position = cfg.OxPosition or 'right-center', icon = entry.opt.icon })
            shown = { ox = true, key = current.key, sig = sig, index = index }
            goto pressedKey
        end
        local options = {}
        for i, entry in ipairs(current.options) do
            options[i] = { id = entry.opt.uid, label = entry.label, icon = entry.opt.icon }
        end
        Core.SendUI('interact:show', {
            target = targetSeq,
            options = options,
            index = index,
            key = keyLabel(),
            showKey = cfg.ShowKey == true,
            scrollLabel = cfg.ScrollLabel,
            x = x,
            y = y,
            marker = not aimMode(), -- aim mode draws its own dot on the spot
        })
        shown = { ox = false, key = current.key, sig = sig, index = index, x = x, y = y }
    elseif not ox and math.abs(x - shown.x) + math.abs(y - shown.y) > 0.0008 then
        Core.SendUI('interact:move', { x = x, y = y })
        shown.x, shown.y = x, y
    end

    ::pressedKey::
    if IsDisabledControlJustPressed(0, cfg.Key or 38) then
        local now = GetGameTimer()
        if now - lastUse > 300 then
            lastUse = now
            if not ox then Core.SendUI('interact:press') end
            use(current.options[index])
            nextScan = 0 -- options may have changed
        end
    end
end

local function setCurrent(spot)
    if spot ~= current then
        -- Same spot as before: take the new data but keep the selection. A lid that opened or shut makes it a new menu.
        if not (current and spot and spot.key == current.key and spot.lid == current.lid) then selectedUid = nil end
        if not spot then hide() end
    end
    current = spot
end

---------------------------------------------------------------------------------------------------------------------
-- Aim mode: dots on the spots, a crosshair dot in reach, the menu on the spot the crosshair is on
---------------------------------------------------------------------------------------------------------------------
local dotLoaded = false

local function loadDot()
    if not dotLoaded then
        local txd = CreateRuntimeTxd(DOT_TXD)
        CreateRuntimeTextureFromImage(txd, DOT, 'assets/dot.png')
        dotLoaded = true
    end
end

-- `size` in pixels at 1080p.
local function drawDot(x, y, size, alpha, aspect)
    local h = size / 1080.0
    DrawSprite(DOT_TXD, DOT, x, y, h / aspect, h, 0.0, 232, 217, 176, alpha) -- the theme's sand
end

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

-- Dots grow and fade towards what they should be instead of jumping. By spot key, since the spots are made anew all the time.
local dotState = {}

local function easeDot(key, x, y, size, alpha, aspect)
    local dot = dotState[key]
    if not dot then
        dot = { size = size * 0.4, alpha = 0.0 }
        dotState[key] = dot
    end
    local step = math.min(1.0, GetFrameTime() * 14.0)
    dot.size = dot.size + (size - dot.size) * step
    dot.alpha = dot.alpha + (alpha - dot.alpha) * step
    dot.drawn = GetGameTimer()
    drawDot(x, y, dot.size, math.floor(dot.alpha), aspect)
end

local function forgetDots()
    local now = GetGameTimer()
    for key, dot in pairs(dotState) do
        if now - dot.drawn > 150 then dotState[key] = nil end
    end
end

local function lookFrame()
    local aspect = GetAspectRatio(false)
    local eye = GetFinalRenderedCamCoord()
    local solid = look.entity and GetEntityType(look.entity) ~= 3 -- a car or a person hides what is behind it
    local best, bestAt, body, loose, looseAt
    local inReach = false

    -- How far from the crosshair a point in the world is, as a share of the screen height.
    local function fromCrosshair(at)
        local onScreen, x, y = GetScreenCoordFromWorldCoord(at.x, at.y, at.z)
        if not onScreen then return nil end
        local dx, dy = (x - 0.5) * aspect, y - 0.5
        return math.sqrt(dx * dx + dy * dy), x, y
    end

    for key, spot in pairs(spots) do
        spot.visible = false
        local pos = spotPosition(spot)
        local looked = isLookedAt(spot.entity)
        if pos and spot.body and looked then
            if #spot.options > 0 then body, inReach = spot, true end
        elseif pos and looked and look.door and spot.areaBone == look.door and #spot.options > 0 then
            -- An open door or its doorway is looked at: it wins, wherever its handle is.
            local distance, x, y = fromCrosshair(pos)
            spot.visible, spot.x, spot.y = distance ~= nil, x, y
            best, bestAt, inReach = spot, -1.0, true
        elseif pos and onNearSide(spot, pos) then
            local distance, x, y = fromCrosshair(pos)
            local hidden = solid and not looked and #(pos - eye) > #(look.coords - eye) + 0.5
            if distance and not hidden then
                spot.visible, spot.x, spot.y = true, x, y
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
    setCurrent(best)

    loadDot()
    for _, spot in pairs(spots) do
        if spot.visible then
            if spot == best then easeDot(spot.key, spot.x, spot.y, 16.0, 255, aspect)
            elseif #spot.options > 0 then easeDot(spot.key, spot.x, spot.y, 11.0, 190, aspect)
            else easeDot(spot.key, spot.x, spot.y, 9.0, 120, aspect) end
        end
    end
    if best and best == body then easeDot('crosshair', 0.5, 0.5, 16.0, 255, aspect)
    elseif inReach then easeDot('crosshair', 0.5, 0.5, 9.0, 200, aspect) end
    forgetDots()
end

-- 'aim', every frame while any spot is near: picks the spot under the crosshair and draws the dots.
local function aimFrame()
    local aspect = GetAspectRatio(false)
    local best, bestDistance
    local inReach = false
    for key, spot in pairs(spots) do
        spot.visible = false
        local pos = spotPosition(spot)
        if pos then
            local onScreen, x, y = GetScreenCoordFromWorldCoord(pos.x, pos.y, pos.z)
            if onScreen then
                spot.visible, spot.x, spot.y = true, x, y
                if #spot.options > 0 then
                    inReach = true
                    local dx, dy = (x - 0.5) * aspect, y - 0.5
                    local distance = math.sqrt(dx * dx + dy * dy)
                    -- The spot already open lets go a little later, so it does not flicker on the edge.
                    local limit = (cfg.AimRadius or 0.06) * (current and current.key == key and 1.5 or 1.0)
                    if distance <= limit and (not bestDistance or distance < bestDistance) then
                        best, bestDistance = spot, distance
                    end
                end
            end
        end
    end
    setCurrent(best)

    loadDot()
    for _, spot in pairs(spots) do
        if spot.visible then
            if spot == best then
                drawDot(spot.x, spot.y, 18.0, 255, aspect)
            elseif #spot.options > 0 then
                drawDot(spot.x, spot.y, 13.0, 235, aspect)
            else
                drawDot(spot.x, spot.y, 10.0, 170, aspect)
            end
        end
    end
    if inReach then drawDot(0.5, 0.5, 8.0, best and 255 or 210, aspect) end
end

CreateThread(function()
    if cfg.Enabled == false then return end
    local interval = cfg.ScanInterval or 200

    while true do
        local sleep = interval
        local ped = not disabled and next(regs) and playerState()
        if ped then
            local now = GetGameTimer()
            if lookMode() then
                local before = look.entity
                look.entity, look.coords, look.door = lookAtDoors(ped)
                -- Something new under the crosshair: its options are looked up at once, at most every 50 ms.
                if look.entity ~= before and look.entity then nextScan = math.min(nextScan, lastScan + 50) end
                if look.entity then sleep = 50 end
            end
            if now >= nextScan then
                lastScan = now
                nextScan = now + interval
                local all, best = scan(ped)
                if aimMode() then
                    spots = all
                    local spot = current and all[current.key]
                    setCurrent(spot and #spot.options > 0 and spot or nil)
                else
                    setCurrent(best)
                end
            end
            if aimMode() and next(spots) then
                if lookMode() then lookFrame() else aimFrame() end
                sleep = 0
            end
            if current then
                frame()
                if current then sleep = 0 end
            end
        else
            spots, look = {}, {}
            setCurrent(nil)
        end
        Wait(sleep)
    end
end)
