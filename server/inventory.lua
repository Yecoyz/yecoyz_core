-- Server inventory layer: ox_inventory when it runs (Config.Inventory), otherwise the framework inventory.
local S = Core.Server
local fw = Core.Framework
local ox = function() return Core.UsesOxInventory() end

local function qbItem(player, item)
    local data = player.Functions.GetItemByName(item)
    return data and (data.amount or data.count) or 0
end

function S.GetItemCount(source, item, metadata)
    if ox() then return exports.ox_inventory:GetItemCount(source, item, metadata) or 0 end
    local player = S.GetPlayer(source)
    if not player then return 0 end
    if fw == 'esx' then
        local data = player.getInventoryItem(item)
        return data and data.count or 0
    end
    return qbItem(player, item)
end

function S.HasItem(source, item, count, metadata)
    count = tonumber(count) or 1
    if type(item) == 'table' then
        -- Any of the items.
        for _, name in ipairs(item) do
            if S.GetItemCount(source, name, metadata) >= count then return true end
        end
        return false
    end
    return S.GetItemCount(source, item, metadata) >= count
end

function S.CanCarryItem(source, item, count, metadata)
    count = tonumber(count) or 1
    if ox() then return exports.ox_inventory:CanCarryItem(source, item, count, metadata) == true end
    local player = S.GetPlayer(source)
    if not player then return false end
    if fw == 'esx' then return not player.canCarryItem or player.canCarryItem(item, count) end
    if Core.IsRunning('qb-inventory') then
        local ok, result = pcall(function() return exports['qb-inventory']:CanAddItem(source, item, count) end)
        if ok then return result ~= false end
    end
    return true
end

function S.AddItem(source, item, count, metadata)
    count = tonumber(count) or 1
    if ox() then
        if not exports.ox_inventory:CanCarryItem(source, item, count, metadata) then return false end
        return exports.ox_inventory:AddItem(source, item, count, metadata) == true
    end
    local player = S.GetPlayer(source)
    if not player then return false end
    if fw == 'esx' then
        if player.canCarryItem and not player.canCarryItem(item, count) then return false end
        player.addInventoryItem(item, count)
        return true
    end
    return player.Functions.AddItem(item, count, false, metadata) ~= false
end

-- Only removes when the player has enough.
function S.RemoveItem(source, item, count, metadata)
    count = tonumber(count) or 1
    if ox() then
        -- ox removes only stacks whose metadata matches exactly, so count the same way: its loose match misses metadata
        -- with lists in it (a weapon's components).
        if (exports.ox_inventory:GetItemCount(source, item, metadata, metadata ~= nil) or 0) < count then return false end
        return exports.ox_inventory:RemoveItem(source, item, count, metadata) == true
    end
    if S.GetItemCount(source, item, metadata) < count then return false end
    local player = S.GetPlayer(source)
    if not player then return false end
    if fw == 'esx' then
        player.removeInventoryItem(item, count)
        return true
    end
    return player.Functions.RemoveItem(item, count) ~= false
end

-- Every stack of an item a player carries, with its slot and metadata (for unique items such as a phone with its own
-- number). ox_inventory and the QBCore / Qbox inventory keep metadata; the ESX inventory has none, so there it is one
-- entry with the count, no slot and empty metadata.
--   Core.GetItemsByName(source, 'burner') -> { { slot = 3, count = 1, metadata = { serial = 'B7F3' } } }
local function bySlot(a, b) return (a.slot or 0) < (b.slot or 0) end
function S.GetItemsByName(source, item)
    if type(item) ~= 'string' then return {} end
    local list = {}
    if ox() then
        local found = exports.ox_inventory:Search(source, 'slots', item)
        for _, data in pairs(type(found) == 'table' and found or {}) do
            list[#list + 1] = { slot = data.slot, count = data.count or 1, metadata = data.metadata or {} }
        end
        table.sort(list, bySlot)
        return list
    end
    local player = S.GetPlayer(source)
    if not player then return list end
    if fw == 'esx' then
        local count = S.GetItemCount(source, item)
        if count > 0 then list[1] = { count = count, metadata = {} } end
        return list
    end
    local items = player.PlayerData and player.PlayerData.items or {}
    for key, data in pairs(items) do
        if type(data) == 'table' and data.name == item then
            list[#list + 1] = { slot = data.slot or key, count = data.amount or data.count or 1, metadata = data.info or {} }
        end
    end
    table.sort(list, bySlot)
    return list
end

-- Replaces the metadata of the item in a player's slot. ox_inventory and the QBCore / Qbox inventory; false
-- otherwise (the ESX inventory has no metadata) or when the slot is empty.
function S.SetItemMetadata(source, slot, metadata)
    if math.type(slot) ~= 'integer' or type(metadata) ~= 'table' then return false end
    if ox() then
        if not exports.ox_inventory:GetSlot(source, slot) then return false end
        exports.ox_inventory:SetMetadata(source, slot, metadata)
        return true
    end
    if fw ~= 'qb' and fw ~= 'qbox' then return false end
    local player = S.GetPlayer(source)
    local items = player and player.PlayerData and player.PlayerData.items
    if type(items) ~= 'table' then return false end
    for key, data in pairs(items) do
        if type(data) == 'table' and (data.slot or key) == slot then
            data.info = metadata
            player.Functions.SetPlayerData('items', items)
            return true
        end
    end
    return false
end

-- Usable item through the framework: cb(source, item). With ox_inventory, items are made usable in its item
-- definitions (client export), but ox_inventory also runs ESX / QBCore usable items through its bridge.
function S.RegisterUsableItem(item, cb)
    if fw == 'esx' then
        local ESX = S.GetObject()
        ESX.RegisterUsableItem(item, function(source, _, data) cb(source, data) end)
        return true
    elseif fw == 'qbox' then
        exports.qbx_core:CreateUseableItem(item, function(source, data) cb(source, data) end)
        return true
    elseif fw == 'qb' then
        S.GetObject().Functions.CreateUseableItem(item, function(source, data) cb(source, data) end)
        return true
    end
    return false
end

-- Shared stashes (a gang safe, a business locker). The stash is made the first time it is opened.
--   Core.OpenStash(source, 'gang_12', { label = 'Grove safe', slots = 50, weight = 200000 })  -> true when it opened
-- ox_inventory (forceOpenInventory) and qb-inventory 2.x (OpenInventory); other inventories return false.
local stashes = {}
function S.OpenStash(source, id, data)
    if type(id) ~= 'string' or id == '' then return false end
    data = type(data) == 'table' and data or {}
    local label, slots, weight = data.label or id, tonumber(data.slots) or 50, tonumber(data.weight) or 100000
    if ox() then
        if not stashes[id] then
            exports.ox_inventory:RegisterStash(id, label, slots, weight)
            stashes[id] = true
        end
        return exports.ox_inventory:forceOpenInventory(source, 'stash', id) ~= false
    end
    if GetResourceState('qb-inventory') == 'started' then
        local ok = pcall(function()
            exports['qb-inventory']:OpenInventory(source, id, { label = label, maxweight = weight, slots = slots })
        end)
        return ok
    end
    return false
end

-- Puts items into a shared stash (made first if needed), e.g. a gang's earnings into its safe.
--   Core.AddStashItem('gang_12', 'weed_bag', 5, nil, { label = 'Grove safe', slots = 50, weight = 200000 })
-- -> true when they went in. ox_inventory and qb-inventory 2.x; other inventories return false.
function S.AddStashItem(id, item, count, metadata, data)
    count = math.tointeger(tonumber(count)) or 0
    if type(id) ~= 'string' or id == '' or type(item) ~= 'string' or count <= 0 then return false end
    data = type(data) == 'table' and data or {}
    if ox() then
        if not stashes[id] then
            exports.ox_inventory:RegisterStash(id, data.label or id, tonumber(data.slots) or 50, tonumber(data.weight) or 100000)
            stashes[id] = true
        end
        local ok, added = pcall(exports.ox_inventory.AddItem, exports.ox_inventory, id, item, count, metadata)
        return ok and added ~= false and added ~= nil
    end
    if GetResourceState('qb-inventory') == 'started' then
        local ok, added = pcall(function() return exports['qb-inventory']:AddItem(id, item, count, false, metadata, 'stash') end)
        return ok and added ~= false
    end
    return false
end
