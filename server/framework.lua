-- Server framework layer. Every function takes a player server id first (where it needs one) and works the same
-- on ESX, QBCore, Qbox and standalone. Exported in server/exports.lua.
local fw = Core.Framework
local ESX, QB
if fw == 'esx' then
    ESX = exports.es_extended:getSharedObject()
elseif fw == 'qb' then
    QB = exports['qb-core']:GetCoreObject()
end
local qbx = fw == 'qbox' and exports.qbx_core or nil

local S = {}
Core.Server = S

function S.GetFramework() return fw end
function S.GetInventory() return Core.UsesOxInventory() and 'ox_inventory' or 'framework' end

-- The framework's own object (ESX or QBCore). Qbox has none, use exports.qbx_core.
function S.GetObject() return ESX or QB end

---------------------------------------------------------------------------------------------------------------------
-- Players
---------------------------------------------------------------------------------------------------------------------
function S.GetPlayer(source)
    source = tonumber(source)
    if not source then return nil end
    if ESX then return ESX.GetPlayerFromId(source) end
    if qbx then return qbx:GetPlayer(source) end
    if QB then return QB.Functions.GetPlayer(source) end
    return nil
end

function S.GetPlayerFromIdentifier(identifier)
    if not identifier then return nil end
    if ESX then return ESX.GetPlayerFromIdentifier(identifier) end
    if qbx then return qbx:GetPlayerByCitizenId(identifier) end
    if QB then return QB.Functions.GetPlayerByCitizenId(identifier) end
    return nil
end

-- Server id of the player with this character identifier, if online.
function S.GetSourceFromIdentifier(identifier)
    local player = S.GetPlayerFromIdentifier(identifier)
    if not player then return nil end
    if ESX then return player.source end
    return player.PlayerData and player.PlayerData.source
end

-- Standalone has no "loaded" state, so anyone connected counts.
function S.IsPlayerLoaded(source)
    if fw == 'standalone' then return GetPlayerName(source) ~= nil end
    return S.GetPlayer(source) ~= nil
end

function S.GetLicense(source)
    return GetPlayerIdentifierByType(source, 'license')
end

-- The account the characters belong to, as the framework stores it: ESX's identifier without a character prefix
-- (the license without 'license:'), QBCore / Qbox and standalone 'license:...'. Works before a character is loaded.
function S.GetAccountIdentifier(source)
    if ESX then
        local identifier = ESX.GetIdentifier(source)
        return identifier
    end
    return S.GetLicense(source)
end

-- The character identifier: ESX identifier, QBCore / Qbox citizenid, standalone license.
function S.GetIdentifier(source)
    if fw == 'standalone' then return S.GetLicense(source) end
    local player = S.GetPlayer(source)
    if not player then return nil end
    if ESX then return player.identifier end
    return player.PlayerData.citizenid
end

-- Server ids of every player with a loaded character.
function S.GetPlayers()
    local list = {}
    if ESX then
        for _, xPlayer in pairs(ESX.GetExtendedPlayers()) do list[#list + 1] = xPlayer.source end
    elseif qbx or QB then
        local players = qbx and qbx:GetQBPlayers() or QB.Functions.GetQBPlayers()
        for source in pairs(players) do list[#list + 1] = tonumber(source) end
    else
        for _, id in ipairs(GetPlayers()) do list[#list + 1] = tonumber(id) end
    end
    return list
end

-- { firstname, lastname, dob, sex (0 male / 1 female), phone, nationality }
function S.GetCharacter(source)
    local player = S.GetPlayer(source)
    if not player then
        if fw == 'standalone' and GetPlayerName(source) then return { firstname = GetPlayerName(source), lastname = '', sex = 0 } end
        return nil
    end
    if ESX then
        local sex = player.get('sex')
        return {
            firstname = player.get('firstName') or '',
            lastname = player.get('lastName') or '',
            dob = player.get('dateofbirth'),
            sex = (sex == 'f' or sex == 1 or sex == '1') and 1 or 0,
            phone = Core.ReadPhoneScript(source, player.identifier) or player.get('phoneNumber') or player.get('phone_number'),
            height = player.get('height'),
        }
    end
    local info = player.PlayerData.charinfo or {}
    return {
        firstname = info.firstname or '',
        lastname = info.lastname or '',
        dob = info.birthdate,
        sex = tonumber(info.gender) or 0,
        phone = Core.ReadPhoneScript(source, player.PlayerData.citizenid) or info.phone,
        nationality = info.nationality,
    }
end

function S.GetName(source)
    local char = S.GetCharacter(source)
    if not char then return nil, nil end
    return char.firstname, char.lastname
end

function S.GetFullName(source)
    local first, last = S.GetName(source)
    if not first then return GetPlayerName(source) end
    local name = (first .. ' ' .. (last or '')):gsub('%s+$', '')
    if name == '' then return GetPlayerName(source) end
    return name
end

---------------------------------------------------------------------------------------------------------------------
-- Phone numbers. Config.Phone picks the phone script; 'auto' finds the first running one. GetCharacter().phone,
-- GetPhoneNumber and GetJobEmployees read the number from it first and fall back to the framework's own number.
---------------------------------------------------------------------------------------------------------------------
local phoneSystems = { 'sd-phone' }

local function phoneSystem()
    local wanted = Config.Phone or 'auto'
    if wanted ~= 'auto' then return wanted end
    for _, name in ipairs(phoneSystems) do
        if Core.IsRunning(name) then return name end
    end
    return 'none'
end

-- The phone script phone numbers are read from, or 'none' (the framework's number only).
function S.GetPhoneSystem() return phoneSystem() end

-- Phone scripts return strings, numbers, false or '' when there is no number.
local function toPhoneNumber(value)
    if type(value) == 'number' then value = value % 1 == 0 and ('%.0f'):format(value) or tostring(value) end
    if type(value) ~= 'string' or value == '' then return nil end
    return value
end

local phoneReaders = {
    ['sd-phone'] = function(source, identifier)
        local sd = exports['sd-phone']
        -- With SIM cards (unique phones) the number belongs to the SIM in the active phone, only known while online.
        if source and sd:isSimModeActive() then return sd:getSimNumber(source) end
        -- Never pass ensure: that would give a number to a character that never used the phone.
        if identifier then return sd:getPhoneNumberByIdentifier(identifier) end
        return nil
    end,
}

-- Internal (not exported): the phone script's number for a character, nil when there is no script or no number.
-- source = the player's server id when online, identifier = the character identifier.
function Core.ReadPhoneScript(source, identifier)
    local system = phoneSystem()
    local read = phoneReaders[system]
    if not read then return nil end
    local ok, value = pcall(read, tonumber(source), identifier)
    if not ok then
        if Config.Debug then print(('^1[yecoyz_core] %s could not read a phone number: %s^7'):format(system, tostring(value))) end
        return nil
    end
    return toPhoneNumber(value)
end

---------------------------------------------------------------------------------------------------------------------
-- Jobs
---------------------------------------------------------------------------------------------------------------------
function S.GetJob(source)
    local player = S.GetPlayer(source)
    if not player then return nil end
    if ESX then return Core.NormalizeJob(player.getJob and player.getJob() or player.job) end
    return Core.NormalizeJob(player.PlayerData.job)
end

function S.HasJob(source, jobs, minGrade)
    local job = S.GetJob(source)
    if not job then return false end
    if type(jobs) == 'string' then jobs = { jobs } end
    for key, value in pairs(jobs) do
        -- { 'police', 'sheriff' } or { police = 2, sheriff = 0 } (job = minimum grade)
        local name, grade = value, minGrade
        if type(key) == 'string' then name, grade = key, value end
        if job.name == name and job.grade >= (tonumber(grade) or 0) then return true end
    end
    return false
end

function S.GetJobs()
    if ESX then return ESX.GetJobs() end
    if qbx then return qbx:GetJobs() end
    if QB then return QB.Shared.Jobs end
    return {}
end

-- Job label and grade label of a job name and grade number.
function S.GetJobLabel(job, grade)
    local data = S.GetJobs()[job]
    if not data then return job, '' end
    local grades = data.grades or {}
    local g = grades[tostring(grade or 0)] or grades[tonumber(grade) or 0]
    if not g then return data.label or job, '' end
    return data.label or job, (ESX and g.label or g.name) or ''
end

-- Server ids of the online players in a job (optionally only those on duty).
function S.GetPlayersByJob(jobName, onDutyOnly)
    local list = {}
    for _, source in ipairs(S.GetPlayers()) do
        local job = S.GetJob(source)
        if job and job.name == jobName and (not onDutyOnly or job.onDuty) then list[#list + 1] = source end
    end
    return list
end

function S.SetJob(source, jobName, grade)
    local player = S.GetPlayer(source)
    if not player then return false end
    grade = tonumber(grade) or 0
    if ESX then
        if not ESX.DoesJobExist(jobName, grade) then return false end
        player.setJob(jobName, grade)
        return true
    end
    if qbx then return qbx:SetJob(player.PlayerData.citizenid, jobName, grade) ~= false end
    return player.Functions.SetJob(jobName, grade) ~= false
end

function S.SetDuty(source, onDuty)
    local player = S.GetPlayer(source)
    if not player then return false end
    onDuty = onDuty == true
    if ESX then
        local job = player.getJob()
        player.setJob(job.name, job.grade, onDuty)
    elseif qbx then
        qbx:SetJobDuty(player.PlayerData.citizenid, onDuty)
    else
        player.Functions.SetJobDuty(onDuty)
    end
    return true
end

---------------------------------------------------------------------------------------------------------------------
-- Money. Accounts: 'cash', 'bank' (and any other framework account, e.g. 'black_money', 'crypto').
---------------------------------------------------------------------------------------------------------------------
local function esxAccount(account)
    if account == nil or account == 'cash' then return 'money' end
    return account
end

--- ESX with ox_inventory: cash and dirty money are ox items, and ox writes the item counts back over the ESX
--- accounts on every inventory change. ESX only passes the accounts in the `inventory:accounts` convar (default just
--- money) on to ox, so black_money paid through ESX was lost at the next sync. Any account that is an ox item (not
--- bank) is read and changed through ox_inventory instead; ox then updates the ESX account itself.
---
--- QBCore / Qbox with ox_inventory: dirty money is only an ox item, the framework has no account for it and refused the
--- money. Accounts the framework does have (cash, bank, crypto, ones the server added) stay with the framework.
local function oxAccountItem(source, account)
    if account == 'bank' or not Core.UsesOxInventory() then return nil end
    local name = account
    if ESX then
        name = esxAccount(account)
    elseif QB or qbx then
        if account == 'cash' then return nil end
        local player = S.GetPlayer(source)
        local money = player and player.PlayerData.money
        if not money or money[account] ~= nil then return nil end
    else
        return nil
    end
    local ok, item = pcall(function() return exports.ox_inventory:Items(name) end)
    return ok and item and name or nil
end

function S.GetMoney(source, account)
    account = account or 'cash'
    local item = oxAccountItem(source, account)
    if item then return exports.ox_inventory:GetItemCount(source, item) or 0 end
    if fw == 'standalone' then
        if account == 'cash' and Core.UsesOxInventory() then return exports.ox_inventory:GetItemCount(source, Config.MoneyItem) or 0 end
        return 0
    end
    local player = S.GetPlayer(source)
    if not player then return 0 end
    if ESX then
        local acc = player.getAccount(esxAccount(account))
        return acc and acc.money or 0
    end
    return player.PlayerData.money and player.PlayerData.money[account] or 0
end

function S.AddMoney(source, amount, account, reason)
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return false end
    account = account or 'cash'
    if fw == 'standalone' then
        if account == 'cash' and Core.UsesOxInventory() then return exports.ox_inventory:AddItem(source, Config.MoneyItem, amount) == true end
        return false
    end
    local item = oxAccountItem(source, account)
    if item then return exports.ox_inventory:AddItem(source, item, amount) == true end
    local player = S.GetPlayer(source)
    if not player then return false end
    if ESX then
        player.addAccountMoney(esxAccount(account), amount, reason)
        return true
    end
    return player.Functions.AddMoney(account, amount, reason) ~= false
end

-- Only takes the money when the player has enough.
function S.RemoveMoney(source, amount, account, reason)
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return true end
    account = account or 'cash'
    if S.GetMoney(source, account) < amount then return false end
    local item = oxAccountItem(source, account)
    if item then return exports.ox_inventory:RemoveItem(source, item, amount) == true end
    if fw == 'standalone' then
        return Core.UsesOxInventory() and exports.ox_inventory:RemoveItem(source, Config.MoneyItem, amount) == true
    end
    local player = S.GetPlayer(source)
    if not player then return false end
    if ESX then
        player.removeAccountMoney(esxAccount(account), amount, reason)
        return true
    end
    return player.Functions.RemoveMoney(account, amount, reason) ~= false
end

---------------------------------------------------------------------------------------------------------------------
-- Notifications, permissions, login
---------------------------------------------------------------------------------------------------------------------
-- type: 'info' | 'success' | 'error' | 'warning'. Shown with the client's notify (client/notify.lua).
function S.Notify(source, message, notifyType, duration, title, icon)
    TriggerClientEvent('yecoyz_core:client:notify', source, message, notifyType, duration, title, icon)
end

-- Ace permission, or a framework group (ESX group / QBCore permission) such as 'admin'.
function S.HasPermission(source, permission)
    if IsPlayerAceAllowed(source, permission) then return true end
    if ESX then
        local player = S.GetPlayer(source)
        return player ~= nil and player.getGroup() == permission
    end
    if QB then return QB.Functions.HasPermission(source, permission) == true end
    return false
end

-- Loads a character. ESX: identifier is the character prefix (e.g. 'char1'), data is passed to esx:onPlayerJoined.
-- QBCore / Qbox: identifier is the citizenid.
function S.Login(source, identifier, data)
    if ESX then
        TriggerEvent('esx:onPlayerJoined', source, identifier, data)
        return true
    end
    if qbx then return qbx:Login(source, identifier) == true end
    if QB then return QB.Player.Login(source, identifier) == true end
    return false
end

-- Saves and unloads the character; the framework then sends its logout event to the client.
function S.Logout(source)
    if ESX then
        TriggerEvent('esx:playerLogout', source)
    elseif qbx then
        qbx:Logout(source)
    elseif QB then
        QB.Player.Logout(source)
    end
end
