-- Ability uses: which ability or spell the player used, from the var the
-- game sends again on every use, so recasts count. Each ability's uses are
-- counted, so anything polling can tell a new use from one it has seen.

local abilityCatalogue = require("GameData/Catalogues/ability-catalogue")
local gameClock = require("GameData/Trackers/game-clock")
local varChanges = require("GameData/Trackers/var-changes")

local abilityUses = {}

local LISTENER_ID = "runeAuras_abilityUses"
-- The struct id of the ability or spell just used, sent again on every use.
local JUST_USED_VAR = "COMBATV2_JUST_USED_ABILITY"

---@type integer? The struct last used, as it arrived; nil before any use this session.
local lastStruct = nil
---@type table<string, integer> Ability key (see abilityCatalogue.Key) to how many times it's been used this session.
local counts = {}
---@type table<string, integer> Ability key to the Logic tick its last use was reported on.
local lastTicks = {}

--- Notes a reported use.
---@param name string
---@param value any
local function onVarChanged(name, value)
    if name ~= JUST_USED_VAR then
        return
    end

    lastStruct = tonumber(value)
    local key = lastStruct and abilityCatalogue.StructKey(lastStruct)
    if key == nil then
        return
    end

    counts[key] = (counts[key] or 0) + 1
    lastTicks[key] = gameClock.LogicTick() or lastTicks[key]
end

--- The struct id of the ability or spell used last.
---@return integer? structID nil before any use this session.
function abilityUses.LastStruct()
    return lastStruct
end

--- How many times an ability has been used this session; it goes up by one
--- with each use.
---@param key string As abilityCatalogue.Key.
---@return integer
function abilityUses.Count(key)
    return counts[key] or 0
end

--- The Logic tick an ability's last use was reported on.
---@param key string As abilityCatalogue.Key.
---@return integer? tick nil if it hasn't been used this session, or the tick wasn't known.
function abilityUses.LastTick(key)
    return lastTicks[key]
end

--- Forgets every use, on leaving the game.
function abilityUses.Reset()
    lastStruct, counts, lastTicks = nil, {}, {}
end

--- Starts following uses. Call once, at load.
function abilityUses.Start()
    varChanges.Listen(LISTENER_ID, onVarChanged)
end

--- Stops following uses.
function abilityUses.Stop()
    varChanges.Unlisten(LISTENER_ID)
end

return abilityUses
