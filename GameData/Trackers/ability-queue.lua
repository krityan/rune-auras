-- The ability queued on the action bars, and how the game's queue effect
-- over its slot looks now: a ring and a turning arc that fade in when it's
-- queued and out once it fires. An aura copies them to look the same. Read
-- when asked, once a Logic tick.

local actionBar = require("GameData/Trackers/action-bar")
local gameApi = require("GameData/game-api")
local gameClock = require("GameData/Trackers/game-clock")
local varChanges = require("GameData/Trackers/var-changes")

local abilityQueue = {}

local LISTENER_ID = "runeAuras_abilityQueue"
-- The queued ability's action bar slot, counted from 1; 0 with none. The bar
-- it's on is in another var, but numbered the game's own way, so it's found
-- from the slot's queue layer instead.
local QUEUED_SLOT_VAR = "COMBATV2_QUEUED_SLOT"
local NONE = 0
-- The sprites of the game's queue effect: the turning arc, and the still
-- ring under it. Both fade together.
abilityQueue.ARC_SPRITE = 18967
abilityQueue.RING_SPRITE = 18968

--- The queue effect over one slot.
---@class QueueEffect
---@field slot integer The slot's place on the action bars (see actionBar.SlotIndex).
---@field alpha number 0 (invisible) to 1.
---@field rotation number The arc's rotation, in turns (0 to 1).

---@type integer? The queued slot: nil until known, NONE with nothing queued.
local queuedSlot = nil
---@type QueueEffect[] The slots whose effect shows, kept until it has faded.
local effects = {}
---@type integer? The Logic tick effects were last read on.
local readTick = nil
-- Whether the queued slot changed and its new effect isn't followed yet (see followQueuedSlot).
local isSearching = true

-- What the visitor found in a queue layer: the arc's opacity and rotation.
local foundAlpha, foundRotation = nil, nil

--- Notes the arc's opacity and rotation, among a queue layer's sprites.
--- Shared by every walk, so reading makes no closures.
---@param child userdata
---@return boolean stop True once found.
local function visit(child)
    if gameApi.SpriteID(child) ~= abilityQueue.ARC_SPRITE then
        return false
    end

    foundAlpha, foundRotation = gameApi.Alpha(child), gameApi.SpriteRotation(child)
    return true
end

--- The queued slot. The var is read directly until a change brings it, as
--- one that hasn't changed since a reload never comes through.
---@return integer slot NONE with nothing queued.
local function currentQueuedSlot()
    if queuedSlot == nil and gameApi.PlayerAvailable() then
        queuedSlot = math.tointeger(gameApi.CachedVarPlayer(QUEUED_SLOT_VAR))
    end

    return queuedSlot or NONE
end

--- The effect over a slot, if it's followed.
---@param index integer
---@return QueueEffect?
local function effectIn(index)
    for _, effect in ipairs(effects) do
        if effect.slot == index then
            return effect
        end
    end

    return nil
end

--- Starts following the queued slot's effect, once the queued slot changes:
--- every layer for that slot number newly shown, on whichever bar. The same
--- slot on another bar can still be showing as its effect fades out, so
--- it's followed already rather than taken for the new one. Looks again each
--- time until the new one shows.
local function followQueuedSlot()
    if not isSearching then
        return
    end

    local slot = currentQueuedSlot()
    if slot < 1 or slot > actionBar.SLOT_COUNT then
        isSearching = false
        return
    end

    for bar = 1, actionBar.BAR_COUNT do
        local index = actionBar.SlotIndex(bar, slot)
        local layer = nil
        if effectIn(index) == nil then
            layer = actionBar.QueueLayer(index)
        end

        if layer ~= nil and gameApi.IsShown(layer) then
            effects[#effects + 1] = { slot = index, alpha = 0, rotation = 0 }
            isSearching = false
        end
    end
end

--- Copies each followed effect's look from the game, dropping those whose
--- layer has hidden: one replaced in the queue fades out while the new one
--- fades in.
local function readEffects()
    for position = #effects, 1, -1 do
        local effect = effects[position]
        local layer = actionBar.QueueLayer(effect.slot)
        foundAlpha, foundRotation = nil, nil

        if layer ~= nil and gameApi.IsShown(layer) then
            gameApi.EachDynamicChild(layer, visit)
        end

        if foundAlpha == nil then
            table.remove(effects, position)
        else
            effect.alpha, effect.rotation = foundAlpha, foundRotation or 0
        end
    end
end

--- Reads the queue once a Logic tick, when asked.
local function refresh()
    local now = gameClock.LogicTick()
    if now ~= nil and now == readTick then
        return
    end

    readTick = now
    followQueuedSlot()
    readEffects()
end

--- How the game's queue effect looks over a slot showing one of an
--- ability's icons, while it's queued and as the effect fades once it fires.
---@param sprites integer[] The ability's icons (see actionBar.IsUsable).
---@return number? alpha 0 to 1; nil while no slot showing it has the effect.
---@return number? rotation The arc's, in turns (0 to 1).
function abilityQueue.Effect(sprites)
    refresh()

    local bestAlpha, bestRotation = nil, nil
    for _, effect in ipairs(effects) do
        local shown = actionBar.SpriteIn(effect.slot)
        for _, sprite in ipairs(sprites) do
            if sprite == shown and (bestAlpha == nil or effect.alpha > bestAlpha) then
                bestAlpha, bestRotation = effect.alpha, effect.rotation
            end
        end
    end

    return bestAlpha, bestRotation
end

--- Follows the queued slot through VarTransmit.
---@param name string
---@param value any
local function onVarChanged(name, value)
    if name == QUEUED_SLOT_VAR then
        queuedSlot = math.tointeger(value) or NONE
        isSearching = true
    end
end

--- Forgets the queue, e.g. on leaving the game.
function abilityQueue.Reset()
    queuedSlot, readTick, isSearching = nil, nil, true
    effects = {}
end

--- Starts following the var.
function abilityQueue.Start()
    varChanges.Listen(LISTENER_ID, onVarChanged)
end

--- Stops following the var.
function abilityQueue.Stop()
    varChanges.Unlisten(LISTENER_ID)
end

return abilityQueue
