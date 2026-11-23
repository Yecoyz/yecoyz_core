-- Clothing on the client: read what the player wears and put clothes on, for outfits from other scripts (gang
-- outfits, disguises). Only clothes (components and props), never the face, hair or tattoos, so it works the same next
-- to any clothing script (yecoyz_appearance, illenium-appearance, fivem-appearance, qb-clothing, esx skinchanger).
-- Nothing is saved in the clothing script: the player's own saved look comes back when they log in again.
local C = Core.Client

-- Clothing components (no face 0 and no hair 2) and props that make an outfit.
local COMPONENTS = { 1, 3, 4, 5, 6, 7, 8, 9, 10, 11 }
local PROPS = { 0, 1, 2, 6, 7 }

local MALE, FEMALE = joaat('mp_m_freemode_01'), joaat('mp_f_freemode_01')

--- The body the clothes are made for: 'male' / 'female' for the online characters, 'other' for any other ped model
--- (their drawables don't match, so outfits can't be shared).
---@param ped? integer the player's ped by default
---@return string
function C.GetClothingBody(ped)
    local model = GetEntityModel(ped or PlayerPedId())
    if model == MALE then return 'male' end
    if model == FEMALE then return 'female' end
    return 'other'
end

--- What the ped wears: { body, components = { ['<id>'] = { d, t } }, props = { ['<id>'] = { d, t } } }. A prop with
--- d = -1 means none. Keys are strings so the table survives JSON.
---@param ped? integer
---@return table
function C.GetClothing(ped)
    ped = ped or PlayerPedId()
    local out = { body = C.GetClothingBody(ped), components = {}, props = {} }
    for _, id in ipairs(COMPONENTS) do
        out.components[tostring(id)] = { d = GetPedDrawableVariation(ped, id), t = GetPedTextureVariation(ped, id) }
    end
    for _, id in ipairs(PROPS) do
        out.props[tostring(id)] = { d = GetPedPropIndex(ped, id), t = GetPedPropTextureIndex(ped, id) }
    end
    return out
end

local function each(list, fn)
    if type(list) ~= 'table' then return end
    for key, v in pairs(list) do
        local id = math.tointeger(tonumber(key))
        if id and type(v) == 'table' then
            local d, t = math.tointeger(tonumber(v.d)), math.tointeger(tonumber(v.t)) or 0
            if d then fn(id, d, t) end
        end
    end
end

--- Puts clothes on the ped (GetClothing's shape; parts left out stay as they are). Returns false when the clothes are
--- for another body than the ped's.
---@param clothing table
---@param ped? integer
---@return boolean
function C.SetClothing(clothing, ped)
    if type(clothing) ~= 'table' then return false end
    ped = ped or PlayerPedId()
    if clothing.body and clothing.body ~= C.GetClothingBody(ped) then return false end
    each(clothing.components, function(id, d, t)
        if id ~= 0 and id ~= 2 and id <= 11 and d >= 0 then SetPedComponentVariation(ped, id, d, t, 0) end
    end)
    each(clothing.props, function(id, d, t)
        if id < 0 or id > 7 then return end
        if d < 0 then ClearPedProp(ped, id) else SetPedPropIndex(ped, id, d, t, true) end
    end)
    TriggerEvent('yecoyz_core:client:clothingChanged', clothing)
    return true
end

--- Whether the ped still wears these clothes (every part given). For "still in uniform" checks.
---@param clothing table
---@param ped? integer
---@return boolean
function C.IsWearing(clothing, ped)
    if type(clothing) ~= 'table' then return false end
    ped = ped or PlayerPedId()
    if clothing.body and clothing.body ~= C.GetClothingBody(ped) then return false end
    local wearing = true
    each(clothing.components, function(id, d, t)
        if id ~= 0 and id ~= 2 and id <= 11 and d >= 0 and (GetPedDrawableVariation(ped, id) ~= d or GetPedTextureVariation(ped, id) ~= t) then
            wearing = false
        end
    end)
    each(clothing.props, function(id, d, t)
        if id < 0 or id > 7 then return end
        local now = GetPedPropIndex(ped, id)
        if d < 0 then
            if now >= 0 then wearing = false end
        elseif now ~= d or GetPedPropTextureIndex(ped, id) ~= t then
            wearing = false
        end
    end)
    return wearing
end
