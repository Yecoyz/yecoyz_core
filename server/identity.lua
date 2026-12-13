-- Identities: a personal number (personnummer) per character, false identities, and the name each job is held under.
-- Off by default (Config.Identity): then nobody has a number and every job is in the character's own name.
--
-- Two tables, made on first use:
--   yecoyz_core_identities   every number ever given out, never reused. kind:
--     'real'    the character's own number, made the first time it is needed
--     'false'   a false identity: looks like anybody else in a register, one at a time per character
--     'blank'   the number printed on a simple fake card. Reserved so no character gets it; every lookup says it
--               does not exist
--   yecoyz_core_employments  the number each job was taken with. Ended ones stay, as a trace
--
-- Who is behind a number is only for staff and for scripts that check a fingerprint: GetIdentityOwner. Nothing from it
-- may be shown to other players.
--
-- Local server events:
--   yecoyz_core:server:identityCreated (identifier, personnummer)
--   yecoyz_core:server:identityEnded   (identifier, personnummer, reason)   'expired' | 'replaced' | 'admin' | ...
--   yecoyz_core:server:identityExposed (identifier, personnummer, realPersonnummer, reason)
local S = Core.Server

local cfg = Config.Identity or {}
local enabled = cfg.Enabled == true or GetConvarInt('yecoyz_identity', 0) == 1

local KIND = { REAL = 'real', FALSE = 'false', BLANK = 'blank' }
local STATUS = { ACTIVE = 'active', EXPOSED = 'exposed', ENDED = 'ended' }
local DAY = 86400
local HOUR = 3600
local DEFAULT_DOB = '1990-01-01' -- characters without a usable date of birth
local MAX_TRIES = 200
local MAX_NAME = 50
local FIELDS = '`personnummer`, `identifier`, `kind`, `firstname`, `lastname`, `dob`, `sex`, `status`, `valid_until`, `created_at`, `ended_at`'

local identities = {} -- [personnummer] = identity
local realOf = {}     -- [identifier] = personnummer
local falseOf = {}    -- [identifier] = personnummer of the false identity in use
local jobsOf = {}     -- [identifier] = { [job] = { id, personnummer, hiredAt } }, jobs taken with a card and still held
local hiring = {}     -- [identifier] = job being set right now
local making = {}     -- [identifier] = promise while the real number is made

--- Whether identities are on: Config.Identity.Enabled, or the convar yecoyz_identity.
function S.IdentityEnabled() return enabled end

--- Whether this job takes a fingerprint when hiring, which shows a false identity for what it is.
---@param jobName string
---@return boolean
function S.JobNeedsFingerprint(jobName)
    if not enabled then return false end
    for _, name in ipairs(cfg.FingerprintJobs or {}) do
        if name == jobName then return true end
    end
    return false
end

---------------------------------------------------------------------------------------------------------------------
-- Database
---------------------------------------------------------------------------------------------------------------------
local function db(method, query, params)
    local p = promise.new()
    local ox = exports.oxmysql
    ox[method](ox, query, params or {}, function(result) p:resolve(result or false) end)
    return Citizen.Await(p) or nil
end

local function fromRow(row)
    return {
        personnummer = row.personnummer, identifier = row.identifier, kind = row.kind,
        firstname = row.firstname or '', lastname = row.lastname or '', dob = row.dob, sex = tonumber(row.sex) or 0,
        status = row.status, validUntil = tonumber(row.valid_until), createdAt = tonumber(row.created_at) or 0, endedAt = tonumber(row.ended_at),
    }
end

-- The cached identity when there is one: it may hold a newer status than the row.
local function remember(row)
    local known = identities[row.personnummer]
    if known then return known end
    local identity = fromRow(row)
    identities[identity.personnummer] = identity
    return identity
end

local function load()
    db('query', [[CREATE TABLE IF NOT EXISTS `yecoyz_core_identities` (
        `personnummer` CHAR(13) NOT NULL,
        `identifier` VARCHAR(80) NOT NULL,
        `kind` VARCHAR(8) NOT NULL,
        `firstname` VARCHAR(50) NOT NULL DEFAULT '',
        `lastname` VARCHAR(50) NOT NULL DEFAULT '',
        `dob` CHAR(10) NOT NULL,
        `sex` TINYINT NOT NULL DEFAULT 0,
        `status` VARCHAR(8) NOT NULL DEFAULT 'active',
        `valid_until` INT UNSIGNED NULL,
        `created_at` INT UNSIGNED NOT NULL,
        `ended_at` INT UNSIGNED NULL,
        PRIMARY KEY (`personnummer`),
        INDEX `identifier` (`identifier`, `kind`)
    ) DEFAULT CHARSET=utf8mb4]])
    db('query', [[CREATE TABLE IF NOT EXISTS `yecoyz_core_employments` (
        `id` INT NOT NULL AUTO_INCREMENT,
        `identifier` VARCHAR(80) NOT NULL,
        `job` VARCHAR(64) NOT NULL,
        `personnummer` CHAR(13) NOT NULL,
        `hired_at` INT UNSIGNED NOT NULL,
        `ended_at` INT UNSIGNED NULL,
        PRIMARY KEY (`id`),
        INDEX `identifier` (`identifier`),
        INDEX `personnummer` (`personnummer`)
    ) DEFAULT CHARSET=utf8mb4]])
    local active = db('query', ('SELECT %s FROM `yecoyz_core_identities` WHERE `kind` = ? AND `status` = ?'):format(FIELDS), { KIND.FALSE, STATUS.ACTIVE })
    for _, row in ipairs(active or {}) do
        local identity = remember(row)
        falseOf[identity.identifier] = identity.personnummer
    end
    local held = db('query', 'SELECT `id`, `identifier`, `job`, `personnummer`, `hired_at` FROM `yecoyz_core_employments` WHERE `ended_at` IS NULL')
    for _, row in ipairs(held or {}) do
        local jobs = jobsOf[row.identifier] or {}
        jobsOf[row.identifier] = jobs
        jobs[row.job] = { id = row.id, personnummer = row.personnummer, hiredAt = tonumber(row.hired_at) or 0 }
    end
end

local ready -- promise, resolved once the tables exist and everything in use is loaded

-- Every function that reads identities starts with this: false when they are off.
local function isReady()
    if not enabled then return false end
    if not ready then
        ready = promise.new()
        local ok, err = pcall(load)
        if not ok then print(('^1[yecoyz_core] identities could not be loaded: %s^7'):format(err)) end
        ready:resolve(ok)
    end
    return Citizen.Await(ready)
end

---------------------------------------------------------------------------------------------------------------------
-- Numbers: YYYYMMDD-NNNC. The third N is odd for men and even for women, like the real ones. C is never the digit the
-- real checksum gives, so a number here can't be a living person's.
---------------------------------------------------------------------------------------------------------------------
-- The date formats frameworks store (YYYY-MM-DD, DD/MM/YYYY, MM/DD/YYYY, unix) as YYYY-MM-DD, or nil.
local function isoDate(value)
    if type(value) == 'number' then
        if value > 100000000000 then value = value // 1000 end
        return os.date('!%Y-%m-%d', math.floor(value))
    end
    if type(value) ~= 'string' then return nil end
    local y, m, d = value:match('^(%d%d%d%d)[%-/%.](%d%d?)[%-/%.](%d%d?)')
    if not y then
        d, m, y = value:match('^(%d%d?)[%-/%.](%d%d?)[%-/%.](%d%d%d%d)')
        if not y then return nil end
        if tonumber(m) > 12 then d, m = m, d end
    end
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    if y < 1800 or m < 1 or m > 12 or d < 1 or d > 31 then return nil end
    return ('%04d-%02d-%02d'):format(y, m, d)
end

local function checkDigit(nine) -- Luhn over YYMMDDNNN
    local sum = 0
    for i = 1, 9 do
        local n = tonumber(nine:sub(i, i)) * (i % 2 == 1 and 2 or 1)
        sum = sum + (n > 9 and n - 9 or n)
    end
    return (10 - sum % 10) % 10
end

local function randomNumber(dob, sex)
    local date = dob:gsub('%-', '')
    local serial = ('%02d%d'):format(math.random(0, 99), math.random(0, 4) * 2 + (sex == 1 and 0 or 1))
    local digit = (checkDigit(date:sub(3) .. serial) + math.random(1, 9)) % 10
    return ('%s-%s%d'):format(date, serial, digit)
end

--- A typed or scanned number as it is stored ('19900101-1234'), or nil when it can't be one.
---@param text string
---@return string?
function S.CleanPersonnummer(text)
    if type(text) ~= 'string' or #text > 20 then return nil end
    local digits = text:gsub('[%s%-]', '')
    if not digits:find('^%d+$') or #digits ~= 12 then return nil end
    return digits:sub(1, 8) .. '-' .. digits:sub(9)
end

local function cleanName(name)
    return (type(name) == 'string' and name or ''):sub(1, MAX_NAME)
end

-- Stores a new identity under a free number.
local function create(identifier, kind, person, validUntil)
    local dob, sex = isoDate(person.dob) or DEFAULT_DOB, person.sex == 1 and 1 or 0
    local now = os.time()
    for _ = 1, MAX_TRIES do
        local number = randomNumber(dob, sex)
        local row = {
            personnummer = number, identifier = identifier, kind = kind, firstname = cleanName(person.firstname), lastname = cleanName(person.lastname),
            dob = dob, sex = sex, status = STATUS.ACTIVE, valid_until = validUntil, created_at = now,
        }
        local added = db('update', [[INSERT IGNORE INTO `yecoyz_core_identities`
            (`personnummer`, `identifier`, `kind`, `firstname`, `lastname`, `dob`, `sex`, `status`, `created_at`, `valid_until`)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)]],
            { number, identifier, kind, row.firstname, row.lastname, dob, sex, row.status, now, validUntil })
        if tonumber(added) == 1 then return remember(row) end
    end
    print(('^1[yecoyz_core] no free personnummer for %s^7'):format(dob))
    return nil
end

local function find(personnummer)
    local number = S.CleanPersonnummer(personnummer)
    if not number then return nil end
    if identities[number] then return identities[number] end
    local row = db('single', ('SELECT %s FROM `yecoyz_core_identities` WHERE `personnummer` = ?'):format(FIELDS), { number })
    return row and remember(row) or nil
end

---------------------------------------------------------------------------------------------------------------------
-- Characters
---------------------------------------------------------------------------------------------------------------------
-- Name, date of birth and sex of a character, online or offline.
local function personOf(identifier)
    local source = S.GetSourceFromIdentifier(identifier)
    if source then return S.GetCharacter(source) end
    if Core.Framework == 'esx' then
        local row = db('single', 'SELECT `firstname`, `lastname`, `dateofbirth`, `sex` FROM `users` WHERE `identifier` = ?', { identifier })
        if not row then return nil end
        return { firstname = row.firstname, lastname = row.lastname, dob = row.dateofbirth, sex = (row.sex == 'f' or tonumber(row.sex) == 1) and 1 or 0 }
    elseif Core.Framework == 'qb' or Core.Framework == 'qbox' then
        local raw = db('scalar', 'SELECT `charinfo` FROM `players` WHERE `citizenid` = ?', { identifier })
        local ok, info = pcall(json.decode, raw or '')
        if not ok or type(info) ~= 'table' then return nil end
        return { firstname = info.firstname, lastname = info.lastname, dob = info.birthdate, sex = tonumber(info.gender) == 1 and 1 or 0 }
    end
    return nil
end

--- A character's own personnummer, online or offline. Made the first time, and never changes.
---@param identifier string character identifier
---@return string? personnummer nil when identities are off or the character doesn't exist
function S.GetPersonnummerByIdentifier(identifier)
    if type(identifier) ~= 'string' or not isReady() then return nil end
    if realOf[identifier] then return realOf[identifier] end
    if making[identifier] then return Citizen.Await(making[identifier]) or nil end
    local p = promise.new()
    making[identifier] = p
    local row = db('single', ('SELECT %s FROM `yecoyz_core_identities` WHERE `identifier` = ? AND `kind` = ? LIMIT 1'):format(FIELDS), { identifier, KIND.REAL })
    local identity = row and remember(row)
    if not identity then
        local person = personOf(identifier)
        identity = person and create(identifier, KIND.REAL, person)
    end
    local number = identity and identity.personnummer or nil
    realOf[identifier] = number
    making[identifier] = nil
    p:resolve(number or false)
    return number
end

--- A player's own personnummer.
---@param source integer server id
---@return string?
function S.GetPersonnummer(source)
    return enabled and S.GetPersonnummerByIdentifier(S.GetIdentifier(source)) or nil
end

---------------------------------------------------------------------------------------------------------------------
-- The register
---------------------------------------------------------------------------------------------------------------------
local function graceEnd(identity)
    return identity.validUntil and identity.validUntil + (tonumber(cfg.GraceDays) or 0) * DAY or nil
end

-- In use: not exposed or ended, and not run out (the hourly check may not have seen it yet).
local function isActive(identity)
    if identity.status ~= STATUS.ACTIVE then return false end
    local last = graceEnd(identity)
    return not last or os.time() < last
end

-- A character can change name; their own identity follows it. A false one keeps its own.
local function nameOf(identity)
    if identity.kind == KIND.REAL then
        local person = personOf(identity.identifier)
        if person then return person.firstname or '', person.lastname or '' end
    end
    return identity.firstname, identity.lastname
end

local function fullName(first, last)
    local name = ((first or '') .. ' ' .. (last or '')):gsub('^%s+', ''):gsub('%s+$', '')
    return name
end

--- What a register says about a number, the same for real and false identities. nil when nobody has it (also for the
--- number on a simple fake card).
---@param personnummer string
---@return { personnummer: string, firstname: string, lastname: string, name: string, dob: string, sex: integer, active: boolean }?
function S.GetIdentity(personnummer)
    if not isReady() then return nil end
    local identity = find(personnummer)
    if not identity or identity.kind == KIND.BLANK then return nil end
    local first, last = nameOf(identity)
    return {
        personnummer = identity.personnummer, firstname = first, lastname = last, name = fullName(first, last),
        dob = identity.dob, sex = identity.sex, active = isActive(identity),
    }
end

--- The character behind a number, and what kind of number it is. Only for staff tools and fingerprint checks.
---@param personnummer string
---@return string? identifier
---@return 'real'|'false'|'blank'|nil kind
function S.GetIdentityOwner(personnummer)
    if not isReady() then return nil end
    local identity = find(personnummer)
    if not identity then return nil end
    return identity.identifier, identity.kind
end

--- Reserves the number for a simple fake card: it looks right, but is in no register.
---@param identifier string who the card is made for
---@param person { dob: string, sex: integer? }
---@return string? personnummer
function S.ReservePersonnummer(identifier, person)
    if type(identifier) ~= 'string' or type(person) ~= 'table' or not isReady() then return nil end
    local identity = create(identifier, KIND.BLANK, person)
    return identity and identity.personnummer or nil
end

--- False identities in use whose name, date of birth or number matches, for a register search. Same shape as
--- GetIdentity.
---@param term string
---@param limit integer?
---@return table[]
function S.SearchFalseIdentities(term, limit)
    local out = {}
    if type(term) ~= 'string' or not isReady() then return out end
    term = term:lower():gsub('^%s+', ''):gsub('%s+$', '')
    if #term < 2 then return out end
    limit = math.min(tonumber(limit) or 10, 50)
    local digits = term:gsub('[%s%-]', '')
    for _, number in pairs(falseOf) do
        if #out >= limit then break end
        local identity = identities[number]
        if identity and isActive(identity) then
            local first, last = identity.firstname:lower(), identity.lastname:lower()
            local plain = number:gsub('%-', '')
            local hit = (first .. ' ' .. last):find(term, 1, true) or (last .. ' ' .. first):find(term, 1, true)
                or identity.dob:find(term, 1, true) or (#digits >= 4 and plain:find(digits, 1, true))
            if hit then out[#out + 1] = S.GetIdentity(number) end
        end
    end
    return out
end

---------------------------------------------------------------------------------------------------------------------
-- Jobs: the number, and so the name, each job was taken with
---------------------------------------------------------------------------------------------------------------------
-- Every job a character has now: { [job] = true }.
local function heldJobs(source)
    local held = {}
    local job = S.GetJob(source)
    if job then held[job.name] = true end
    if Core.Framework == 'qbox' then
        local player = S.GetPlayer(source)
        for name in pairs(player and player.PlayerData.jobs or {}) do held[name] = true end
    elseif GetResourceState('yecoyz_multijob') == 'started' then
        for _, entry in ipairs(exports.yecoyz_multijob:GetJobs(source) or {}) do held[entry.job] = true end
    end
    return held
end

local function closeEmployment(identifier, jobName)
    local jobs = jobsOf[identifier]
    local entry = jobs and jobs[jobName]
    if not entry then return end
    jobs[jobName] = nil
    if not next(jobs) then jobsOf[identifier] = nil end
    if entry.id then db('update', 'UPDATE `yecoyz_core_employments` SET `ended_at` = ? WHERE `id` = ?', { os.time(), entry.id }) end
end

-- Jobs are taken away in many places (boss menu, admin menu, commands), so what counts is what the character has now.
local function checkJobs(source)
    local identifier = S.GetIdentifier(source)
    if not identifier or not jobsOf[identifier] then return end
    local held, gone = heldJobs(source), {}
    for jobName in pairs(jobsOf[identifier]) do
        if not held[jobName] and hiring[identifier] ~= jobName then gone[#gone + 1] = jobName end
    end
    for _, jobName in ipairs(gone) do closeEmployment(identifier, jobName) end
end

-- The identity a job was taken with and when, or nil when no card was shown for it.
local function employmentOf(identifier, jobName)
    local entry = jobsOf[identifier] and jobsOf[identifier][jobName]
    if not entry then return nil end
    return find(entry.personnummer), entry
end

--- Who a character is at a job: the identity they were hired with, or their own when they were not hired with a card.
---@param identifier string
---@param jobName string
---@return { personnummer: string?, firstname: string, lastname: string, name: string, own: boolean, hiredAt: integer? }?
function S.GetEmployment(identifier, jobName)
    if type(identifier) ~= 'string' or type(jobName) ~= 'string' then return nil end
    local identity, entry
    if isReady() then identity, entry = employmentOf(identifier, jobName) end
    if identity and identity.kind == KIND.FALSE then
        return {
            personnummer = identity.personnummer, firstname = identity.firstname, lastname = identity.lastname,
            name = fullName(identity.firstname, identity.lastname), own = false, hiredAt = entry.hiredAt,
        }
    end
    local person = personOf(identifier)
    if not person then return nil end
    return {
        personnummer = S.GetPersonnummerByIdentifier(identifier), firstname = person.firstname or '', lastname = person.lastname or '',
        name = fullName(person.firstname, person.lastname), own = true, hiredAt = entry and entry.hiredAt or nil,
    }
end

--- The false identity a job is held under, or nil when the job is in the character's own name. Cheap, for staff lists.
---@param identifier string
---@param jobName string
---@return { personnummer: string, firstname: string, lastname: string, name: string }?
function S.GetFalseEmployment(identifier, jobName)
    if type(identifier) ~= 'string' or type(jobName) ~= 'string' or not isReady() then return nil end
    local identity = employmentOf(identifier, jobName)
    if not identity or identity.kind ~= KIND.FALSE then return nil end
    return {
        personnummer = identity.personnummer, firstname = identity.firstname, lastname = identity.lastname,
        name = fullName(identity.firstname, identity.lastname),
    }
end

--- The name a player works under. Use this, not GetFullName, for everything a boss, a colleague or a log shows.
---@param source integer server id
---@param jobName string? their current job when left out
---@return string?
function S.GetWorkName(source, jobName)
    if enabled then
        local identifier = S.GetIdentifier(source)
        local job = not jobName and S.GetJob(source)
        jobName = jobName or (job and job.name)
        if identifier and jobName and isReady() then
            local identity = employmentOf(identifier, jobName)
            if identity and identity.kind == KIND.FALSE then return fullName(identity.firstname, identity.lastname) end
        end
    end
    return S.GetFullName(source)
end

--- The character who works at a job under this number. Whether they (still) have the job is for the caller to check.
---@param jobName string
---@param personnummer string
---@return string? identifier
function S.FindEmployee(jobName, personnummer)
    if not isReady() then return nil end
    local identity = find(personnummer)
    if not identity or identity.kind == KIND.BLANK then return nil end
    local taken = employmentOf(identity.identifier, jobName)
    if identity.kind == KIND.FALSE then return taken == identity and identity.identifier or nil end
    -- Their own number finds them, unless they have this job under another name.
    if taken and taken.kind == KIND.FALSE then return nil end
    return identity.identifier
end

--- Gives a character a job under the number on the card they showed. The caller checks the card, the boss and the
--- fingerprint rule; this checks the number.
---@param identifier string
---@param jobName string
---@param grade integer
---@param personnummer string
---@return boolean ok
---@return string? err 'off' | 'unknown_number' | 'not_theirs' | 'failed'
function S.HireWithIdentity(identifier, jobName, grade, personnummer)
    if not isReady() then return false, 'off' end
    local identity = find(personnummer)
    if not identity or identity.kind == KIND.BLANK or not isActive(identity) then return false, 'unknown_number' end
    if identity.identifier ~= identifier then return false, 'not_theirs' end
    if hiring[identifier] then return false, 'failed' end

    -- Saved before the job is set, so scripts that hear about the new job already get the right name.
    hiring[identifier] = jobName
    closeEmployment(identifier, jobName)
    local entry = { personnummer = identity.personnummer, hiredAt = os.time() }
    jobsOf[identifier] = jobsOf[identifier] or {}
    jobsOf[identifier][jobName] = entry
    entry.id = db('insert', 'INSERT INTO `yecoyz_core_employments` (`identifier`, `job`, `personnummer`, `hired_at`) VALUES (?, ?, ?, ?)',
        { identifier, jobName, identity.personnummer, entry.hiredAt })
    local called, ok = pcall(S.SetJobByIdentifier, identifier, jobName, grade)
    hiring[identifier] = nil
    if not called or not ok then
        closeEmployment(identifier, jobName)
        return false, 'failed'
    end
    local source = S.GetSourceFromIdentifier(identifier)
    if source then checkJobs(source) end
    return true
end

-- Everyone in a job under the name they work with, with their number. A false identity's phone number is left out: it
-- is the number of the person behind it.
local jobEmployees = S.GetJobEmployees
if enabled and jobEmployees then
    function S.GetJobEmployees(jobName)
        local list = jobEmployees(jobName)
        if not isReady() then return list end
        for _, employee in ipairs(list) do
            local identity = employmentOf(employee.identifier, jobName)
            if identity and identity.kind == KIND.FALSE then
                employee.firstname, employee.lastname, employee.phone = identity.firstname, identity.lastname, nil
                employee.personnummer = identity.personnummer
            else
                employee.personnummer = S.GetPersonnummerByIdentifier(employee.identifier)
            end
        end
        return list
    end
end

---------------------------------------------------------------------------------------------------------------------
-- False identities
---------------------------------------------------------------------------------------------------------------------
-- Takes the jobs held under an identity away. Returns their names.
local function takeJobs(identity)
    local identifier, jobs = identity.identifier, {}
    for jobName, entry in pairs(jobsOf[identifier] or {}) do
        if entry.personnummer == identity.personnummer then jobs[#jobs + 1] = jobName end
    end
    local source = S.GetSourceFromIdentifier(identifier)
    for _, jobName in ipairs(jobs) do
        closeEmployment(identifier, jobName)
        local current = source and S.GetJob(source)
        if Core.Framework == 'qbox' and current and current.name ~= jobName then
            exports.qbx_core:RemovePlayerFromJob(identifier, jobName) -- a second job, not the one they work now
        elseif Core.Framework ~= 'qbox' and GetResourceState('yecoyz_multijob') == 'started' then
            exports.yecoyz_multijob:RemoveJob(identifier, jobName)
        else
            S.SetJobByIdentifier(identifier, S.GetDefaultJob())
        end
    end
    return jobs
end

local function finish(identity, status)
    identity.status, identity.endedAt = status, os.time()
    if falseOf[identity.identifier] == identity.personnummer then falseOf[identity.identifier] = nil end
    db('update', 'UPDATE `yecoyz_core_identities` SET `status` = ?, `ended_at` = ? WHERE `personnummer` = ?', { status, identity.endedAt, identity.personnummer })
    return takeJobs(identity)
end

-- A false identity that was not exposed or ended, also in its last moments after it ran out.
local function inUse(personnummer)
    local identity = find(personnummer)
    if not identity or identity.kind ~= KIND.FALSE or identity.status ~= STATUS.ACTIVE then return nil end
    return identity
end

--- The false identity a character has now: its number, name and when it runs out. Show it only to the character.
---@param identifier string
---@return { personnummer: string, firstname: string, lastname: string, dob: string, sex: integer, validUntil: integer?, graceUntil: integer? }?
function S.GetFalseIdentity(identifier)
    if type(identifier) ~= 'string' or not isReady() then return nil end
    local identity = identities[falseOf[identifier] or '']
    if not identity or not isActive(identity) then return nil end
    return {
        personnummer = identity.personnummer, firstname = identity.firstname, lastname = identity.lastname, dob = identity.dob, sex = identity.sex,
        validUntil = identity.validUntil, graceUntil = graceEnd(identity),
    }
end

--- When a character whose false identity was exposed may get a new one, or nil when they may now.
---@param identifier string
---@return integer? unix
function S.GetIdentityBan(identifier)
    if type(identifier) ~= 'string' or not isReady() then return nil end
    local last = tonumber(db('scalar', 'SELECT MAX(`ended_at`) FROM `yecoyz_core_identities` WHERE `identifier` = ? AND `status` = ?', { identifier, STATUS.EXPOSED }))
    local ends = last and last + (tonumber(cfg.ExposedDays) or 0) * DAY
    return ends and ends > os.time() and ends or nil
end

--- Makes a false identity. The one they had ends, with its jobs.
---@param identifier string
---@param person { firstname: string, lastname: string, dob: string, sex: integer? }
---@param days number how long it lasts before it has to be renewed
---@return string? personnummer
---@return string? err 'off' | 'invalid' | 'banned' | 'failed'
function S.CreateFalseIdentity(identifier, person, days)
    if not isReady() then return nil, 'off' end
    days = tonumber(days)
    if type(identifier) ~= 'string' or type(person) ~= 'table' or not isoDate(person.dob) or not days or days <= 0 then return nil, 'invalid' end
    if S.GetIdentityBan(identifier) then return nil, 'banned' end
    local identity = create(identifier, KIND.FALSE, person, os.time() + math.floor(days * DAY))
    if not identity then return nil, 'failed' end
    local old = falseOf[identifier]
    falseOf[identifier] = identity.personnummer
    if old then S.EndIdentity(old, 'replaced') end
    TriggerEvent('yecoyz_core:server:identityCreated', identifier, identity.personnummer)
    return identity.personnummer
end

--- Keeps a false identity for more days, counted from the day it would have run out.
---@param personnummer string
---@param days number
---@return integer? validUntil nil when it isn't in use any more
function S.RenewIdentity(personnummer, days)
    days = tonumber(days)
    if not days or days <= 0 or not isReady() then return nil end
    local identity = inUse(personnummer)
    if not identity or not isActive(identity) then return nil end
    identity.validUntil = (identity.validUntil or os.time()) + math.floor(days * DAY)
    db('update', 'UPDATE `yecoyz_core_identities` SET `valid_until` = ? WHERE `personnummer` = ?', { identity.validUntil, identity.personnummer })
    return identity.validUntil
end

--- Ends a false identity without exposing it: nobody learns who was behind it, and a new one can be ordered at once.
---@param personnummer string
---@param reason string?
---@return boolean
function S.EndIdentity(personnummer, reason)
    if not isReady() then return false end
    local identity = inUse(personnummer)
    if not identity then return false end
    finish(identity, STATUS.ENDED)
    TriggerEvent('yecoyz_core:server:identityEnded', identity.identifier, identity.personnummer, reason)
    return true
end

--- Exposes a false identity (a fingerprint led to the real person). Its jobs are gone, and no new one can be ordered
--- for Config.Identity.ExposedDays. The only way an identity is exposed, whoever finds out.
---@param personnummer string
---@param reason string? e.g. 'hiring', 'fingerprint'
---@param by integer? server id of who found out, for the log
---@return boolean
function S.ExposeIdentity(personnummer, reason, by)
    if not isReady() then return false end
    local identity = inUse(personnummer)
    if not identity then return false end
    local jobs = finish(identity, STATUS.EXPOSED)
    local real = S.GetPersonnummerByIdentifier(identity.identifier)
    S.Log(by, 'identity_exposed', ('%s was exposed'):format(fullName(identity.firstname, identity.lastname)),
        { personnummer = identity.personnummer, real = real, character = identity.identifier, reason = reason, jobs = table.concat(jobs, ', ') })
    TriggerEvent('yecoyz_core:server:identityExposed', identity.identifier, identity.personnummer, real, reason)
    return true
end

---------------------------------------------------------------------------------------------------------------------
-- Bank and invoices
---------------------------------------------------------------------------------------------------------------------

--- Whether somebody in the register has this number now. False for a simple fake, and for an exposed or ended identity.
---@param personnummer string
---@return boolean
function S.IdentityExists(personnummer)
    local identity = S.GetIdentity(personnummer)
    return identity ~= nil and identity.active
end

--- Who an account on this number belongs to. `identifier` is the character whose account it is (server only); `isFalse`
--- accounts give no loans and take no dirty money. Also for exposed and ended numbers, whose accounts are still there.
---@param personnummer string
---@return { personnummer: string, identifier: string, name: string, isFalse: boolean, frozen: boolean, closed: boolean }?
function S.GetAccountHolder(personnummer)
    if not isReady() then return nil end
    local identity = find(personnummer)
    if not identity or identity.kind == KIND.BLANK then return nil end
    return {
        personnummer = identity.personnummer, identifier = identity.identifier, name = fullName(nameOf(identity)),
        isFalse = identity.kind == KIND.FALSE, frozen = identity.status == STATUS.EXPOSED, closed = not isActive(identity),
    }
end

--- Whether accounts on this number are frozen: the identity was exposed.
---@param personnummer string
---@return boolean
function S.IsIdentityFrozen(personnummer)
    local holder = S.GetAccountHolder(personnummer)
    return holder ~= nil and holder.frozen
end

--- The number a player's wages at a job belong to.
---@param source integer
---@param jobName string? their current job when left out
---@return string?
function S.GetWagePersonnummer(source, jobName)
    local identifier = enabled and S.GetIdentifier(source)
    if not identifier then return nil end
    local job = not jobName and S.GetJob(source)
    local employment = S.GetEmployment(identifier, jobName or (job and job.name) or '')
    return employment and employment.personnummer or nil
end

---------------------------------------------------------------------------------------------------------------------
-- Staff
---------------------------------------------------------------------------------------------------------------------

--- Every number a character has or had, and the jobs taken with them. For staff only.
---@param identifier string
---@return { identities: table[], employments: table[], bannedUntil: integer? }?
function S.GetIdentityHistory(identifier)
    if type(identifier) ~= 'string' or not S.GetPersonnummerByIdentifier(identifier) then return nil end
    local out = { identities = {}, employments = {}, bannedUntil = S.GetIdentityBan(identifier) }
    local rows = db('query', ('SELECT %s FROM `yecoyz_core_identities` WHERE `identifier` = ? AND `kind` <> ? ORDER BY `created_at`'):format(FIELDS), { identifier, KIND.BLANK })
    for _, row in ipairs(rows or {}) do
        local identity = remember(row)
        out.identities[#out.identities + 1] = {
            personnummer = identity.personnummer, kind = identity.kind, name = fullName(nameOf(identity)), status = identity.status,
            validUntil = identity.validUntil, createdAt = identity.createdAt, endedAt = identity.endedAt,
        }
    end
    rows = db('query', 'SELECT `job`, `personnummer`, `hired_at`, `ended_at` FROM `yecoyz_core_employments` WHERE `identifier` = ? ORDER BY `id` DESC LIMIT 50', { identifier })
    for _, row in ipairs(rows or {}) do
        out.employments[#out.employments + 1] = { job = row.job, personnummer = row.personnummer, hiredAt = tonumber(row.hired_at), endedAt = tonumber(row.ended_at) }
    end
    return out
end

---------------------------------------------------------------------------------------------------------------------
-- Upkeep
---------------------------------------------------------------------------------------------------------------------
if not enabled then return end

local function endExpired()
    local gone = {}
    for _, number in pairs(falseOf) do
        local identity = identities[number]
        if identity and not isActive(identity) then gone[#gone + 1] = number end
    end
    for _, number in ipairs(gone) do S.EndIdentity(number, 'expired') end
end

AddEventHandler('yecoyz_core:server:playerLoaded', function(source)
    S.GetPersonnummer(source)
    checkJobs(source)
end)

AddEventHandler('yecoyz_core:server:jobUpdated', function(source)
    if isReady() then checkJobs(source) end
end)

-- Qbox can take a job away without a job update. A promotion also removes the job for a moment, so look a bit later.
AddEventHandler('qbx_core:server:onGroupUpdate', function(source)
    SetTimeout(3000, function()
        if isReady() and S.GetPlayer(source) then checkJobs(source) end
    end)
end)

CreateThread(function()
    if GetResourceState('oxmysql') ~= 'started' then
        print('^1[yecoyz_core] identities need oxmysql, started before yecoyz_core^7')
        return
    end
    isReady()
    while true do
        endExpired()
        Wait(HOUR * 1000)
    end
end)
