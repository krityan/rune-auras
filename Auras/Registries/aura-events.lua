-- Aura events: the moments an aura can react to (an animation plays), which
-- auras have each, and passing them to whatever reacts. The aura manager
-- decides when they happen.

local dataSources = require("Auras/Registries/data-sources")

local auraEvents = {}

---@alias AuraEventID
---| "start"   # its source became active: an ability went on cooldown, a buff was gained
---| "finish"  # its source stopped being active: an ability came off cooldown, a buff ended
---| "show"    # it appeared: it loaded, or its hide options stopped hiding it
---| "hide"    # it disappeared: it unloaded, or its hide options hid it
---| "used"    # its ability was used: the game says so on every use, a server tick after the press at most
---| "pressed" # a key its ability is bound to on the action bars was pressed, outside chat, whether or not the game used it

---@class AuraEvent
---@field id AuraEventID
---@field label string Says what it happens to (the aura's data, or the aura) and what happens.
---@field needsState boolean? Only for an aura whose source can be active or not (see STATE_TYPES).
---@field needsSourceField string? Only for an aura whose source has this field: "uses" or "presses", for an ability (see DataSource).

-- In the editor's order: the aura's, then its data's, then those only some
-- data sources have.
---@type AuraEvent[]
auraEvents.EVENTS = {
    { id = "show", label = "Aura - Appear" },
    { id = "hide", label = "Aura - Disappear" },
    { id = "start", label = "Data - Start", needsState = true },
    { id = "finish", label = "Data - End", needsState = true },
    { id = "pressed", label = "Ability - Key pressed", needsSourceField = "presses" },
    { id = "used", label = "Ability - Used", needsSourceField = "uses" },
}

-- Data types whose sources are active or not, rather than a value that's
-- always there (lifepoints, adrenaline).
local STATE_TYPES = {
    cooldown = true, specialAttack = true, buff = true, debuff = true, targetDebuff = true, channel = true,
    stalledAbility = true, extraAction = true,
}

--- Whether an aura's source can be active or not, so it has Start and End.
---@param aura Aura
---@return boolean
function auraEvents.HasState(aura)
    local source = dataSources.ForAura(aura)
    return source ~= nil and STATE_TYPES[source.type] == true
end

--- Whether an event can happen to an aura.
---@param aura Aura
---@param event AuraEvent
---@return boolean
function auraEvents.Applies(aura, event)
    if event.needsSourceField ~= nil then
        local source = dataSources.ForAura(aura)
        return source ~= nil and source[event.needsSourceField] ~= nil
    end

    return not event.needsState or auraEvents.HasState(aura)
end

---@alias AuraEventListener fun(aura: Aura, eventID: AuraEventID, display: Placed)

---@type AuraEventListener[]
local listeners = {}
---@type table<string, boolean> Each listener error already logged, so a repeating one logs once.
local loggedErrors = {}

--- Calls a function whenever an event happens to an aura.
---@param listener AuraEventListener
function auraEvents.Subscribe(listener)
    listeners[#listeners + 1] = listener
end

--- Tells every listener an event happened to an aura. Each is guarded
--- separately, so one that fails (logged once) doesn't stop the rest.
---@param aura Aura
---@param eventID AuraEventID
---@param display Placed The aura's display, which is still drawn.
function auraEvents.Fire(aura, eventID, display)
    for _, listener in ipairs(listeners) do
        local ok, problem = pcall(listener, aura, eventID, display)
        if not ok then
            problem = tostring(problem)

            if not loggedErrors[problem] then
                loggedErrors[problem] = true
                log("[ERROR] RuneAuras: reacting to an aura's " .. eventID .. " event failed: " .. problem)
            end
        end
    end
end

return auraEvents
