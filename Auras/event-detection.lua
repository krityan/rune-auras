-- Event detection: works out from each draw of a mounted aura which events
-- (see aura-events) just happened to it, and fires them. The aura manager
-- calls it; aura-animations is one of the listeners.

local auraEvents = require("Auras/Registries/aura-events")
local dataSources = require("Auras/Registries/data-sources")
local gameClock = require("GameData/Trackers/game-clock")

local eventDetection = {}

--- What detection remembers about a mounted aura's last draw, to compare
--- the next one with. Made afresh when the aura's display is, so a remade
--- display's first draw fires nothing it didn't before.
---@class DetectionState
---@field activeSourceID string? The source wasActive was read from.
---@field wasActive boolean? Whether its source was active; nil until read, so the first read starts nothing.
---@field countsSourceID string? The source seenCounts were read from.
---@field seenCounts table<AuraEventID, integer> Each count event's count (see COUNT_EVENTS); absent until read, so the first read fires nothing.

---@type table<MountedEntry, DetectionState> Weak, so it goes with the entry.
local states = setmetatable({}, { __mode = "k" })
---@type table<integer, boolean> Aura id to whether it was showing when last drawn, kept when its display is made again, so remaking one isn't an Appear.
local visibleStates = {}
---@type table<integer, integer> Aura id to the last Logic tick a change of its showing is adopted without an event (see AdoptNextVisibility).
local adoptUntilTicks = {}
-- How long, in Logic ticks, a change of showing the editor causes can take
-- to come: a load or unload follows on the next step.
local ADOPT_WINDOW_TICKS = 5
-- Set once the player's values have been drawn: what shows before then
-- (logging in, the plugin loading) isn't an event.
local isReady = false

-- Events fired when a count a source keeps goes up, and how each is read.
---@type { id: AuraEventID, read: fun(sourceID: string?): integer? }[]
local COUNT_EVENTS = {
    { id = "pressed", read = dataSources.Presses },
    { id = "used", read = dataSources.Uses },
}

--- Tells the event listeners an event happened to a mounted aura.
---@param entry MountedEntry
---@param eventID AuraEventID
local function fire(entry, eventID)
    auraEvents.Fire(entry.aura, eventID, entry.display)
end

--- A mounted aura's detection state, made the first time it's drawn.
---@param entry MountedEntry
---@return DetectionState
local function stateOf(entry)
    local state = states[entry]
    if state == nil then
        state = { seenCounts = {} }
        states[entry] = state
    end

    return state
end

--- Fires Start or End when an aura's source became active or stopped. Its
--- first read after it was mounted, its source changed (a weapon switch,
--- for "Equipped weapon") or the player came back fires nothing: the
--- source was already as it is.
---@param entry MountedEntry
---@param state DetectionState
---@param sourceID string?
---@param curr number?
---@param playerAvailable boolean
local function detectDataEvent(entry, state, sourceID, curr, playerAvailable)
    if not playerAvailable then
        state.wasActive = nil
        return
    end

    if sourceID ~= state.activeSourceID then
        state.activeSourceID, state.wasActive = sourceID, nil
    end

    local isActive = curr ~= nil and curr > 0
    local wasActive = state.wasActive
    state.wasActive = isActive

    local changed = wasActive ~= nil and isActive ~= wasActive and auraEvents.HasState(entry.aura)
    if changed then
        fire(entry, isActive and "start" or "finish")
    end
end

--- Fires Key pressed or Used when the count it follows went up since the
--- last draw (a key the ability is bound to pressed, the ability used). The
--- first read after the aura was mounted or its source changed fires
--- nothing, and a count that went down (the uses forgotten on leaving the
--- game) only becomes the new one to compare with.
---@param entry MountedEntry
---@param state DetectionState
---@param sourceID string?
local function detectCountEvents(entry, state, sourceID)
    if sourceID ~= state.countsSourceID then
        state.countsSourceID, state.seenCounts = sourceID, {}
    end

    for _, countEvent in ipairs(COUNT_EVENTS) do
        local count = countEvent.read(sourceID)
        local seen = state.seenCounts[countEvent.id]
        state.seenCounts[countEvent.id] = count

        if count ~= nil and seen ~= nil and count > seen then
            fire(entry, countEvent.id)
        end
    end
end

--- Fires Appear or Disappear when an aura started or stopped showing: its
--- display's hide options changed their mind, it was mounted, or it began
--- leaving. An aura not seen since it was last unmounted counts as not
--- showing.
---@param entry MountedEntry
local function detectVisibilityEvent(entry)
    local auraID = entry.aura.id
    local isVisible = entry.display:IsVisible()
    local wasVisible = visibleStates[auraID]
    visibleStates[auraID] = isVisible

    if wasVisible == nil then
        wasVisible = not isReady and isVisible
    end

    if isVisible == wasVisible then
        return
    end

    local adoptUntil = adoptUntilTicks[auraID]
    adoptUntilTicks[auraID] = nil

    local tick = gameClock.LogicTick()
    local isAdopted = adoptUntil ~= nil and tick ~= nil and tick <= adoptUntil
    if not isAdopted then
        fire(entry, isVisible and "show" or "hide")
    end
end

--- Fires the events a draw of a mounted aura brought about. Call after
--- the display is fed its values.
---@param entry MountedEntry Its display placed (not a group's).
---@param sourceID string? The source it read.
---@param curr number? The source's current value.
---@param playerAvailable boolean Whether the player's values could be read this step.
function eventDetection.Update(entry, sourceID, curr, playerAvailable)
    local state = stateOf(entry)
    detectDataEvent(entry, state, sourceID, curr, playerAvailable)
    detectCountEvents(entry, state, sourceID)
    detectVisibilityEvent(entry)
end

--- Notes that a step's draws are done: once the player's values have been
--- drawn, what shows from then on is an event.
---@param playerAvailable boolean
function eventDetection.EndStep(playerAvailable)
    isReady = isReady or playerAvailable
end

--- Whether events fire yet (see EndStep).
---@return boolean
function eventDetection.IsReady()
    return isReady
end

--- Has an aura's next change of showing, within ADOPT_WINDOW_TICKS, pass
--- without Appear or Disappear: one the editor causes rather than play (the
--- Animations tab keeping the aura shown, and letting it go). Passing the
--- window, it lapses.
---@param auraID integer
function eventDetection.AdoptNextVisibility(auraID)
    local tick = gameClock.LogicTick()
    if tick ~= nil then
        adoptUntilTicks[auraID] = tick + ADOPT_WINDOW_TICKS
    end
end

--- Fires Disappear for a mounted aura about to be unmounted, if it was
--- showing and still exists (a deleted aura isn't disappearing in play,
--- it's gone), and forgets whether it was showing.
---@param entry MountedEntry
---@param stillExists boolean
function eventDetection.Unmounting(entry, stillExists)
    local auraID = entry.aura.id
    if isReady and stillExists and visibleStates[auraID] == true then
        fire(entry, "hide")
    end

    visibleStates[auraID] = nil
end

return eventDetection
