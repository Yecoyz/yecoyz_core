-- The interaction menu's picture: web/dist/index.html?menu=1 on a DUI, drawn on a point in the world. The game places it, so
-- it stands still when the view turns, and the page only does something when the menu itself changes.
-- Two of them: one can fade out where it was while the next one opens somewhere else. client/interact.lua decides what is shown.
local Menu = {}
Core.Menu = Menu

local W, H = 420, 260           -- the page, in its own pixels
local ANCHOR_X, ANCHOR_Y = 12, 28 -- where in the page the spot is (web/src/Menu.tsx has the same)
local QUALITY = 2               -- the texture has twice the pixels it is drawn with, else text blurs between pixels
local LEAVE_MS = 190            -- the page's closing animation and a few frames
local CLEAN_MS = 120            -- a page that is used again right away may still show its last menu this long
local TRUST_MS = 6000           -- a page that never reports in is used anyway
local LAYOUT_MS = 3000          -- how often a new resolution is looked for

local slots = {}
local open                      -- the slot of the menu on screen
local seq = 0
local layout = { at = -LAYOUT_MS }

local function refreshLayout(now)
    if now - layout.at < LAYOUT_MS then return end
    layout.at = now
    local w, h = GetActiveScreenResolution()
    if w == layout.w and h == layout.h then return end
    local scale = math.max(1.0, h / 1440.0)
    layout.w, layout.h, layout.scale = w, h, scale
    layout.spriteW, layout.spriteH = W * scale / w, H * scale / h
    layout.x, layout.y = (W / 2 - ANCHOR_X) * scale / w, (H / 2 - ANCHOR_Y) * scale / h
end

--- Width / height of the screen, and a size at 1080p as a share of its height.
function Menu.Aspect()
    refreshLayout(GetGameTimer())
    return layout.w / layout.h
end

local function send(slot, action, data)
    if slot.ready then SendDuiMessage(slot.dui, json.encode({ action = action, data = data })) end
end

function Menu.Create()
    if slots[1] then return end
    refreshLayout(GetGameTimer())
    for i = 1, 2 do
        local dui = CreateDui(('https://cfx-nui-%s/web/dist/index.html?menu=%d'):format(GetCurrentResourceName(), i),
            math.floor(W * layout.scale * QUALITY), math.floor(H * layout.scale * QUALITY))
        local dict = 'yecoyz_core_menu_' .. i
        CreateRuntimeTextureFromDuiHandle(CreateRuntimeTxd(dict), 'menu', GetDuiHandle(dui))
        slots[i] = { dui = dui, dict = dict, made = GetGameTimer(), freeAt = 0 }
    end
end

local function trust(slot)
    slot.ready = true
    if slot == open then send(slot, 'interact:show', slot.data) end
end

RegisterNUICallback('menuReady', function(data, cb)
    local slot = slots[tonumber(data.menu)]
    if slot then trust(slot) end
    cb({ ok = true })
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for _, slot in ipairs(slots) do DestroyDui(slot.dui) end
end)

-- About how wide the menu is, to keep it inside the screen.
local function measure(data)
    local longest = 0
    for _, option in ipairs(data.options) do longest = math.max(longest, utf8.len(option.label) or #option.label) end
    local rows = math.min(#data.options, 6)
    return math.min(W - ANCHOR_X, 24 + 60 + longest * 8.5 + (data.showKey and 30 or 0)), rows * 34 + (#data.options > 6 and 24 or 0)
end

--- Opens a menu at a new place; the one that was open fades out where it is.
---@param data { options: { id: number, label: string, icon: string? }[], index: number, key: string, showKey: boolean }
function Menu.Open(data)
    Menu.Create()
    local now = GetGameTimer()
    Menu.Close()
    local slot = slots[1]
    if slots[1].freeAt > slots[2].freeAt then slot = slots[2] end
    slot.drawAt = now < slot.freeAt + CLEAN_MS and now + CLEAN_MS or 0
    slot.freeAt = math.huge
    open = slot
    Menu.Change(data, true)
end

--- Other options in the menu that is open.
function Menu.Change(data, isNew)
    if isNew then seq = seq + 1 end
    data.target = seq
    open.data = data
    open.width, open.height = measure(data)
    send(open, 'interact:show', data)
end

function Menu.Select(index)
    open.data.index = index
    send(open, 'interact:index', index)
end

function Menu.Press() send(open, 'interact:press') end

function Menu.Close()
    if not open then return end
    send(open, 'interact:hide')
    open.freeAt = GetGameTimer() + LEAVE_MS
    open = nil
end

-- How far a side that is `size` long has to move to end inside the screen.
local function inside(at, before, after)
    if at + after > 0.985 then return 0.985 - after - at end
    if at - before < 0.015 then return 0.015 + before - at end
    return 0.0
end

local function draw(slot, now)
    local at = slot.at
    if not at or now < slot.drawAt then return end
    SetDrawOrigin(at.x, at.y, at.z, 0)
    DrawSprite(slot.dict, 'menu', layout.x + slot.dx, layout.y + slot.dy, layout.spriteW, layout.spriteH, 0.0, 255, 255, 255, 255)
end

--- Is a menu open or fading? If not, there is nothing to draw.
function Menu.IsBusy()
    if open then return true end
    local now = GetGameTimer()
    for _, slot in ipairs(slots) do if now < slot.freeAt then return true end end
    return false
end

--- Every frame while a menu is open or fading.
---@param at vector3? where the open one is
---@return boolean busy something was drawn or will be
function Menu.Draw(at)
    if not slots[1] then return false end
    local now = GetGameTimer()
    local busy = false
    for _, slot in ipairs(slots) do
        if not slot.ready and now - slot.made > TRUST_MS then trust(slot) end
        if slot == open then
            busy = true
            local onScreen, x, y = GetScreenCoordFromWorldCoord(at.x, at.y, at.z)
            slot.at = onScreen and at or nil
            if onScreen then
                local px, py = layout.scale / layout.w, layout.scale / layout.h
                slot.dx, slot.dy = inside(x, 0.0, slot.width * px), inside(y, 19 * py, slot.height * py)
                draw(slot, now)
            end
        elseif now < slot.freeAt then
            busy = true
            draw(slot, now)
        else
            slot.at = nil
        end
    end
    return busy
end
