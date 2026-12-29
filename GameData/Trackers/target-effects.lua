-- Debuffs on the player's current target that aren't timed from a use (the
-- target debuff catalogue's OTHER): whether each shows on the target info
-- panel, and the number on it. Who applied one, or when, can't be seen.

local playerTarget = require("GameData/Trackers/player-target")
local targetDebuffCatalogue = require("GameData/Catalogues/target-debuff-catalogue")
local targetPanel = require("GameData/Trackers/target-panel")

local targetEffects = {}

local EVENT_ID = "runeAuras_targetEffects"
local NO_TARGET = playerTarget.NONE
-- Reads in a row without an effect's icon before it counts as gone.
local ABSENT_READS = 2

--- An effect showing on the current target.
---@class ShownEffect
---@field target integer The target's NPC uid.
---@field absentReads integer Reads in a row without its icon.
---@field number integer The number on its icon as last read (stacks or a percentage): 1 while it shows none.

---@type table<string, ShownEffect> Entry key to the effect, while it shows.
local shown = {}
---@type table<string, integer> Entry key to the most its number has been this session, for its max, as a stacking buff has.
local mostNumbers = {}

--- Follows the panel once a server tick: an effect starts when its icon
--- first shows on the current target, and ends after enough reads without
--- it, or when the target changes or the panel unloads.
local function onServerTick()
    local current = playerTarget.Current()
    local icons, filled = nil, 0
    if current ~= nil and current ~= NO_TARGET then
        icons, filled = targetPanel.Icons()
    end

    if icons == nil then
        shown = {}
        return
    end

    -- With every slot full, an effect may be on the target but not shown, so it isn't ended.
    local isPanelFull = filled >= targetPanel.SLOT_COUNT
    for _, entry in ipairs(targetDebuffCatalogue.OTHER) do
        local effect = shown[entry.key]
        if effect ~= nil and effect.target ~= current then
            effect = nil
        end

        if icons[entry.icon] then
            effect = effect or { target = current, absentReads = 0 }
            effect.absentReads = 0
            effect.number = targetPanel.Number(entry.icon) or 1
            mostNumbers[entry.key] = math.max(mostNumbers[entry.key] or 0, effect.number)
        elseif effect ~= nil and not isPanelFull then
            effect.absentReads = effect.absentReads + 1

            if effect.absentReads >= ABSENT_READS then
                effect = nil
            end
        end

        shown[entry.key] = effect
    end
end

--- An effect showing on the current target: one seen on a target the
--- player has since swapped from doesn't count, though it's only dropped on
--- the next server tick.
---@param entry TargetEffectEntry
---@return ShownEffect? effect
local function shownOnCurrent(entry)
    local effect = shown[entry.key]
    if effect == nil or effect.target ~= playerTarget.Current() then
        return nil
    end

    return effect
end

--- An effect on the current target, read as a stacking buff reads: the
--- number on its icon (1 while it shows none) over the most it's been this
--- session, with no cap for a percentage; 0 of 0 while it's off.
---@param entry TargetEffectEntry
---@return number curr
---@return number max
---@return nil unrounded
---@return integer stacks The same number, for $stacks.
function targetEffects.Read(entry)
    local effect = shownOnCurrent(entry)
    if effect == nil then
        return 0, 0, nil, 0
    end

    return effect.number, mostNumbers[entry.key], nil, effect.number
end

--- Forgets the effects and the most each number has been, e.g. on leaving the game.
function targetEffects.Reset()
    shown, mostNumbers = {}, {}
end

--- Starts reading the panel each server tick. Call once, at load.
function targetEffects.Start()
    Event.ServerLogic.Subscribe(EVENT_ID, onServerTick)
end

--- Stops following events.
function targetEffects.Stop()
    Event.ServerLogic.Unsubscribe(EVENT_ID)
end

return targetEffects
