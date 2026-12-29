-- The target info panel's buff slots: which effects it shows on the
-- player's current target, by sprite, and the number on each. Nothing names
-- an effect or who put it there, and the panel has no timers.

local gameApi = require("GameData/game-api")
local gameClock = require("GameData/Trackers/game-clock")

local targetPanel = {}

-- The target info panel's 12 buff slots: each a sprite, with a text over it
-- for its stacks or percentage.
local SLOT_PREFIX = "TOPLEVEL_V2_TARGET_INFO__GRAPHIC_"
local SLOT_TEXT_PREFIX = "TOPLEVEL_V2_TARGET_INFO__TEXT_"
targetPanel.SLOT_COUNT = 12

---@type string[]? The slots' sprite component names, built once.
local slotNames = nil
---@type string[]? The slots' text component names, in the same order.
local slotTextNames = nil

-- The last read and when it was made: the target debuff and effect trackers
-- both read the panel in the same server tick's handlers, so the second
-- gets the first's. Keyed on the Logic tick too, so a read later in the
-- same server tick (a spell cast) sees the panel as it is then.
local readServerTick, readLogicTick = nil, nil
local readIcons, readFilled = nil, 0
---@type table<integer, integer> Sprite to the slot it was in at the last read, from 1.
local readSlotOf = {}

--- A game interface component by name.
---@param name string
---@return userdata? component nil while the game has it unloaded.
local function componentNamed(name)
    local combinedID = gameApi.Cached(gameApi.ComponentID, name)
    return combinedID and gameApi.ComponentByID(combinedID)
end

--- Reads the slots' sprites from the panel, noting each one's slot in
--- readSlotOf. Only shown slots count: a slot the panel hides (left over
--- from the last target, or while it waits for a new target's effects)
--- keeps its old sprite.
---@return table<integer, boolean>? icons
---@return integer filled
local function readSlots()
    if slotNames == nil then
        slotNames, slotTextNames = {}, {}

        for index = 0, targetPanel.SLOT_COUNT - 1 do
            slotNames[#slotNames + 1] = SLOT_PREFIX .. index
            slotTextNames[#slotTextNames + 1] = SLOT_TEXT_PREFIX .. index
        end
    end

    local icons, filled = {}, 0
    readSlotOf = {}

    for index, name in ipairs(slotNames) do
        local slot = componentNamed(name)
        if slot == nil then
            return nil, 0
        end

        local sprite = gameApi.SpriteID(slot)
        if sprite ~= nil and sprite >= 0 and gameApi.IsShown(slot) then
            icons[sprite] = true
            filled = filled + 1
            readSlotOf[sprite] = index
        end
    end

    return icons, filled
end

--- The sprites the target info panel shows for the current target, read
--- at most once a moment (see readServerTick). Callers share the table, so
--- they mustn't change it.
---@return table<integer, boolean>? icons The sprites in its buff slots; nil while the game has the panel unloaded (no target, or the panel turned off).
---@return integer filled How many slots show something.
function targetPanel.Icons()
    local serverTick, logicTick = gameClock.ServerTicks(), gameClock.LogicTick()
    local isSameMoment = logicTick ~= nil and serverTick == readServerTick and logicTick == readLogicTick
    if not isSameMoment then
        readServerTick, readLogicTick = serverTick, logicTick
        readIcons, readFilled = readSlots()
    end

    return readIcons, readFilled
end

--- The number the panel shows on a sprite for the current target, from the
--- text over its slot: stacks ("5") or a percentage ("12%"). Only read
--- when asked, as the timed debuffs don't need it.
---@param sprite integer
---@return integer? number nil while the sprite isn't shown or shows no number.
function targetPanel.Number(sprite)
    local icons = targetPanel.Icons()
    local slotIndex = icons ~= nil and icons[sprite] and readSlotOf[sprite] or nil
    if slotIndex == nil then
        return nil
    end

    local text = componentNamed(slotTextNames[slotIndex])
    local content = text and gameApi.IsShown(text) and gameApi.TextContent(text)
    local digits = tostring(content or ""):match("^%s*(%d+)%%?%s*$")
    return digits and math.tointeger(tonumber(digits)) or nil
end

return targetPanel
