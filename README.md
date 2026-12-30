# yecoyz_core

The shared framework layer and callback system for the yecoyz resources. Each resource used to carry its own bridge;
now they all load this one, so ESX / QBCore / Qbox / standalone support lives in one place. It also has the shared
in-game UI: notifications, interactions (a target-like menu without the target key) and a controls card.

Used by `yecoyz_duty`, `yecoyz_minigames`, `yecoyz_radar`, `yecoyz_characters`, `yecoyz_appearance` and `yecoyz_jukebox`.

## Install

Start it after your framework (and ox_inventory / ox_lib if you use them) and before the resources that use it:

```cfg
ensure es_extended   # or qb-core / qbx_core
ensure ox_lib        # optional
ensure ox_inventory  # optional
ensure yecoyz_core
ensure yecoyz_duty
```

The resources declare `dependency 'yecoyz_core'`, so FiveM also starts it first on its own.

## Using it in a resource

```lua
-- fxmanifest.lua
shared_script '@yecoyz_core/import.lua'
dependency 'yecoyz_core'
```

That gives the resource a global `Core`:

```lua
Core.Framework                  -- 'esx' | 'qbox' | 'qb' | 'standalone'
Core.GetIdentifier(source)      -- any export below, called as Core.<Name>(...)
Core.Callback.Await(...)        -- callbacks
Core.OnPlayerLoaded(fn)         -- lifecycle events
```

Every function is also a plain export (`exports.yecoyz_core:GetIdentifier(source)`) for resources that don't load the import.

## Callbacks

Replaces `lib.callback`. Names are global across resources, so prefix them with the resource name.

```lua
-- server
Core.Callback.Register('yecoyz_duty:getHistory', function(source, filter)
    return MySQL.query.await('...'), os.time()   -- any number of values, nil included
end)

-- client
local history, now = Core.Callback.Await('yecoyz_duty:getHistory', 'week')
Core.Callback.Trigger('yecoyz_duty:getHistory', function(history, now) end, 'week')
```

The other direction works the same, with the player as the second argument:

```lua
-- client
Core.Callback.Register('yecoyz_radar:getPlate', function() return GetVehicleNumberPlateText(...) end)
-- server
local plate = Core.Callback.Await('yecoyz_radar:getPlate', source)
Core.Callback.Trigger('yecoyz_radar:getPlate', source, function(plate) end)
```

| | Server | Client |
|---|---|---|
| Register | `Register(name, fn(source, ...))` | `Register(name, fn(...))` |
| Await | `Await(name, source, ...)` | `Await(name, ...)` |
| Trigger | `Trigger(name, source, cb, ...)` | `Trigger(name, cb, ...)` |

- `Await` must run in a thread. Event handlers, commands, NUI callbacks and `CreateThread` all are.
- No answer within `Core.Callback.Timeout` ms (10000 by default, per resource) gives `nil` and a console warning, which usually means the callback isn't registered.
- A handler that errors prints the error and answers with no values right away, so the caller doesn't hang until the timeout.
- On the server, only the player who was asked can answer, and pending requests to a player who leaves end with `nil`.
- Registering a name again replaces the handler. `Unregister(name)` and `IsRegistered(name)` are there too.

## Server API

| Function | Returns |
|---|---|
| `GetFramework()` / `GetInventory()` | `'esx'`, `'qb'`, `'qbox'`, `'standalone'` / `'ox_inventory'`, `'framework'` |
| `GetObject()` | The ESX or QBCore object (nil on Qbox; use `exports.qbx_core`) |
| `GetPlayer(source)` | The framework's player object |
| `GetPlayerFromIdentifier(id)` / `GetSourceFromIdentifier(id)` | Player object / server id of an online character |
| `IsPlayerLoaded(source)` | A character is loaded |
| `GetIdentifier(source)` | Character id: ESX identifier, QBCore / Qbox citizenid, standalone license |
| `GetAccountIdentifier(source)` | The account the characters belong to (ESX license without prefix, QB `license:...`) |
| `GetLicense(source)` | `license:...` |
| `GetPlayers()` | Server ids of every loaded player |
| `GetCharacter(source)` | `{ firstname, lastname, dob, sex, phone, nationality }`, with `sex` 0 male / 1 female |
| `GetName(source)` / `GetFullName(source)` | `first, last` / `'First Last'` (falls back to the player name) |
| `GetJob(source)` | `{ name, label, grade, gradeName, gradeLabel, salary, onDuty, isBoss }` |
| `HasJob(source, jobs, minGrade)` | `jobs`: `'police'`, `{ 'police', 'sheriff' }` or `{ police = 2 }` (minimum grade) |
| `GetJobs()` / `GetJobLabel(job, grade)` | All jobs / `jobLabel, gradeLabel` |
| `GetPlayersByJob(job, onDutyOnly)` | Server ids |
| `SetJob(source, job, grade)` / `SetDuty(source, onDuty)` | `true` on success |
| `GetMoney(source, account)` | Accounts: `'cash'` (default), `'bank'`, or any framework account. With ox_inventory, `'black_money'` is the ox item on every framework (unless a QBCore / Qbox server added its own `black_money` account) |
| `AddMoney(source, amount, account, reason)` | `true` on success |
| `RemoveMoney(source, amount, account, reason)` | `false` if the player doesn't have enough |
| `GetItemCount(source, item, metadata)` | ox_inventory, otherwise the framework inventory |
| `HasItem(source, item, count, metadata)` | `item` can be a list: true if they have any of them |
| `CanCarryItem` / `AddItem` / `RemoveItem` `(source, item, count, metadata)` | `RemoveItem` only removes when the player has enough |
| `GetItemsByName(source, item)` | Every stack of the item: `{ { slot, count, metadata } }`. ox_inventory and the QBCore / Qbox inventory; ESX gives one entry with the count, no slot |
| `SetItemMetadata(source, slot, metadata)` | Replaces the metadata of the item in a slot. ox_inventory and the QBCore / Qbox inventory; `false` otherwise |
| `RegisterUsableItem(item, fn(source, data))` | Framework usable item (ox_inventory items are set in its item data) |
| `OpenStash(source, id, { label, slots, weight })` | Opens a shared stash for the player (made on first use). ox_inventory or qb-inventory 2.x; false otherwise |
| `AddStashItem(id, item, count, metadata, { label, slots, weight })` | Puts items into a shared stash (made first if needed). ox_inventory or qb-inventory 2.x; false otherwise |
| `Notify(source, message, type, duration, title, icon)` | `type`: `'info'`, `'success'`, `'error'` or `'warning'` |
| `HasPermission(source, permission)` | Ace, or the ESX group / QBCore permission |
| `Dispatch({ title, message, coords, code?, radius?, jobs?, priority?, kind?, blip?, duration? })` | A police alert through the dispatch script in `Config.Dispatch` (`auto`: yecoyz_mdt, ps-dispatch, cd_dispatch, qs-dispatch, rcore_dispatch, lb-tablet), else the core's own alert (notification + blip with the search area for everyone with the jobs, on duty). `priority` `'low'`/`'medium'`/`'high'`, `radius` in metres, `duration` in seconds, `kind` is the yecoyz_mdt call kind. Always fires `yecoyz_core:server:dispatch (resource, data)`. Returns the system used, or false |
| `GetDispatchSystem()` | The dispatch script `Dispatch` uses: a resource name, `'core'` or `'none'` |
| `SetCallChannel(source, channel)` | Puts a player in a phone call channel of the server's voice script (`Config.Voice.System`, `auto`: pma-voice): players with the same channel hear each other anywhere. `0` takes them out. `false` without a voice script |
| `GetVoiceSystem()` | The voice script calls go through (`'pma-voice'`), or `nil` |
| `Log(source, event, message, data?)` | A log line from any resource (`source` may be nil). Goes to Discord webhooks (batched; `Config.Logs`, or the convars `yecoyz_logs_webhook` / `yecoyz_logs_webhook_<resource>`), the console when `Config.Logs.Console`, and always the local event `yecoyz_core:server:log (resource, source, event, message, data, player)` for other logging scripts. `data` is a flat table shown as fields |
| `Login(source, identifier, data)` / `Logout(source)` | For multicharacter: ESX `identifier` is the prefix (`char1`), QB / Qbox the citizenid |

### Companies

Job grades, employees, company accounts and owned vehicles. These read the framework's tables, so they need oxmysql.

| Function | Returns |
|---|---|
| `GetJobData(job)` | `{ name, label, grades = { { grade, name, label, salary, isBoss } } }`, sorted by grade |
| `SaveJobGrade(job, grade, { name, label, salary })` / `DeleteJobGrade(job, grade)` | `true` on success. ESX writes `job_grades`; QBCore / Qbox change the job at runtime and the core puts the change back on every start |
| `GetJobEmployees(job)` | Everyone with the job in the database: `{ identifier, firstname, lastname, grade, phone, lastSeen }` |
| `SetJobByIdentifier(identifier, job, grade)` | Online or offline character. `true` on success |
| `GetDefaultJob()` | `'unemployed', 0` |
| `GetSocietyMoney(job)` | Company account balance |
| `AddSocietyMoney(job, amount, reason)` / `RemoveSocietyMoney(job, amount, reason)` | `RemoveSocietyMoney` only takes it when there is enough |
| `CompactJobGrades(job)` | Renumbers the grades to 0, 1, 2... without gaps. Everyone with a moved grade, online or offline, moves along and keeps their rank. Returns `true, { [old] = new }` |
| `SwapJobGrades(job, a, b)` | Swaps the places of two grades. Everyone with one of them, online or offline, moves along and keeps their rank |
| `GetSocietySystem()` | The banking script in use (`Config.Society`) |
| `GeneratePlate(prefix)` / `IsPlateTaken(plate)` | A free 8 character plate |
| `GiveVehicle(source, model, plate, job, garage?)` | Puts the vehicle in the player's garage. Returns `true`, the garage id and the garage's name. Works with jg-advancedgarages, zyke_garages, qbx_garages, qb-garages and esx_garage (`Config.Garage`), else only the framework's vehicle table |
| `GiveJobVehicle(source, job, model, plate, garage?, minGrade?)` | Puts the vehicle in the job's work garage. zyke_garages and jg-advancedgarages make the job the owner; qbx_garages, qb-garages and esx_garage park it in / mark it for the job garage (`Config.Garage.JobGarages`). Returns `true`, the garage id and name |
| `GiveVehicleKeys(source, netId, plate?)` | Gives the player the keys of a spawned vehicle with zyke_vehiclekeys (a temporary key), qbx_vehiclekeys, wasabi_carlock, Renewed-Vehiclekeys or qb-vehiclekeys (`Config.VehicleKeys`). Returns `true` when a key script took it |
| `GetVehicleKeySystem()` | The key script `GiveVehicleKeys` uses, or `'none'` |
| `GetPhoneNumber(source or identifier)` | The character's phone number, online or offline, from the phone script (sd-phone, `Config.Phone`) or else the framework. `nil` when there is none. `GetCharacter().phone` and `GetJobEmployees` use the phone script too |
| `GetPhoneSystem()` | The phone script numbers are read from, or `'none'` |
| `GetGarageSystem()` | The garage script in use (`Config.Garage`) |
| `RegisterGarage(id, { label, spawn = { x, y, z, w }, canAccess?, shared?, types? })` | A garage at a spot the resource picks (a gang garage, a hideout) where players keep their own vehicles. `canAccess(source)` decides who may use it (nil = everyone). zyke_garages (a dynamic garage, made again when zyke_garages restarts) and jg-advancedgarages (a private garage named after the id). Returns `true`, or `false` and `'invalid'` / `'unsupported'` / `'failed'`. Removed when the resource that made it stops |
| `RemoveGarage(id)` | Takes that garage away again |
| `SupportsSpotGarages()` | Whether the garage script can do `RegisterGarage` |

### Reputation

Points per character on named tracks, shared by every resource. `'street'` is the player's name on the street, used by
the yecoyz underworld scripts; any other name (letters, digits, `_`, up to 32 characters) works too. Stored in the
`yecoyz_core_rep` table when oxmysql runs (created by itself), otherwise in the resource's KVP store. With oxmysql,
the first read of a character waits for the database, so call these from a thread.

| Function | Returns |
|---|---|
| `GetRep(source, track)` | The player's points, or `nil` when there's no character or the track name is invalid |
| `AddRep(source, track, amount, reason?)` | Adds points (negative removes). Fractions are dropped and the result stays within the track's `Min` / `Max`. Returns the new value, or `nil` and `'no_character'`, `'invalid_track'` or `'invalid_amount'` |
| `SetRep(source, track, value, reason?)` | Sets the points. Same returns as `AddRep` |
| `GetRepByIdentifier(identifier, track)` / `AddRepByIdentifier(...)` / `SetRepByIdentifier(...)` | The same by character identifier, online or offline (`'invalid_identifier'` instead of `'no_character'`) |

Every change fires the server event `yecoyz_core:server:repChanged` with `(source or nil, identifier, track, value, delta, reason)`:

```lua
AddEventHandler('yecoyz_core:server:repChanged', function(source, identifier, track, value, delta, reason)
    if track == 'street' and delta > 0 then --[[ ... ]] end
end)
```

`Config.Rep` sets the default limits and, per track, `Min`, `Max` and `Decay = { PerDay, AfterDays }`: points lost
per day once `AfterDays` have passed without a gain (`PerDay = 0`, the default, turns it off).

### Identities

A personal number (personnummer) per character, false identities, and the name each job is held under. **Off by
default**: `Config.Identity.Enabled = true` or `set yecoyz_identity 1` in server.cfg. Needs oxmysql, started before the
core. Off, every function that returns a number returns `nil`, and `GetWorkName` is the character's name.

A number looks like `19900101-1234`: the date of birth, then four digits. The last one is never what the real Swedish
checksum gives, so no number belongs to a living person. It is made the first time it is needed and never changes.

| Function | Returns |
|---|---|
| `IdentityEnabled()` | Whether identities are on |
| `GetPersonnummer(source)` / `GetPersonnummerByIdentifier(identifier)` | The character's own number, online or offline |
| `CleanPersonnummer(text)` | What a player typed, as it is stored, or `nil` when it can't be a number |
| `GetIdentity(personnummer)` | What a register says: `{ personnummer, firstname, lastname, name, dob, sex, active }`, the same for real and false identities. `nil` when nobody has the number |
| `GetIdentityOwner(personnummer)` | The character behind it and `'real'`, `'false'` or `'blank'` (a simple fake card). **Staff and fingerprint checks only** |
| `SearchFalseIdentities(term, limit?)` | False identities in use by name, date of birth or number, like `GetIdentity` |
| `ReservePersonnummer(identifier, { dob, sex })` | A number for a simple fake card. Every lookup says it doesn't exist |
| `CreateFalseIdentity(identifier, { firstname, lastname, dob, sex })` | The number, or `false` and `'banned'` / `'invalid'` / `'failed'` / `'off'`. It lasts until it is exposed or ended. One at a time: the old one ends, with its jobs |
| `GetFalseIdentity(identifier)` | The one in use |
| `EndIdentity(personnummer, reason?)` | Ends it quietly, with its jobs |
| `ExposeIdentity(personnummer, reason?, by?)` | A fingerprint led to the real person and the card was destroyed: its jobs are gone, and no new one for `ExposedDays` |
| `GetIdentityBan(identifier)` | When a new one may be ordered after an exposure, or `nil` |
| `GetIdentityHistory(identifier)` | Every number and job of a character, for staff |

Jobs. `GetJobEmployees` gives the names people work under, and their `personnummer`.

| Function | Returns |
|---|---|
| `GetWorkName(source, job?)` | The name a player works under. Use it, not `GetFullName`, for what a boss, colleague or log shows |
| `GetFalseEmployment(identifier, job)` | `{ personnummer, firstname, lastname, name }` when the job is held under a false identity, else `nil`. Cheap, for staff lists |
| `GetEmployment(identifier, job)` | `{ personnummer, firstname, lastname, name, own, hiredAt }` |
| `FindEmployee(job, personnummer)` | The character working there under that number |
| `HireWithIdentity(identifier, job, grade, personnummer)` | Sets the job under the number on a card. `false` and `'unknown_number'` / `'not_theirs'` / `'failed'` / `'off'` |
| `JobNeedsFingerprint(job)` | Whether hiring takes a fingerprint (`Config.Identity.FingerprintJobs`) |

Bank and invoices:

| Function | Returns |
|---|---|
| `IdentityExists(personnummer)` | Whether somebody has this number now |
| `GetAccountHolder(personnummer)` | `{ personnummer, identifier, name, isFalse, frozen, closed }`, also for exposed and ended numbers |
| `IsIdentityFrozen(personnummer)` | The identity was exposed, so its account is frozen |
| `GetWagePersonnummer(source, job?)` | The number the wages belong to |

Server events: `yecoyz_core:server:identityCreated (identifier, personnummer)`, `:identityEnded (identifier,
personnummer, reason)` and `:identityExposed (identifier, personnummer, realPersonnummer, reason)`.

## Client API

| Function | Returns |
|---|---|
| `GetFramework()` / `GetInventory()` / `GetObject()` | Same as the server |
| `IsPlayerLoaded()` | A character is loaded |
| `GetPlayerData()` | The framework's raw player data |
| `GetIdentifier()`, `GetJob()`, `HasJob(jobs, minGrade)` | Same shapes as the server |
| `GetCharacter()`, `GetName()`, `GetFullName()`, `GetSex()` | `GetSex()`: 0 male / 1 female |
| `GetMoney(account)`, `GetItemCount(item)`, `HasItem(item, count)` | From the player data or ox_inventory. Do the real checks on the server. |
| `GetCurrentWeapon()` | The weapon item in the player's hands: `{ name, slot, hash, metadata }`, or nil (ox_inventory, qb-weapons). Changes fire `yecoyz_core:client:weaponChanged (weapon\|nil)`, also when its metadata changes (ammo, durability) |
| `SetInventoryBusy(state)` | Blocks the inventory (can't be opened, no item used, no reload) while `true`, e.g. while the hands are busy. ox_inventory `invBusy`, QBCore / Qbox `inv_busy`. Always set it back to `false` |
| `Notify(message, type, duration, title, icon)` | The core's own notification UI by default (`Config.Notify`) |
| `AddInteraction(data)` / `RemoveInteraction(id)` | See [Interactions](#interactions) |
| `GetActiveInteraction()` | The menu on screen: `{ index, options = { { name, label } } }`, or nil |
| `SetInteractionsDisabled(state)` | Hide and pause every interaction, e.g. during a minigame |
| `IsBootOpen(vehicle, door)`, `IsVehicleOpened(vehicle)` | The boot (`door` 4 when it is in the front), or anything at all, is open or has come off. `true` when there is nothing to open |
| `IsUIReady()` | The NUI page has loaded (messages sent before that are queued) |
| `ShowControls(rows, title, id)` / `HideControls(id)` | See [Controls card](#controls-card) |
| `DisableSpawnManager()` | Turns off spawnmanager's auto spawn |
| `OpenGarage(id, spawn, { type? })` / `StoreInGarage(id, { type? })` | The garage script's list of the player's vehicles in a garage made with `RegisterGarage`, or parks the vehicle they drive there. `true` when the garage script took it |
| `SupportsSpotGarages()` | Same as the server |
| `SetVehicleFuel(vehicle, level)` / `GetFuelSystem()` | Fills a vehicle (0-100) through ox_fuel, LegacyFuel, cdn-fuel, ps-fuel, lc_fuel, rcore_fuel, Renewed-Fuel or lyre_fuel (`Config.Fuel`), and the game's own level |
| `GetClothing(ped?)` / `SetClothing(clothing, ped?)` / `IsWearing(clothing, ped?)` / `GetClothingBody(ped?)` | Clothes only (components and props, never face, hair or tattoos), for outfits: `{ body = 'male' \| 'female' \| 'other', components = { ['11'] = { d, t } }, props = { ['0'] = { d = -1 } } }`. Works next to any clothing script and saves nothing in it. `SetClothing` fires `yecoyz_core:client:clothingChanged` |

## Notifications

`Core.Notify(message, type, duration, title, icon)` shows a small notification in the top-right corner: a ring coloured
for the type (`info`, `success`, `error`, `warning`) that shows the time left, an optional title and the message. Without a
title, the first sentence becomes one. The same message again counts up (×2) instead of filling the screen. Every type has
its own icon; `icon` takes any [lucide](https://lucide.dev/icons) name (`'bell'`) or a common Font Awesome one to replace it. From the server it is
`Core.Notify(source, message, type, duration, title, icon)`.
`Config.Notify = 'yecoyz'` is the default; set `'auto'`, `'ox_lib'`, `'framework'` or `'native'` to use something else.

## Interactions

A target system without the target key: look at a car, a person or a prop and its menu opens where you look. Parts with
a menu of their own, like a door handle, show it on that part while you look near it. Spots on the map show a small dot;
put the crosshair on it. Scroll the mouse wheel to switch between the options and press `E` to use the selected one.

The menu is a picture in the world (a DUI, `client/menu.lua`), so it stands still when the view turns: on the handle, the
person or the small prop itself, and on a car or a wall at the point you looked at. Look well past it and it opens again
there. What to show is worked out at most 20 times a second, less while the view stands still; every frame only draws it.

```lua
local id = Core.AddInteraction({
    id = 'cityhall_door',            -- optional; adding the same id again replaces it
    coords = vec3(-544.9, -204.4, 38.2),
    distance = 2.0,                  -- how close the player has to be (default Config.Interact.Distance)
    options = {
        { name = 'open', label = 'Open door', icon = 'door-open', onSelect = function(data) end },
        { name = 'lock', label = 'Lock door', icon = 'lock', jobs = 'police', serverEvent = 'cityhall:lock' },
        { name = 'knock', label = 'Knock', icon = 'hand', command = 'knock' },
    },
})
Core.RemoveInteraction(id)
```

Where the menu appears (use one of them):

| Field | Spot |
|---|---|
| `coords` | A fixed position |
| `entity` / `netId` | One entity. `bone = 'door_dside_f'` (or a list, the closest is used) or `offset = vec3(...)` pins the menu to a part of it, like a door handle. `radius` is how close to that part (metres) you must look, `areaBone` measures it from halfway to another bone |
| `models = { 'prop_atm_01' }` | Every entity of these models |
| `global = 'vehicle'` | Every `'vehicle'`, `'ped'` (not players), `'player'` or `'object'` (heavy, prefer `models`) |

Per option:

| Field | |
|---|---|
| `label` | Required, a text or a `function(entity)` that returns it. `name` identifies the option, `icon` is a [lucide](https://lucide.dev/icons) name; the common Font Awesome names work too |
| `onSelect(data)` | Called with `{ entity, netId, coords, distance, name, id }` |
| `event` / `serverEvent` / `command` | Alternatives to `onSelect`. `serverEvent` gets the data without `entity` (use `netId`) |
| `distance` | Shorter range than the registration |
| `jobs`, `items` | Same forms as `Core.HasJob` / `Core.HasItem` |
| `canInteract(entity, distance, coords, name)` | Return false to hide the option |
| `inVehicle` | Also show while the player is in a vehicle (hidden by default) |

The options of one spot are shown together. Registrations are removed when the resource that added them stops. The
key, distance and scan rate are in `Config.Interact`, as are the aiming settings: `HintDistance` (how many metres
further out than the reach the dots show) and `AimRadius` (how close the crosshair must be to a dot, as a share of the
screen height). Spots behind a wall or a closed door are hidden; set `throughWalls = true` on an interaction to show it
anyway, or `LineOfSight = false` to turn the check off for all of them. `Mode = 'aim'` opens every menu on its
dot only, and `Mode = 'nearest'` turns the dots and crosshair off: the menu of the closest spot in reach then opens by
itself. `ShowKey = true` shows the key on the selected option.

`Config.VehicleDoors.Enabled = true` adds the car doors: look at a door to get in on that side or to open and close it,
and at the front or rear end for the bonnet and the boot. It needs `Mode = 'look'`; turn off the doors of your target
script if you use it. `Config.VehicleDoors.OpenLid` is a list of option names: looking into an open boot or bonnet then
shows only those, in that order (`'gear_*'` matches a start, `'trunk'` and `'bonnet'` open and close the lid).

`Config.Interact.UI = 'ox_lib'` shows the selected option as ox_lib's text UI (`[E] Lock door`, with `Scroll 2 / 3`
below when there are several) instead of the menu on the spot, since ox_lib has nothing to pin to the world. Scrolling,
the key and everything else work the same. `OxPosition` sets where the text UI sits, and it falls back to the
yecoyz menu when ox_lib isn't running. Option icons are passed on as they are, so use names that exist in both lucide
and FontAwesome (`'lock'`, `'hand'`, `'door-open'`) if you switch.

## Controls card

Shows the keys of a mode and what they do, bottom-right. Each resource has its own card and the latest one is shown;
hiding it brings back the one below.

```lua
Core.ShowControls({
    { keys = { 'LMB' }, label = 'Select' },
    { keys = { 'Shift', 'Scroll' }, label = 'Rotate' },
    { keys = { 'Del' }, label = 'Delete', dim = true },   -- dim: not available right now
}, 'Editor')
Core.HideControls()
```

## Events

Use these instead of `esx:playerLoaded` / `QBCore:Client:OnPlayerLoaded` and the rest. They fire the same way on every framework.

```lua
Core.OnPlayerLoaded(function(source) end)              -- server; the client gets no arguments
Core.OnPlayerUnloaded(function(source) end)            -- server; the client gets no arguments
Core.OnJobUpdated(function(source, job, lastJob) end)  -- server; client: function(job)
```

Event names: `yecoyz_core:server:playerLoaded`, `:playerUnloaded`, `:jobUpdated`, and the same names with `client`.
The client also has `yecoyz_core:client:weaponChanged (weapon|nil)` (see `GetCurrentWeapon`).
The server also has `yecoyz_core:server:repChanged` (see [Reputation](#reputation)).

## Config

`config.lua`: `Framework` and `Inventory` are `'auto'` by default and `Notify` is `'yecoyz'`. There's also the default
notification title and duration, the `Interact` settings (key, distance, scan rate), `BossGrades` (ESX grade names that count as boss, since ESX jobs have no boss flag), `Society` (which banking script holds company accounts), `Rep` (reputation limits and decay), `Identity` (personal numbers and false identities, off by default), the cash item
used without a framework, `VersionCheck` and `Debug`.

## Update notices

On start, Core asks `https://yecoyz.com/api/version` for the latest version of every running `yecoyz_*` resource and
prints a console notice for the ones whose fxmanifest `version` is behind. A resource only needs a semver `version`
in its fxmanifest. Turn it off with `Config.VersionCheck = false`, or skip one resource with
`yecoyz_version_check 'no'` in its fxmanifest. The URL can be overridden with the `yecoyz_version_url` convar.

### Usage report

A minute after start and every 12 hours, Core also sends the names and versions of the running `yecoyz_*` resources to
`https://yecoyz.com/api/usage`, so we know what is in use and which versions need support. So that a server isn't counted
twice, it sends a random id kept in its KVP and its port, and yecoyz.com keeps a one-way hash of the IP address and port,
never the address itself. No server name, licence key or player data is sent. The report is part of Core and has no
setting; `Config.VersionCheck` only controls the update notice.

## UI

The NUI page is in `web/` (React + Vite, built from the shared `yecoyz_uilibrary` components). `web/dist` is committed,
so a fresh clone needs no build. After changing `web/src`, run `npm install && npm run build` in `web/`.
