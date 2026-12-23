Config = {
    -- 'auto' picks the first one running: es_extended (esx), qbx_core (qbox), qb-core (qb), else standalone.
    Framework = 'auto', -- 'auto' | 'esx' | 'qbox' | 'qb' | 'standalone'

    -- 'auto' uses ox_inventory when it runs, otherwise the framework's own inventory.
    Inventory = 'auto', -- 'auto' | 'ox_inventory' | 'framework'

    -- 'yecoyz' is the core's own notification UI. 'auto' uses ox_lib when it runs, then the framework, then the GTA feed.
    Notify = 'yecoyz', -- 'yecoyz' | 'auto' | 'ox_lib' | 'framework' | 'native'
    NotifyTitle = nil, -- default title for notifications (nil = none)
    NotifyDuration = 5000,

    -- Interactions (Core.AddInteraction): a menu on the prop or door handle you walk up to, no target key.
    Interact = {
        Enabled = true,
        UI = 'yecoyz', -- 'yecoyz' (a menu on the spot) | 'ox_lib' (ox_lib's text UI shows the selected option)
        -- 'look': look at a thing and its menu opens there; a door handle and other parts have their own.
        -- 'aim': spots near you show a dot, in reach a crosshair dot appears and the menu opens on the spot you aim it
        -- at. 'nearest': the menu of the closest spot in reach opens by itself (no dots).
        Mode = 'look',
        ShowKey = false, -- show the key on the selected option
        HintDistance = 3.0, -- look and aim: dots show this many metres further out than an interaction's reach
        AimRadius = 0.06, -- look and aim: how close the crosshair has to be to a dot, as a share of the screen height
        OxPosition = 'right-center', -- where ox_lib's text UI sits: 'right-center' | 'left-center' | 'top-center' | 'bottom-center'
        Key = 38, -- control that uses the selected option (38 = E). Scrolling switches between the options.
        KeyLabel = 'E', -- shown when the game can't tell which key the control is bound to
        Distance = 2.0, -- default distance in metres
        ScanInterval = 200, -- ms between looking for something in range
        LineOfSight = true, -- spots behind a wall or a closed door are hidden (throughWalls = true on an interaction skips it)
        HideInVehicle = true, -- nothing shows in a vehicle, except options with inVehicle = true
        ScrollLabel = 'Scroll', -- text next to the 1 / 3 counter
    },

    -- Car doors as interactions: look at a door to get in on that side or to open and close it, at the front or rear end
    -- for the bonnet and the boot. Needs Interact.Mode = 'look'. Turn off the doors of your target script if you use it.
    VehicleDoors = {
        Enabled = false,
        Distance = 1.8, -- metres from the handle
        Labels = {
            Enter = 'Get in',
            Open = 'Open door', Close = 'Close door',
            OpenBonnet = 'Open bonnet', CloseBonnet = 'Close bonnet',
            OpenTrunk = 'Open boot', CloseTrunk = 'Close boot',
        },
        -- Looking into an open boot or bonnet, only these options are shown, in this order: names of options from any
        -- script, * at the end for all that start so ('trunk' and 'bonnet' open and close the lid). nil = everything.
        OpenLid = nil, -- e.g. { 'trunk', 'bonnet', 'storage', 'gear_*' }
    },

    -- ESX has no boss flag on jobs: these grade names count as boss in GetJob().isBoss.
    BossGrades = { 'boss' },

    -- Company (society) accounts used by GetSocietyMoney / AddSocietyMoney / RemoveSocietyMoney.
    -- 'auto' picks esx_addonaccount (ESX), Renewed-Banking, qb-banking, qb-management, else 'internal' (the core's
    -- own yecoyz_core_society table). Needs oxmysql.
    Society = {
        System = 'auto', -- 'auto' | 'internal' | 'esx_addonaccount' | 'renewed-banking' | 'qb-banking' | 'qb-management'
        AccountPrefix = 'society_', -- esx_addonaccount account name: society_<job>
    },

    -- Garage script used when a resource gives a player a vehicle (GiveVehicle). 'auto' picks the first running one of
    -- jg-advancedgarages, zyke_garages, qbx_garages, qb-garages and esx_garage, else 'default' (the framework's
    -- vehicle table only). Default = garage name/id new vehicles go to; nil = the garage script's own default
    -- (qb/qbx: motelgarage, jg: Legion Square, esx_garage: its first garage, zyke: the player's default garage).
    Garage = {
        System = 'auto', -- 'auto' | 'default' | 'jg-advancedgarages' | 'zyke_garages' | 'qbx_garages' | 'qb-garages' | 'esx_garage'
        Default = nil,
        -- Job (work) garages for GiveJobVehicle: [job] = garage name/id. Not listed = the job name for qb-garages,
        -- qbx_garages and jg-advancedgarages (their job garages are named after the job by default), zyke_garages
        -- picks one of the job's own garages.
        JobGarages = {
            -- police = 'police',
        },
    },

    -- Key script used when a resource gives a player the keys of a vehicle it spawned (GiveVehicleKeys). 'auto' picks
    -- the first running one of zyke_vehiclekeys, qbx_vehiclekeys, wasabi_carlock, Renewed-Vehiclekeys and
    -- qb-vehiclekeys, else none.
    VehicleKeys = 'auto', -- 'auto' | 'none' | 'zyke_vehiclekeys' | 'qbx_vehiclekeys' | 'wasabi_carlock' | 'Renewed-Vehiclekeys' | 'qb-vehiclekeys'

    -- Fuel script used when a resource fills a vehicle it spawned (client SetVehicleFuel). 'auto' picks the first
    -- running one of ox_fuel, LegacyFuel, cdn-fuel, ps-fuel, lc_fuel, rcore_fuel, Renewed-Fuel and lyre_fuel, else the
    -- game's own fuel level.
    Fuel = 'auto', -- 'auto' | 'none' | 'ox_fuel' | 'LegacyFuel' | 'cdn-fuel' | 'ps-fuel' | 'lc_fuel' | 'rcore_fuel' | 'Renewed-Fuel' | 'lyre_fuel'

    -- Phone script phone numbers are read from (GetPhoneNumber, GetCharacter().phone, GetJobEmployees). 'auto' uses
    -- sd-phone when it runs, else the framework's number. With sd-phone's SIM cards on, a number is only known while
    -- the player is online.
    Phone = 'auto', -- 'auto' | 'none' | 'sd-phone'

    -- Item used for cash when there is no framework but ox_inventory runs.
    MoneyItem = 'money',

    -- Reputation (GetRep / AddRep / SetRep): points per character on named tracks, shared by every resource. Any track
    -- name works; tracks listed here get their own limits and decay. 'street' is the player's name on the street, used
    -- by the yecoyz underworld scripts. Stored in MySQL (yecoyz_core_rep) when oxmysql runs, else in the KVP store.
    Rep = {
        Default = { Min = 0, Max = 100000 }, -- limits for tracks not listed below (Max = nil: no upper limit)
        Tracks = {
            street = {
                Min = 0,
                Max = 100000,
                -- Points lost per day without gaining any, once AfterDays have passed since the last gain.
                -- PerDay = 0 turns decay off.
                Decay = { PerDay = 0, AfterDays = 7 },
            },
        },
    },

    -- Identities: a personal number (personnummer) for every character, false identities, and the name each job is held
    -- under. The yecoyz ID card, boss menu and duty scripts use them when they are on. Needs oxmysql, started before
    -- this resource. Off: no tables are made and nothing changes.
    Identity = {
        Enabled = false, -- true, or `set yecoyz_identity 1` in server.cfg
        ExposedDays = 14, -- days without a new false identity after one was exposed
        -- Jobs that take a fingerprint when hiring: a false identity never gets in there.
        FingerprintJobs = { 'police', 'sheriff', 'bcso', 'sasp', 'ambulance', 'judge' },
    },

    -- Police alerts from every yecoyz resource (Core.Dispatch). 'auto' uses the first running of yecoyz_mdt,
    -- ps-dispatch, cd_dispatch, qs-dispatch, rcore_dispatch and lb-tablet; with none of them the core sends its own
    -- alert (a notification and a blip with the search area) to everyone with one of the Jobs. 'none' sends nothing
    -- (the local event 'yecoyz_core:server:dispatch' still fires for your own script).
    Dispatch = {
        Enabled = true,
        System = 'auto', -- 'auto' | 'core' | 'none' | 'yecoyz_mdt' | 'ps-dispatch' | 'cd_dispatch' | 'qs-dispatch' | 'rcore_dispatch' | 'lb-tablet'
        Jobs = { 'police', 'sheriff' }, -- who gets alerts when a resource doesn't say
        OnDutyOnly = true,              -- the core alert only goes to players on duty
        Duration = 300,                 -- seconds an alert's blip stays
        Blip = { sprite = 161, colour = 1, scale = 1.0 },
    },

    -- Phone calls from yecoyz resources (Core.SetCallChannel) go through this voice script: 'auto' (pma-voice when it
    -- runs), 'pma-voice' or 'none'.
    Voice = {
        System = 'auto',
    },

    -- Logs from every yecoyz resource (Core.Log). They go to Discord webhooks and/or the console, and always to the
    -- local event 'yecoyz_core:server:log' for other logging scripts. Keep webhooks out of shared files: the convars
    -- yecoyz_logs_webhook (everything) and yecoyz_logs_webhook_<resource> (one resource) win over Webhook / Webhooks.
    Logs = {
        Enabled = true,
        Console = false,          -- also print every log line in the server console
        Webhook = '',             -- Discord webhook for every resource ('' = none)
        Webhooks = {},            -- per resource: { yecoyz_drugsell = 'https://discord.com/api/webhooks/...' }
        Resources = {},           -- turn one resource's logs off: { yecoyz_drugsell = false }
        Username = 'Yecoyz logs', -- the name the webhook posts as
        Color = 0x8C7B52,         -- embed colour; Colors = { sold = 0x4ADE80 } per event or resource
    },

    -- Print a console notice when a yecoyz_* resource has a newer version on yecoyz.com (checked on start).
    VersionCheck = true,

    Debug = false,
}
