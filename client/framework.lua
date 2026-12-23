-- Client framework layer for the local player. Exported in client/exports.lua.
local fw = Core.Framework
local ESX, QB
if fw == 'esx' then
    ESX = exports.es_extended:getSharedObject()
elseif fw == 'qb' then
    QB = exports['qb-core']:GetCoreObject()
end
local qbx = fw == 'qbox' and exports.qbx_core or nil

local C = {}
Core.Client = C
Core.Loaded = false

function C.GetFramework() return fw end
function C.GetInventory() return Core.UsesOxInventory() and 'ox_inventory' or 'framework' end
function C.GetObject() return ESX or QB end

function C.IsPlayerLoaded()
    if Core.Loaded then return true end
    -- ESX.PlayerLoaded on the shared object is a copy that never updates, so ask es_extended.
    if ESX then return ESX.IsPlayerLoaded() == true end
    if qbx or QB then return LocalPlayer.state.isLoggedIn == true end
    return NetworkIsPlayerActive(PlayerId())
end

-- Stops spawnmanager from spawning the player on its own (multicharacter scripts spawn them).
function C.DisableSpawnManager()
    if Core.IsRunning('spawnmanager') then exports.spawnmanager:setAutoSpawn(false) end
end

-- The framework's raw player data.
function C.GetPlayerData()
    if ESX then return ESX.GetPlayerData() end
    if qbx then return qbx:GetPlayerData() end
    if QB then return QB.Functions.GetPlayerData() end
    return {}
end

function C.GetIdentifier()
    local data = C.GetPlayerData()
    if ESX then return data.identifier end
    return data.citizenid
end

-- The job is asked for many times a second (every interaction with `jobs` or a canInteract that looks at it), and
-- reading the player data copies all of it out of the framework: about a millisecond each time. So the job is kept
-- for a while, and the framework's events drop it as soon as it changes.
local JOB_KEPT_MS = 10000
local job, jobRead

local function dropJob() jobRead = nil end
for _, event in ipairs({
    'esx:playerLoaded', 'esx:onPlayerLogout', 'esx:setJob',
    'QBCore:Client:OnPlayerLoaded', 'QBCore:Client:OnPlayerUnload', 'QBCore:Client:OnJobUpdate',
    'QBCore:Client:SetDuty', 'QBCore:Player:SetPlayerData',
}) do
    RegisterNetEvent(event, dropJob)
end

function C.GetJob()
    local now = GetGameTimer()
    if not jobRead or now - jobRead >= JOB_KEPT_MS then
        job, jobRead = Core.NormalizeJob(C.GetPlayerData().job), now
    end
    return job
end

function C.HasJob(jobs, minGrade)
    local job = C.GetJob()
    if not job then return false end
    if type(jobs) == 'string' then jobs = { jobs } end
    for key, value in pairs(jobs) do
        local name, grade = value, minGrade
        if type(key) == 'string' then name, grade = key, value end
        if job.name == name and job.grade >= (tonumber(grade) or 0) then return true end
    end
    return false
end

-- { firstname, lastname, dob, sex (0 male / 1 female), phone, nationality }
function C.GetCharacter()
    local data = C.GetPlayerData()
    if ESX then
        local sex = data.sex
        return {
            firstname = data.firstName or '',
            lastname = data.lastName or '',
            dob = data.dateofbirth,
            sex = (sex == 'f' or sex == 1 or sex == '1') and 1 or 0,
            phone = data.phoneNumber or data.phone_number,
            height = data.height,
        }
    end
    local info = data.charinfo or {}
    return {
        firstname = info.firstname or '',
        lastname = info.lastname or '',
        dob = info.birthdate,
        sex = tonumber(info.gender) or 0,
        phone = info.phone,
        nationality = info.nationality,
    }
end

function C.GetName()
    local char = C.GetCharacter()
    return char.firstname, char.lastname
end

function C.GetFullName()
    local first, last = C.GetName()
    local name = ((first or '') .. ' ' .. (last or '')):gsub('^%s+', ''):gsub('%s+$', '')
    if name == '' then return GetPlayerName(PlayerId()) end
    return name
end

-- 0 male, 1 female
function C.GetSex()
    return C.GetCharacter().sex
end

function C.GetMoney(account)
    account = account or 'cash'
    local data = C.GetPlayerData()
    if ESX then
        local name = account == 'cash' and 'money' or account
        for _, acc in ipairs(data.accounts or {}) do
            if acc.name == name then return acc.money or 0 end
        end
        return 0
    end
    if fw == 'standalone' then
        if account == 'cash' and Core.UsesOxInventory() then return exports.ox_inventory:GetItemCount(Config.MoneyItem) or 0 end
        return 0
    end
    local amount = data.money and data.money[account]
    -- Dirty money isn't a QBCore / Qbox account: with ox_inventory it is an item.
    if amount == nil and Core.UsesOxInventory() then amount = exports.ox_inventory:GetItemCount(account) end
    return amount or 0
end

function C.GetItemCount(item, metadata)
    if Core.UsesOxInventory() then return exports.ox_inventory:GetItemCount(item, metadata) or 0 end
    local data = C.GetPlayerData()
    local count = 0
    for _, entry in pairs(ESX and data.inventory or data.items or {}) do
        if entry.name == item then count = count + (entry.count or entry.amount or 0) end
    end
    return count
end

function C.HasItem(item, count, metadata)
    count = tonumber(count) or 1
    if type(item) == 'table' then
        for _, name in ipairs(item) do
            if C.GetItemCount(name, metadata) >= count then return true end
        end
        return false
    end
    return C.GetItemCount(item, metadata) >= count
end

-- The weapon item in the player's hands: { name, slot, hash, metadata }, or nil. ox_inventory and the QBCore / Qbox
-- weapon scripts (qb-weapons) know which item it is; without them it is nil. Changes fire
-- `yecoyz_core:client:weaponChanged (weapon|nil)`, also when the weapon's metadata changes (ammo, durability).
local current
local function weaponOf(item)
    if type(item) ~= 'table' or type(item.name) ~= 'string' then return nil end
    return {
        name = item.name,
        slot = item.slot,
        hash = item.hash or joaat(item.name),
        metadata = item.metadata or item.info or {},
    }
end

local function weaponChanged(item)
    current = weaponOf(item)
    TriggerEvent('yecoyz_core:client:weaponChanged', current)
end

function C.GetCurrentWeapon()
    if Core.UsesOxInventory() then
        local ok, item = pcall(function() return exports.ox_inventory:getCurrentWeapon() end)
        return ok and weaponOf(item) or nil
    end
    return current
end

if Core.UsesOxInventory() then
    AddEventHandler('ox_inventory:currentWeapon', weaponChanged)
elseif fw == 'qb' or fw == 'qbox' then
    RegisterNetEvent('weapons:client:SetCurrentWeapon', function(data, armed)
        weaponChanged(armed and data or nil)
    end)
end

-- Marks the inventory busy (true) or free (false): while busy it can't be opened and no item can be used (ox_inventory
-- `invBusy`, the QBCore / Qbox `inv_busy` state). For a moment the player's hands are taken, e.g. clearing a jammed gun.
function C.SetInventoryBusy(state)
    state = state == true
    if Core.UsesOxInventory() then
        LocalPlayer.state:set('invBusy', state, false)
    elseif fw == 'qb' or fw == 'qbox' then
        LocalPlayer.state:set('inv_busy', state, true)
    end
end
